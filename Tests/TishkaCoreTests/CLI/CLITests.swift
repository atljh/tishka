import Foundation
import Testing
@testable import TishkaCore

/// What a command printed, and how long it meant to wait.
final class HookTestOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: (out: [String], err: [String], slept: [TimeInterval]) = ([], [], [])
    func out(_ line: String) { lock.lock(); lines.out.append(line); lock.unlock() }
    func err(_ line: String) { lock.lock(); lines.err.append(line); lock.unlock() }
    func sleep(_ seconds: TimeInterval) { lock.lock(); lines.slept.append(seconds); lock.unlock() }
    var printed: String { lock.lock(); defer { lock.unlock() }; return lines.out.joined(separator: "\n") }
    var complained: String { lock.lock(); defer { lock.unlock() }; return lines.err.joined(separator: "\n") }
    var slept: [TimeInterval] { lock.lock(); defer { lock.unlock() }; return lines.slept }
}

/// Every command runs against settings files and a socket in a temporary folder, and never looks for a real `claude`.
@Suite struct CLITests {
    let folder: HookTestFolder
    let output = HookTestOutput()
    var user: URL { folder.file("home/.claude/settings.json") }
    var project: URL { folder.file("work/.claude/settings.json") }
    var managed: URL { folder.file("managed/managed-settings.json") }

    init() throws { folder = try HookTestFolder() }

    func context(socket: URL? = nil, version: String? = "2.1.358 (Claude Code)") -> CLI.Context {
        var context = CLI.Context()
        context.userSettings = user
        context.projectSettings = project
        context.managedSettings = managed
        context.socket = socket ?? folder.file("hook.sock")
        context.claudeVersion = { version }
        context.variables = ["__CFBundleIdentifier": "com.apple.Terminal", "TERM_PROGRAM": "Apple_Terminal"]
        context.out = output.out
        context.err = output.err
        context.sleep = output.sleep
        return context
    }

    @discardableResult func run(_ arguments: String..., socket: URL? = nil, version: String? = "2.1.358 (Claude Code)",
                                extra: [String: ([String]) -> Int32] = [:]) -> Int32? {
        CLI.run(arguments, extra: extra, in: context(socket: socket, version: version))
    }

