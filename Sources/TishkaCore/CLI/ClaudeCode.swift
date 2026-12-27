import Foundation
#if os(Windows)
import WinSDK
#endif

/// Asking the installed Claude Code about itself. The one place in the Core that starts a process.
public enum ClaudeCode {
    /// What `claude --version` prints ("2.1.358 (Claude Code)"); nil when no `claude` is found or it does not answer.
    /// Starts a process and waits for it, ten seconds at most for each `claude` it tries (the first start after a boot is slow):
    /// not for the main actor.
    public static func installedVersion() -> String? {
        let path = Self.path
        return candidates(path: path, home: home).lazy.compactMap { version(of: $0, path: path) }.first
    }

    /// The sessions it runs, in terminals and in the background, those that are done included. nil when it is not there or too old to tell.
    /// Starts a process and waits for it, five seconds at most: not for the main actor.
    @Sendable public static func sessions() -> [ClaudeSession]? {
        let path = Self.path
        return candidates(path: path, home: home).first.flatMap { output(of: $0, ["agents", "--json", "--all"], path: path, timeout: 5) }
            .flatMap(ClaudeSession.list)
    }

    /// The `claude` that a terminal would start.
    public static var executable: URL? { candidates(path: path, home: home).first }

    // MARK: Finding it

    private static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    /// The `PATH` to find `claude` on, and to start it with: one installed with npm is a script for a `node` that is on it too.
    private static var path: String? {
        let own = ProcessInfo.processInfo.environment.first { $0.key.uppercased() == "PATH" }?.value   // "Path" on Windows
        #if os(Windows)
        return own   // every program there is given the user's own
        #else
        return candidates(path: own, home: home).isEmpty ? shellPath ?? own : own
        #endif
    }

    /// The `PATH` in the user's terminal. An app started from the Finder or at login has a bare one, and nvm, mise and
    /// their like put `claude` on it from the shell's own files. Asked for once, and only when `claude` is nowhere usual.
    private static let shellPath: String? = {
        let environment = ProcessInfo.processInfo.environment
        guard environment["TERM"] == nil, let shell = environment["SHELL"] else { return nil }   // in a terminal this is that `PATH`
        return ClaudeCode.path(in: URL(fileURLWithPath: shell))
    }()

    /// The `PATH` that `shell` has once it has read its files. nil when it does not say within `timeout`.
    static func path(in shell: URL, timeout: TimeInterval = 5) -> String? {
        // Those files may print things of their own: the answer is the last line.
        output(of: shell, ["-l", "-i", "-c", "echo; echo \"$PATH\""], path: ProcessInfo.processInfo.environment["PATH"], timeout: timeout)
            .flatMap { String(decoding: $0, as: UTF8.self).split(whereSeparator: \.isNewline).last.map(String.init) }
    }

    /// Where a `claude` may be: the `PATH` first, then the places its installers use
    /// (an app started from the Finder has a bare `PATH`).
    static func candidates(path: String?, home: URL) -> [URL] {
        #if os(Windows)
        // The installer's own is a program; npm leaves a script beside a program that it starts.
        var seen = Set<String>()
        return ((path ?? "").split(separator: ";").map { URL(fileURLWithPath: String($0), isDirectory: true) } + [home.appendingPathComponent(".local/bin")])
            .flatMap { [$0.appendingPathComponent("claude.exe"), $0.appendingPathComponent("claude.cmd")] }
            .filter { seen.insert($0.path.lowercased()).inserted && FileManager.default.fileExists(atPath: $0.path) }
        #else
        let folders = (path ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0), isDirectory: true) }
            + [home.appendingPathComponent(".local/bin"), home.appendingPathComponent(".claude/local"),
               URL(fileURLWithPath: "/opt/homebrew/bin"), URL(fileURLWithPath: "/usr/local/bin")]
        var seen = Set<String>()
        return folders.map { $0.appendingPathComponent("claude") }
            .filter { seen.insert($0.path).inserted && FileManager.default.isExecutableFile(atPath: $0.path) }
        #endif
    }

    /// The first line `executable --version` prints. nil when it fails, says nothing, or takes longer than `timeout`.
    static func version(of executable: URL, path: String? = nil, timeout: TimeInterval = 10) -> String? {
        guard let printed = output(of: executable, ["--version"], path: path, timeout: timeout) else { return nil }
        let line = String(decoding: printed.prefix(1_000), as: UTF8.self).split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) }
        return line?.isEmpty == false ? line : nil
    }

    /// What a command prints. nil when it fails or takes longer than `timeout`.
    /// - Parameter path: its `PATH`, after its own folder.
    static func output(of executable: URL, _ arguments: [String], path: String?, timeout: TimeInterval) -> Data? {
        // Into a file, not a pipe: reading a pipe can wait for ever on a process that left a child behind.
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-claude-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let handle = try? FileHandle(forWritingTo: output) else { return nil }
        defer {
            try? handle.close()
            try? FileManager.default.removeItem(at: output)
        }
        #if os(Windows)
        return run(executable, arguments, output: output, timeout: timeout) == 0 ? try? Data(contentsOf: output) : nil
        #else
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = executable.deletingLastPathComponent().path + ":" + (path ?? "/usr/bin:/bin")
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        guard (try? process.run()) != nil else { return nil }
        guard exited.wait(timeout: .now() + timeout) == .success else {
            process.terminate()
            if exited.wait(timeout: .now() + 1) != .success { kill(process.processIdentifier, SIGKILL) }
            return nil
        }
        return process.terminationStatus == 0 ? try? Data(contentsOf: output) : nil
        #endif
    }

    #if os(Windows)
    /// Not with `Process`: a program without a console would have a black window flash up for each command.
    /// - Returns: its status; nil when it could not be started or took longer than `timeout`.
    private static func run(_ executable: URL, _ arguments: [String], output: URL, timeout: TimeInterval) -> DWORD? {
        var shared = SECURITY_ATTRIBUTES(nLength: DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size), lpSecurityDescriptor: nil, bInheritHandle: true)
        func open(_ path: String, _ access: DWORD) -> HANDLE? {
            let handle = path.withCString(encodedAs: UTF16.self) {
                CreateFileW($0, access, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), &shared, DWORD(OPEN_EXISTING), 0, nil)
            }
            return handle == INVALID_HANDLE_VALUE ? nil : handle
        }
        guard let into = open(output.path, DWORD(GENERIC_WRITE)) else { return nil }
        defer { CloseHandle(into) }
        guard let nothing = open("NUL", DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE)) else { return nil }
        defer { CloseHandle(nothing) }
        var start = STARTUPINFOW(), process = PROCESS_INFORMATION()
        start.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        start.dwFlags = DWORD(STARTF_USESTDHANDLES)
        start.hStdInput = nothing; start.hStdOutput = into; start.hStdError = nothing
        // The arguments are our own words and need no quotes. The system starts a `.cmd` by itself.
        var line = Array("\"\(executable.path.replacingOccurrences(of: "/", with: "\\"))\" \(arguments.joined(separator: " "))".utf16) + [0]
        guard CreateProcessW(nil, &line, nil, nil, true, DWORD(CREATE_NO_WINDOW), nil, nil, &start, &process) else { return nil }
        defer { CloseHandle(process.hThread); CloseHandle(process.hProcess) }
        guard WaitForSingleObject(process.hProcess, DWORD(timeout * 1000)) == WAIT_OBJECT_0 else {
            TerminateProcess(process.hProcess, 1)
            return nil
        }
        var status: DWORD = 1
        GetExitCodeProcess(process.hProcess, &status)
        return status
    }
    #endif
}
