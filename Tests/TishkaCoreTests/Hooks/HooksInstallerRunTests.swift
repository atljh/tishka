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
            case 0: return Self.mine("Stop")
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

            let call = HooksInstaller.call(socket: Self.socket)
            let installed = try HooksInstaller.adding(to: settings, call: call, claudeVersion: version, file: file)
            #expect(try HooksInstaller.adding(to: installed, call: call, claudeVersion: version, file: file) == installed, "round \(round): twice is not once")
            #expect(try withoutEmptyEvents(HooksInstaller.removing(from: installed, file: file)) == withoutEmptyEvents(HooksInstaller.removing(from: settings, file: file)),
                    "round \(round): uninstall does not undo")
            #expect(HooksInstaller.ourEvents(try HooksInstaller.removing(from: installed, file: file)).isEmpty)
            for name in names {
                #expect(Self.foreign(installed, name) == Self.foreign(settings, name), "round \(round): \(name) lost or gained a handler of theirs")
                let wanted = HooksInstaller.events(for: version).contains(name) || (version == nil && Self.newest.contains(name) && !Self.ours(settings, name).isEmpty)
                #expect(Self.ours(installed, name) == (wanted ? [Self.mine(name)] : []), "round \(round): \(name)")
            }
            #expect(installed.members?.filter { $0.key != "hooks" } == settings.members?.filter { $0.key != "hooks" })
        }
    }

    // MARK: The command, run

    /// The command with time to spare: whether it delivers must not depend on how busy this machine is. Its own one second
    /// is put to the test where nobody answers.
    private static func patient(_ command: String) -> String { command.replacingOccurrences(of: " -m 1 ", with: " -m 30 ") }

    /// The installed command, run by a real shell with a hook's JSON on its standard input, reaches a server
    /// listening where `$HOME/.tishka/hook.sock` points for that shell: a temporary folder.
    @Test(.enabled(if: HookTest.hasCurl)) func theCommandDeliversAHookAndNeverComplains() throws {
        let fixture = try HookTestServer(at: ".tishka/hook.sock")
        let usual = Self.patient(HooksInstaller.command(socket: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".tishka/hook.sock")))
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

        // Whatever the user's own curl settings say, it neither talks nor goes elsewhere.
        try Data("include\nverbose\nwrite-out = \"%{http_code}\"\ntrace-ascii = \"-\"\nurl = \"http://127.0.0.1:9/elsewhere\"\n".utf8).write(to: fixture.folder.file(".curlrc"))
        environment["http_proxy"] = "http://127.0.0.1:9"
        result = try HookTest.run("/bin/sh", ["-c", usual], input: payload, environment: environment, in: fixture.folder)
        #expect(result.status == 0 && result.output.isEmpty, "\(result.output)")
        #expect(fixture.wait(for: 1))
    }

    /// He is not there, or is but does not answer, or there is no curl: Claude Code hears nothing of it and goes on.
    @Test(.enabled(if: HookTest.hasCurl)) func theCommandIsSilentWhateverIsWrong() throws {
        let usual = HooksInstaller.command(socket: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".tishka/hook.sock"))
        func run(home: String, path: String = "/usr/bin:/bin") throws {
            let folder = try HookTestFolder()
            let result = try HookTest.run("/bin/sh", ["-c", usual], input: Data(HookTest.stop("s").utf8), environment: ["HOME": home, "PATH": path], in: folder)
            #expect(result.status == 0 && result.output.isEmpty, "\(result)")
        }
        // Odd homes, none of them with a Tishka in it.
        for home in ["/nonexistent", "", "/tmp/a \"b\" $(touch oops) `c` 'd'"] { try run(home: home) }
        try run(home: "/nonexistent", path: "/nonexistent")

        let folder = try HookTestFolder()
        try FileManager.default.createDirectory(at: folder.file(".tishka"), withIntermediateDirectories: false)
        let descriptor = try #require(UnixSocket.bound(to: folder.file(".tishka/hook.sock").path).descriptor)
        try run(home: folder.url.path)                          // a socket nobody listens on
        #expect(listen(descriptor, 4) == 0)
        // From here on somebody listens who never answers. Should the command ever wait for good, this lets it go.
        let closed = DispatchSemaphore(value: 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) { close(descriptor); closed.signal() }
        try run(home: folder.url.path)
        #expect(closed.wait(timeout: .now()) == .timedOut, "it waited for somebody who never answers")
    }

    /// A socket anywhere else is spelled out, quoted for the shell.
    @Test(.enabled(if: HookTest.hasCurl)) func aQuotedPathReachesItsSocket() throws {
        let fixture = try HookTestServer(at: "it's a home/hook.sock")
        let result = try HookTest.run("/bin/sh", ["-c", Self.patient(HooksInstaller.command(socket: fixture.socket))], input: Data(HookTest.stop("quoted").utf8),
                                      environment: ["HOME": "/nonexistent", "PATH": "/usr/bin:/bin"], in: fixture.folder)
        #expect(result.status == 0 && result.output.isEmpty)
        #expect(fixture.wait(for: 1))
        #expect(fixture.events.map(\.session) == ["quoted"])
    }
}

/// Where Claude Code starts a program of ours itself, as on Windows: no shell, no line to quote.
struct HooksInstallerProgramTests {
    private static let file = URL(fileURLWithPath: "/settings.json")
    private static let usual = URL(fileURLWithPath: "/home/.tishka/hook.sock")
    private static func call(_ socket: URL = usual) -> HooksInstaller.Call {
        .program(URL(fileURLWithPath: "/Program Files/Tishka/tishka.exe"), socket: socket, usual: usual)
    }
    private static func adding(_ call: HooksInstaller.Call, to settings: JSONValue) throws -> JSONValue {
        try HooksInstaller.adding(to: settings, call: call, claudeVersion: "2.1.358 (Claude Code)", file: file)
    }

    @Test func aProgramAndItsArguments() throws {
        let hook = try Self.adding(Self.call(), to: [:])["hooks"]?["Stop"]?.array?.first?["hooks"]?.array?.first
        #expect(hook == ["type": "command", "command": "/Program Files/Tishka/tishka.exe", "args": ["hook", "#tishka"], "async": true])
        #expect(Self.call(URL(fileURLWithPath: "/else/hook.sock")).args == ["hook", "/else/hook.sock", "#tishka"])
    }

    @Test func itIsFoundAgainMovedAndTakenOut() throws {
        let theirs: JSONValue = ["hooks": ["Stop": [["hooks": [["type": "command", "command": "node", "args": ["theirs.js"]]]]]]]
        let installed = try Self.adding(Self.call(), to: theirs)
        #expect(try Self.adding(Self.call(), to: installed) == installed)
        var moved = Self.call()
        moved.command = "/elsewhere/tishka.exe"
        let again = try Self.adding(moved, to: installed)
        #expect(again["hooks"]?["Stop"]?.array?.count == 2)
        #expect(again["hooks"]?["Stop"]?.array?.last?["hooks"]?.array?.first?["command"] == "/elsewhere/tishka.exe")
        #expect(try HooksInstaller.removing(from: again, file: Self.file) == theirs)
    }

    /// The same file on a Mac: a line for the shell takes the place of the program, arguments and all.
    @Test func aLineTakesItsPlace() throws {
        let line = try Self.adding(.init(command: "curl … || true #tishka"), to: Self.adding(Self.call(), to: [:]))
        let hook = line["hooks"]?["Stop"]?.array?.first?["hooks"]?.array
        #expect(hook == [["type": "command", "command": "curl … || true #tishka", "async": true]])
    }
}
