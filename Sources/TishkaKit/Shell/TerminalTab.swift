import AppKit
import TishkaCore

/// A tab of the terminal the user works in, where sessions of Claude Code are shown. It is opened by way of a small script, as from
/// the Finder: every terminal runs those, and macOS asks for no permission. Some terminals ask the user themselves: Ghostty and
/// kitty each time, iTerm2 until it is told not to.
///
/// In Warp there is one tab for all of them. The script stays under the `claude` that shows a session, and when that ends
/// it shows the next one, if he has left one in a file. The session itself lives in the background and notices nothing.
enum TerminalTab {
    /// The ones that run a script they are asked to open. An editor would show its text.
    static let runners: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "net.kovidgoyal.kitty"]
    static let scriptName = "tishka-sessions.command"

    // ponytail: only Warp gives a tab a link that brings it forward; in any other terminal every click opens a new one. iTerm2 and
    // Terminal could be asked by Apple events, for one more permission.
    /// - Returns: whether the terminal took it.
    @MainActor static func show(_ job: String, claude: String) async -> Bool {
        if let tab = await offMain({ turn(to: job) }), NSWorkspace.shared.open(tab) { return true }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(scriptName)   // the system empties that folder by itself
        do {
            try Data(script(job, claude: claude).utf8).write(to: file, options: .atomic)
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

    /// Where the tab leaves its process and its link, and where he leaves the session to show next.
    private static func files(in folder: URL) -> (tab: URL, next: URL) { (folder.appendingPathComponent("tab"), folder.appendingPathComponent("tab.next")) }

    static func script(_ job: String, claude: String, folder: URL = Paths.home) -> String {
        func quoted(_ word: String) -> String { "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let files = files(in: folder)
        return """
        #!/bin/sh
        # Tishka's tab for sessions of Claude Code. To show another one he writes it down and ends the claude that runs here.
        id=\(quoted(job)) tab=\(quoted(files.tab.path)) next=\(quoted(files.next.path))
        rm -f "$next"
        printf '%s\\n' "$$" "$WARP_FOCUS_URL" > "$tab"
        while [ -n "$id" ]; do
          stty sane 2>/dev/null
          clear
          \(quoted(claude)) attach "$id"
          id=
          mv "$next" "$next.now" 2>/dev/null && id=$(cat "$next.now")
        done
        rm -f "$next.now"
        [ "$(head -n 1 "$tab")" = "$$" ] && rm -f "$tab"

        """
    }

    /// Has his tab show that session.
    /// - Returns: the link that brings the tab forward; nil when there is none, or none that he could bring forward.
    static func turn(to job: String, in folder: URL = Paths.home) -> URL? {
        let files = files(in: folder)
        guard let lines = try? String(contentsOf: files.tab, encoding: .utf8).split(separator: "\n"), lines.count == 2,
              let shell = pid_t(lines[0]), let link = tabLink(String(lines[1])) else { return nil }
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: ProcessTable.argumentsLimit, alignment: MemoryLayout<Int32>.alignment)
        defer { buffer.deallocate() }
        // A tab that was closed leaves its file behind, and its number may be somebody else's by now.
        guard ProcessTable.arguments(of: shell, into: buffer)?.contains(where: { $0.hasSuffix("/" + scriptName) }) == true else { return nil }
        /// The `claude` that the script waits for: nothing but this is ever ended.
        func viewer() -> (pid: pid_t, argv: [String])? {
            ProcessTable.pids().lazy.filter { ProcessTable.parent(of: $0) == shell }
                .compactMap { pid in ProcessTable.arguments(of: pid, into: buffer).map { (pid, $0) } }.first { isClaude($0.1) }
        }
        // Once the user has gone back to the list of agents there, it is called `claude agents`, whatever they opened from it.
        if let argv = viewer()?.argv, argv.dropFirst().elementsEqual(["attach", job]) { return link }
        do { try Data(job.utf8).write(to: files.next, options: .atomic) } catch { return nil }
        for _ in 0..<30 {
            let old = viewer()   // before looking at the file: whoever runs while it is still there is not the one it asks for
            guard FileManager.default.fileExists(atPath: files.next.path) else { return link }
            if let old { kill(old.pid, SIGTERM) }
            usleep(100_000)
        }
        try? FileManager.default.removeItem(at: files.next)
        return nil
    }

    /// A link to a tab of Warp, and nothing else that its links can do.
    private static func tabLink(_ link: String) -> URL? {
        let start = "warp://session/", id = link.dropFirst(start.count)
        return link.hasPrefix(start) && !id.isEmpty && id.allSatisfy { $0.isHexDigit || $0 == "-" } ? URL(string: link) : nil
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
