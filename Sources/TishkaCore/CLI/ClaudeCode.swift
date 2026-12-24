import Foundation

/// Asking the installed Claude Code about itself. The one place in the Core that starts a process.
public enum ClaudeCode {
    /// What `claude --version` prints ("2.1.358 (Claude Code)"); nil when no `claude` is found or it does not answer.
    /// Starts a process and waits for it, two seconds at most: not for the main actor.
    public static func installedVersion() -> String? {
        let environment = ProcessInfo.processInfo.environment
        return candidates(path: environment["PATH"], home: FileManager.default.homeDirectoryForCurrentUser).lazy.compactMap { version(of: $0) }.first
    }

    /// Where a `claude` may be: the `PATH` first, then the places its installers use
    /// (an app started from the Finder has a bare `PATH`).
    static func candidates(path: String?, home: URL) -> [URL] {
        let folders = (path ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0), isDirectory: true) }
            + [home.appendingPathComponent(".local/bin"), home.appendingPathComponent(".claude/local"),
               URL(fileURLWithPath: "/opt/homebrew/bin"), URL(fileURLWithPath: "/usr/local/bin")]
        var seen = Set<String>()
        return folders.map { $0.appendingPathComponent("claude") }
            .filter { seen.insert($0.path).inserted && FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// The first line `executable --version` prints. nil when it fails, says nothing, or takes longer than `timeout`.
    static func version(of executable: URL, timeout: TimeInterval = 2) -> String? {
        // Into a file, not a pipe: reading a pipe can wait for ever on a process that left a child behind.
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-claude-version-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let handle = try? FileHandle(forWritingTo: output) else { return nil }
        defer {
            try? handle.close()
            try? FileManager.default.removeItem(at: output)
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--version"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        guard (try? process.run()) != nil else { return nil }
        guard exited.wait(timeout: .now() + timeout) == .success else {
            process.terminate()
            return nil
        }
        guard process.terminationStatus == 0, let printed = try? Data(contentsOf: output) else { return nil }
        let line = String(decoding: printed.prefix(1_000), as: UTF8.self).split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) }
        return line?.isEmpty == false ? line : nil
    }
}
