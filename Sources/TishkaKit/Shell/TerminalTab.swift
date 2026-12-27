import AppKit
import TishkaCore

/// A command in a tab of the terminal the user works in: the one it is open in already, where that can be told, else a new one. By way of a small script opened with that app, as from the
/// Finder: every terminal runs those, and macOS asks for no permission. Some terminals ask the user themselves: Ghostty
/// and kitty each time, iTerm2 until it is told not to.
enum TerminalTab {
    /// The ones that run a script they are asked to open. An editor would show its text.
    static let runners: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "net.kovidgoyal.kitty"]

    // ponytail: only Warp tells a program which tab it is in; in any other terminal it is always a new tab. In the list of agents
    // the user picks the session: Claude Code has no way to pick it from outside. iTerm2 and Terminal could be asked by Apple events, for one more permission.
    /// - Parameter called: names the script. The same command keeps the same name, so there is never more than one file for it.
    /// - Returns: whether the terminal took it.
    @MainActor static func run(_ command: [String], called name: String) async -> Bool {
        if let tab = await offMain({ tab(running: command) }), NSWorkspace.shared.open(tab) { return true }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-\(name).command")   // the system empties that folder by itself
        do {
            try Data(script(command).utf8).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            let app = await offMain { home() }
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

    /// The link to the tab to go to for `command`. Reads every process.
    private static func tab(running command: [String]) -> URL? {
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: ProcessTable.argumentsLimit, alignment: MemoryLayout<Int32>.alignment)
        defer { buffer.deallocate() }
        return tab(running: command, among: ProcessTable.pids().lazy.compactMap { pid in
            guard let argv = ProcessTable.arguments(of: pid, into: buffer), isClaude(argv) else { return nil }   // nobody else is asked for a link
            return (argv, ProcessTable.variable("WARP_FOCUS_URL", of: pid, into: buffer))
        })
    }

    /// The tab where that very `command` of Claude Code runs, wherever its `claude` lies; else the one with its list of all agents.
    static func tab(running command: [String], among processes: some Sequence<(argv: [String], link: String?)>) -> URL? {
        var list: URL?
        for (argv, link) in processes where isClaude(argv) {
            guard let link = link.flatMap(tabLink) else { continue }
            if argv.dropFirst().elementsEqual(command.dropFirst()) { return link }
            if argv.dropFirst().first == "agents", !argv.contains(where: { $0 == "--json" || $0.hasPrefix("--cwd") }) { list = list ?? link }
        }
        return list
    }

    /// A link to a tab of Warp, and nothing else that its links can do.
    private static func tabLink(_ link: String) -> URL? {
        let start = "warp://session/", id = link.dropFirst(start.count)
        return link.hasPrefix(start) && !id.isEmpty && id.allSatisfy { $0.isHexDigit || $0 == "-" } ? URL(string: link) : nil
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
