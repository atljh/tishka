import Foundation
import Testing
@testable import TishkaCore

/// The installer on settings nobody wrote by hand, and its command in a real shell.
extension HooksInstallerTests {
    // MARK: Whatever the file holds

    /// Random settings: installing twice is installing once, uninstalling undoes installing, and nobody else's handler is touched.
    @Test func theRulesHoldForAnySettings() throws {
        // An event with no groups and no event at all mean the same to Claude Code, and after an install
        // nobody can tell which of the two was there before: they are compared as equal.
        func withoutEmptyEvents(_ settings: JSONValue) -> JSONValue {
            var settings = settings
            let events = (settings["hooks"]?.members ?? []).filter { $0.value != [] }
            if events.isEmpty { settings["hooks"] = Optional<JSONValue>.none } else { settings["hooks"] = .some(.object(events)) }
            return settings
        }
        var random = HookTestRandom(seed: 12)
        let names = HooksInstaller.events + ["SessionStart", "PreCompact", "Elicitation"]
        func handler() -> JSONValue {
            switch Int.random(in: 0..<6, using: &random) {
            case 0: return ["type": "command", "command": .string(Self.command), "async": true]
            case 1: return ["type": "command", "command": "an older one || true #tishka"]
            case 2: return ["type": "command", "command": "theirs.sh", "timeout": 5]
            case 3: return ["type": "command", "command": "curl … || true #bob", "async": true]
            case 4: return ["type": "http", "url": "http://localhost:1/x"]
            default: return ["command": 5]
            }
        }
        func group() -> JSONValue {
            let handlers = JSONValue.array((0..<Int.random(in: 0...3, using: &random)).map { _ in handler() })
            switch Int.random(in: 0..<5, using: &random) {
            case 0: return ["matcher": "*", "hooks": handlers]
            case 1: return ["matcher": "Bash", "hooks": handlers]
            case 2: return ["hooks": handlers, "matcher": ""]
            case 3: return ["hooks": handlers]
            default: return [5, "x", .null, ["hooks": "nope"], ["matcher": "Edit"]].randomElement(using: &random)!
            }
        }
        for round in 0..<400 {
            var hooks: [JSONValue.Member] = []
            for name in names.shuffled(using: &random).prefix(Int.random(in: 0...names.count, using: &random)) {
                hooks.append(.init(name, .array((0..<Int.random(in: 0...3, using: &random)).map { _ in group() })))
            }
            let settings: JSONValue = Bool.random(using: &random) ? ["model": "opus", "hooks": .object(hooks), "last": 1] : ["hooks": .object(hooks)]
            let version = [nil, "2.1.300", Self.current].randomElement(using: &random)!

            let installed = try HooksInstaller.adding(to: settings, command: Self.command, claudeVersion: version, file: file)
            #expect(try HooksInstaller.adding(to: installed, command: Self.command, claudeVersion: version, file: file) == installed, "round \(round): twice is not once")
            #expect(try withoutEmptyEvents(HooksInstaller.removing(from: installed, file: file)) == withoutEmptyEvents(HooksInstaller.removing(from: settings, file: file)),
                    "round \(round): uninstall does not undo")
            #expect(HooksInstaller.ourEvents(try HooksInstaller.removing(from: installed, file: file)).isEmpty)
            for name in names {
                #expect(Self.foreign(installed, name) == Self.foreign(settings, name), "round \(round): \(name) lost or gained a handler of theirs")
                let wanted = HooksInstaller.events(for: version).contains(name) || (version == nil && name == "Interrupt" && !Self.ours(settings, name).isEmpty)
                #expect(Self.ours(installed, name) == (wanted ? [["type": "command", "command": .string(Self.command), "async": true]] : []), "round \(round): \(name)")
            }
            #expect(installed.members?.filter { $0.key != "hooks" } == settings.members?.filter { $0.key != "hooks" })
        }
    }

    // MARK: The command, run

    /// The installed command, run by a real shell with a hook's JSON on its standard input, reaches a server
    /// listening where `$HOME/.tishka/hook.sock` points for that shell: a temporary folder.
    @Test(.enabled(if: HookTest.hasCurl)) func theCommandDeliversAHookAndNeverComplains() throws {
        let fixture = try HookTestServer(at: ".tishka/hook.sock")
        let usual = HooksInstaller.command(socket: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".tishka/hook.sock"))
        let payload = Data(#"{"hook_event_name":"UserPromptSubmit","session_id":"real","cwd":"/w/api","prompt":"make the header sticky"}"#.utf8)
        var environment = ["HOME": fixture.folder.url.path, "PATH": "/usr/bin:/bin", "__CFBundleIdentifier": "com.googlecode.iterm2", "TERM_PROGRAM": "iTerm.app"]

        var result = try HookTest.run("/bin/sh", ["-c", usual], input: payload, environment: environment, in: fixture.folder)
        #expect(result.status == 0 && result.output.isEmpty)
        #expect(fixture.wait(for: 1))
        #expect(fixture.events == [IslandEvent(session: "real", mood: .listening, text: "on it", agent: "Claude Code", project: "api",
                                               title: "make the header sticky", app: "com.googlecode.iterm2", newTurn: true)])

        // No bundle id (ssh, tmux): the terminal's own name is what we get.
        environment["__CFBundleIdentifier"] = nil
        result = try HookTest.run("/bin/sh", ["-c", usual], input: payload, environment: environment, in: fixture.folder)
        #expect(result.status == 0 && result.output.isEmpty)
        #expect(fixture.wait(for: 1))
        #expect(fixture.events.last?.app == "iTerm.app")

        // Nobody listening: still silent, still a success, and quick.
        let nobody = try HookTestFolder()
        let started = Date()
        result = try HookTest.run("/bin/sh", ["-c", usual], input: payload, environment: ["HOME": nobody.url.path, "PATH": "/usr/bin:/bin"], in: nobody)
        #expect(result.status == 0 && result.output.isEmpty)
        #expect(Date().timeIntervalSince(started) < 1)
    }

    /// A socket anywhere else is spelled out, quoted for the shell.
    @Test(.enabled(if: HookTest.hasCurl)) func aQuotedPathReachesItsSocket() throws {
        let fixture = try HookTestServer(at: "it's a home/hook.sock")
        let result = try HookTest.run("/bin/sh", ["-c", HooksInstaller.command(socket: fixture.socket)], input: Data(HookTest.stop("quoted").utf8),
                                      environment: ["HOME": "/nonexistent", "PATH": "/usr/bin:/bin"], in: fixture.folder)
        #expect(result.status == 0 && result.output.isEmpty)
        #expect(fixture.wait(for: 1))
        #expect(fixture.events.map(\.session) == ["quoted"])
    }
}