    func write(_ text: String, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    // MARK: Which command

    @Test func noCommandMeansStartTheApp() {
        #expect(run() == nil)
        // What the Finder, `open --args` and Xcode may pass is not ours to judge.
        #expect(CLI.run(["-psn_0_12345"], extra: [:], in: context()) == nil)
        #expect(CLI.run(["-NSDocumentRevisionsDebugMode", "YES"], extra: [:], in: context()) == nil)
        #expect(CLI.run(["-AppleLanguages", "(ru)"], extra: [:], in: context()) == nil)
        #expect(output.printed.isEmpty && output.complained.isEmpty)
    }

    @Test func anUnknownCommandGetsTheHelp() {
        #expect(run("frobnicate") == 2)
        #expect(output.printed.isEmpty)
        for command in ["install", "uninstall", "status", "fire", "demo", "version", "help"] { #expect(output.complained.contains("  \(command)"), "\(command)") }
    }

    @Test func helpAndVersion() {
        for arguments in [["help"], ["--help"], ["-h"]] {
            #expect(CLI.run(arguments, extra: [:], in: context()) == 0)
        }
        #expect(output.printed.contains("Usage: tishka <command>") && output.printed.contains("needs_attention") && !output.printed.contains("—"))
        #expect(output.complained.isEmpty)

        let version = HookTestOutput()
        var context = context()
        context.out = version.out
        #expect(CLI.run(["version"], extra: [:], in: context) == 0)
        #expect(CLI.run(["--version"], extra: [:], in: context) == 0)
        #expect(version.printed == "Tishka \(AppInfo.version)\nTishka \(AppInfo.version)")
    }

    @Test func theShellAddsItsOwnCommands() {
        let seen = HookTestOutput()
        let extra: [String: ([String]) -> Int32] = ["hands": { seen.out($0.joined(separator: "|")); return 7 }, "status": { _ in seen.out("never"); return 9 }]
        #expect(run("hands", "open", "--now", extra: extra) == 7)
        #expect(seen.printed == "open|--now")
        #expect(run("status", extra: extra) == 0)                    // ours wins
        #expect(seen.printed == "open|--now")
        #expect(run("help", extra: extra) == 0)
        #expect(output.printed.contains("Also: hands, status"))
        #expect(run("nope", extra: extra) == 2)
    }

    @Test func commandsSayHowTheyAreCalled() {
        for arguments in [["install", "--global"], ["install", "--project", "x"], ["uninstall", "now"], ["status", "--project"], ["demo", "fast"]] {
            let output = HookTestOutput()
            var context = context()
            context.err = output.err
            #expect(CLI.run(arguments, extra: [:], in: context) == 2, "\(arguments)")
            #expect(output.complained.hasPrefix("Usage: tishka \(arguments[0])"), "\(arguments)")
        }
        #expect(!FileManager.default.fileExists(atPath: user.path) && !FileManager.default.fileExists(atPath: project.path))
    }

    // MARK: install, uninstall, status

    @Test func installAndUninstall() throws {
        #expect(run("install") == 0)
        #expect(output.printed == "Hooks installed into \(CLI.shown(user))\nTishka is not running yet: start him and your sessions will show up.")
        #expect(HooksInstaller.status(file: user, socket: folder.file("hook.sock"), claudeVersion: "2.1.358").state == .installed)
        #expect(!FileManager.default.fileExists(atPath: project.path))

        #expect(run("install") == 0)
        #expect(output.printed.contains("\(CLI.shown(user)): nothing to change"))

        #expect(run("install", "--project") == 0)
        #expect(output.printed.contains("Hooks installed into \(CLI.shown(project))"))

        #expect(run("uninstall") == 0)
        #expect(output.printed.contains("Backup: \(CLI.shown(user)).tishka-backup-") && output.printed.contains("Hooks removed from \(CLI.shown(user))"))
        #expect(try String(contentsOf: user, encoding: .utf8) == "{}\n")
        #expect(HooksInstaller.status(file: project, socket: folder.file("hook.sock"), claudeVersion: "2.1.358").state == .installed)
        #expect(run("uninstall") == 0)
        #expect(output.printed.hasSuffix("\(CLI.shown(user)): nothing to change"))
        #expect(output.complained.isEmpty)
    }

    @Test func aBrokenSettingsFileIsReportedAndLeftAlone() throws {
        try write("{\n  \"model\": \"opus\",\n  not json", to: user)
        #expect(run("install") == 1)
        #expect(run("uninstall") == 1)
        #expect(output.printed.isEmpty)
        #expect(output.complained.contains("Not valid JSON, line 3: \(CLI.shown(user)) was left alone."))
        #expect(try String(contentsOf: user, encoding: .utf8) == "{\n  \"model\": \"opus\",\n  not json")
    }

    /// Somebody else's repository with a link in it to the user's own settings: the hooks have no business there, and the
    /// backup would lie in the repository with everything the settings hold.
    @Test(arguments: [".claude/settings.json", ".claude"], ["there", "nothing there"])
    func aProjectsLinkIsNotFollowed(link: String, target: String) throws {
        let mine = "{\"env\": {\"ANTHROPIC_API_KEY\": \"sk-ant-mine\"}}", place = folder.file("work/\(link)")
        if target == "there" { try write(mine, to: user) }
        try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: place, withDestinationURL: link == ".claude" ? user.deletingLastPathComponent() : user)
        for command in ["install", "uninstall"] {
            #expect(run(command, "--project") == 1)
            #expect(output.complained.contains("Reached through a link, so it was left alone: \(CLI.shown(project))"))
        }
        #expect(try target == "there" ? String(contentsOf: user, encoding: .utf8) == mine : !FileManager.default.fileExists(atPath: user.path))
        #expect(folder.names(in: "home/.claude").count <= 1 && folder.names(in: "work").count == 1)
    }

    @Test func installSaysWhatItLeftOut() throws {
        let unknown = "Left out for now: PostToolBatch, Interrupt. That takes Claude Code 2.1.335 or newer, and `claude --version` gave no answer (is `claude` on your PATH?). Once it does, run `tishka install` again."
        #expect(run("install", version: nil) == 0)
        #expect(output.printed.contains(unknown))
        #expect(run("install", version: "2.1.300 (Claude Code)") == 0)
        #expect(output.printed.contains("Left out for now: Interrupt. That takes Claude Code 2.1.335 or newer, and yours is 2.1.300. After an update, run `tishka install` again."))
        #expect(CLI.heldBack("2.1.335 (Claude Code)", installed: []) == nil)
        #expect(CLI.heldBack("2.1.50", installed: [])?.hasPrefix("Left out for now: PostToolBatch, StopFailure, Interrupt. That takes Claude Code 2.1.335 or newer, and yours is 2.1.50.") == true)
        #expect(CLI.heldBack("claude: command not found", installed: []) == unknown)

        // A hook that is already there is not "left out", whatever can be found out today.
        let later = HookTestOutput()
        var context = context(version: "2.1.400 (Claude Code)")
        context.out = later.out
        #expect(CLI.run(["install"], extra: [:], in: context) == 0)
        context.claudeVersion = { nil }
        #expect(CLI.run(["install"], extra: [:], in: context) == 0)
        #expect(CLI.run(["status"], extra: [:], in: context) == 0)
        #expect(!later.printed.contains("Left out"))
        #expect(later.printed.contains("\(CLI.shown(user)): nothing to change") && later.printed.contains("\(CLI.shown(user)): hooks installed\n"))
    }

    @Test func statusOfNothing() {
        #expect(run("status") == 0)
        #expect(output.printed == """
            \(CLI.shown(user)): no settings file
            \(CLI.shown(project)): no settings file
            Tishka is not running: nothing answers at \(CLI.shown(folder.file("hook.sock")))
            Hooks stay silent in a folder Claude Code does not trust yet.
            """)
        #expect(output.complained.isEmpty)
    }

    /// In the home folder the project's settings are the user's: one file, said once.
    @Test func statusInTheHomeFolder() {
        var context = context()
        context.projectSettings = user
        #expect(CLI.run(["status"], extra: [:], in: context) == 0)
        #expect(output.printed.components(separatedBy: CLI.shown(user)).count == 2, "\(output.printed)")
    }

    @Test func statusOfEverything() throws {
        let fixture = try HookTestServer()
        #expect(run("install", socket: fixture.socket, version: nil) == 0)                     // without the newest events
        try write("{\"disableAllHooks\": true, \"model\": \"opus\"}", to: project)
        try write("{\"allowManagedHooksOnly\": true}", to: managed)
        let status = HookTestOutput()
        var context = context(socket: fixture.socket, version: nil)
        context.out = status.out
        #expect(CLI.run(["status"], extra: [:], in: context) == 0)
        #expect(status.printed == """
            \(CLI.shown(user)): hooks installed
            \(CLI.shown(project)): no Tishka hooks
            \(CLI.shown(project)) switches all hooks off ("disableAllHooks": true), Tishka's included.
            \(CLI.shown(managed)) allows only your organization's hooks ("allowManagedHooksOnly": true): Tishka's will not run.
            Tishka is running: he answers at \(CLI.shown(fixture.socket))
            Left out for now: PostToolBatch, Interrupt. That takes Claude Code 2.1.335 or newer, and `claude --version` gave no answer (is `claude` on your PATH?). Once it does, run `tishka install` again.
            Hooks stay silent in a folder Claude Code does not trust yet.
            """)

        // For a Claude Code that knows those the same file is two hooks short: "install again".
        let later = HookTestOutput()
        context = self.context(socket: fixture.socket)
        context.out = later.out
        try write("{ nope", to: project)
        #expect(CLI.run(["status"], extra: [:], in: context) == 0)
        #expect(later.printed.contains("\(CLI.shown(user)): hooks installed, but out of date. Run `tishka install` to update them."))
        #expect(later.printed.contains("Not valid JSON, line 1: \(CLI.shown(project)) was left alone."))
        #expect(!later.printed.contains("Left out"))
    }

    // MARK: The rest

    @Test func pathsAreShownTheWayPeopleWriteThem() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        #expect(CLI.shown(home.appendingPathComponent(".claude/settings.json")) == "~/.claude/settings.json")
        #expect(CLI.shown(URL(fileURLWithPath: "/tmp/x/settings.json")) == "/tmp/x/settings.json")
        #expect(CLI.shown(URL(fileURLWithPath: home.path + "-other/x")) == home.path + "-other/x")
    }

    #if os(Windows)
    /// npm puts a `claude.cmd` on the PATH, Claude Code's own installer a `claude.exe`.
    @Test func claudeCodeIsAskedForItsVersion() throws {
        func script(_ name: String, _ body: String) throws -> URL {
            let url = folder.file("bin-\(name)/claude.cmd")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("@echo off\r\n\(body)\r\n".utf8).write(to: url)
            return url
        }
        let good = try script("good", "echo 2.1.358 (Claude Code)")
        #expect(ClaudeCode.version(of: good) == "2.1.358 (Claude Code)")
        #expect(ClaudeCode.version(of: try script("args", "echo %1 %2")) == "--version")
        #expect(ClaudeCode.version(of: try script("fails", "echo 9.9.9\r\nexit /b 3")) == nil)
        #expect(ClaudeCode.version(of: folder.file("bin-none/claude.cmd")) == nil)
        let started = Date()
        #expect(ClaudeCode.version(of: try script("hangs", "ping -n 20 127.0.0.1 >nul"), timeout: 0.3) == nil)
        #expect(Date().timeIntervalSince(started) < 5)
        let path = [folder.file("bin-none"), folder.file("bin-good")].map(\.path).joined(separator: ";")
        #expect(ClaudeCode.candidates(path: path, home: folder.file("empty-home")).first?.standardizedFileURL == good.standardizedFileURL)
    }
    #else
    /// A program in a folder of its own, instead of a real `claude` or the user's shell.
    private func script(_ name: String, _ body: String) throws -> URL {
        let url = folder.file("bin-\(name)/claude")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    /// nvm and its like put `claude` on the PATH from the shell's own files, which an app started from the Finder never reads.
    @Test func theUsersShellIsAskedForItsPath() throws {
        let shell = try script("shell", #"[ "$1$2$3" = "-l-i-c" ] || exit 1; echo "Welcome back!"; PATH="/opt/node/bin:$PATH"; eval "$4""#)
        #expect(ClaudeCode.path(in: shell)?.hasPrefix("/opt/node/bin:") == true)
        #expect(ClaudeCode.path(in: try script("mute", "exit 1")) == nil)
        #expect(ClaudeCode.path(in: try script("slow", "exec sleep 20"), timeout: 0.3) == nil)

        // One installed with npm is a script for a `node` that may be anywhere on that PATH.
        let node = try script("node", "echo '2.1.358 (Claude Code)'")
        try FileManager.default.moveItem(at: node, to: node.deletingLastPathComponent().appendingPathComponent("tishka-test-node"))
        let npm = try script("npm", "exec tishka-test-node")
        #expect(ClaudeCode.version(of: npm, path: node.deletingLastPathComponent().path + ":/usr/bin:/bin") == "2.1.358 (Claude Code)")
        #expect(ClaudeCode.version(of: npm, path: "/usr/bin:/bin") == nil)
    }

    /// The version comes from whatever `claude` is found first; here only from scripts in a temporary folder.
    @Test func claudeCodeIsAskedForItsVersion() throws {
        #expect(ClaudeCode.version(of: try script("good", "echo '2.1.358 (Claude Code)'; echo more")) == "2.1.358 (Claude Code)")
        #expect(ClaudeCode.version(of: try script("args", "echo \"$# $1\"")) == "1 --version")
        #expect(ClaudeCode.version(of: try script("fails", "echo 9.9.9; exit 3")) == nil)
        #expect(ClaudeCode.version(of: try script("silent", "exit 0")) == nil)
        #expect(ClaudeCode.version(of: try script("blank", "echo; echo '   '")) == nil)
        #expect(ClaudeCode.version(of: folder.file("bin-none/claude")) == nil)
        let started = Date()
        #expect(ClaudeCode.version(of: try script("hangs", "exec sleep 20"), timeout: 0.3) == nil)
        #expect(Date().timeIntervalSince(started) < 5)
        // One that will not stop when it is told to is not left behind.
        let stubborn = try script("stubborn", "trap '' TERM; echo $$ > \"$0.pid\"; while :; do sleep 0.05; done")
        #expect(ClaudeCode.version(of: stubborn, timeout: 3) == nil)
        let pid = try #require(Int32(String(contentsOfFile: stubborn.path + ".pid", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        for _ in 0..<500 where kill(pid, 0) == 0 { usleep(10_000) }
        #expect(kill(pid, 0) != 0)

        // The PATH first and in its order, then the usual places under the home folder; what cannot run is skipped.
        let home = folder.file("home")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".local/bin"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: folder.file("bin-good/claude"), to: home.appendingPathComponent(".local/bin/claude"))
        try write("not a program", to: folder.file("bin-none/claude"))
        let path = [folder.file("bin-none"), folder.file("bin-args"), folder.file("bin-good"), folder.file("bin-args")].map(\.path).joined(separator: ":")
        let found = ClaudeCode.candidates(path: path, home: home)
        #expect(found.prefix(3).map(\.path) == [folder.file("bin-args/claude"), folder.file("bin-good/claude"), home.appendingPathComponent(".local/bin/claude")].map(\.path))
        #expect(ClaudeCode.candidates(path: nil, home: folder.file("empty-home")).allSatisfy { !$0.path.hasPrefix(folder.url.path) })
    }
    #endif
}
