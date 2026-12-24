import AppKit
import TishkaCore

/// A command in a new tab of the terminal the user works in. By way of a small script opened with that app, as from the
/// Finder: every terminal runs those, and macOS asks for no permission. Some terminals ask the user themselves: Ghostty
/// and kitty each time, iTerm2 until it is told not to.
enum TerminalTab {
    /// The ones that run a script they are asked to open. An editor would show its text.
    static let runners: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "net.kovidgoyal.kitty"]

    // ponytail: always a new tab, also for a session that is open in one already: no terminal tells which of its tabs that is.
    /// - Parameter called: names the script. The same command keeps the same name, so there is never more than one file for it.
    /// - Returns: whether the terminal took it.
    @MainActor static func run(_ command: [String], called name: String) async -> Bool {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-\(name).command")   // the system empties that folder by itself
        do {
            try Data(script(command).utf8).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            let app = await Task.detached { home() }.value
            if let terminal = app.flatMap(NSWorkspace.shared.urlForApplication(withBundleIdentifier:)) {
                _ = try await NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
                return true
            }
            return NSWorkspace.shared.open(file)   // whatever the user chose for scripts; Terminal, if nothing
        } catch {
            let error = error as NSError   // its text would name the file
            Log.error("terminal: a script was not opened (\(error.domain) \(error.code))")
            return false
        }
    }

    static func script(_ command: [String]) -> String {
        let words = command.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        return "#!/bin/sh\nclear\nexec \(words.joined(separator: " "))\n"
    }

    /// The terminal Claude Code is open in at the moment, the one with its list of agents first. Reads every process.
    static func home() -> String? {
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: ProcessTable.argumentsLimit, alignment: MemoryLayout<Int32>.alignment)
        defer { buffer.deallocate() }
        let open = ProcessTable.pids().compactMap { pid -> (pid: pid_t, agents: Bool)? in
            guard let argv = ProcessTable.arguments(of: pid, into: buffer), isClaude(argv) else { return nil }
            return (pid, argv.dropFirst().first == "agents")
        }
        return (open.filter(\.agents) + open.filter { !$0.agents }).lazy.compactMap { ProcessTable.app(hosting: $0.pid) }.first(where: runners.contains)
    }

    static func isClaude(_ argv: [String]) -> Bool { argv.first.map { ($0 as NSString).lastPathComponent == "claude" } ?? false }
}
