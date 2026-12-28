import Foundation
import Testing
@testable import TishkaCore

/// Every test works on a settings file of its own in a temporary folder. The real `~/.claude` is never named.
@Suite struct HooksInstallerTests {
    static let socket = URL(fileURLWithPath: "/tmp/tishka-tests/hook.sock")       // only ever spelled into a command
    static let current = "2.1.358 (Claude Code)"
    static var command: String { HooksInstaller.command(socket: socket) }

    let folder: HookTestFolder
    var file: URL { folder.file("claude/settings.json") }

    init() throws { folder = try HookTestFolder() }

    func write(_ text: String, mode: Int = 0o644) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
    }

    func text(_ url: URL? = nil) throws -> String { String(decoding: try Data(contentsOf: url ?? file), as: UTF8.self) }
    func settings() throws -> JSONValue { try JSONValue.parse(try Data(contentsOf: file)) }

    @discardableResult func install(_ version: String? = HooksInstallerTests.current, socket: URL = HooksInstallerTests.socket) throws -> HooksInstaller.Outcome {
        try HooksInstaller.install(file: file, socket: socket, claudeVersion: version)
    }

    func status(_ version: String? = HooksInstallerTests.current) -> HooksInstaller.Status.State {
        HooksInstaller.status(file: file, socket: Self.socket, claudeVersion: version).state
    }

    var backups: [String] { folder.names(in: "claude").filter { $0.contains(".tishka-backup-") } }
    /// Nothing half-written may stay behind, whatever happened.
    var leftovers: [String] { folder.names(in: "claude").filter { $0.hasPrefix(".") } }

    static func fixture() throws -> String {
        let url = try #require(Bundle.module.url(forResource: "settings-with-bob", withExtension: "json", subdirectory: "Fixtures/hooks"))
        return String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    /// Our handler for an event. Claude Code waits for the one that says the session is over: `claude -p` kills those in the background as it leaves.
    /// - Parameter before: the handler it was made of, if one was there.
    static func mine(_ event: String = "Stop", from before: JSONValue = ["type": "command"], socket: URL = HooksInstallerTests.socket) -> JSONValue {
        let call = HooksInstaller.call(socket: socket)
        var handler = before
        handler["command"] = .some(.string(call.command))
        if let args = call.args { handler["args"] = .some(.array(args.map(JSONValue.string))) }
        if event != "SessionEnd" { handler["async"] = .some(true) }
        return handler
    }

    /// What `JSON.stringify(settings, null, 2)` gives for our hooks alone, spelled out by hand.
    static func fresh(_ events: [String], socket: URL = HooksInstallerTests.socket) -> String {
        func quoted(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        let call = HooksInstaller.call(socket: socket)
        let args = call.args.map { ",\n            \"args\": [\n" + $0.map { "              " + quoted($0) }.joined(separator: ",\n") + "\n            ]" } ?? ""
        var text = "{\n  \"hooks\": {\n"
        for (index, event) in events.enumerated() {
            text += "    \"\(event)\": [\n      {\n"
            if event == "PreToolUse" || event == "PostToolUse" { text += "        \"matcher\": \"*\",\n" }
            text += "        \"hooks\": [\n          {\n            \"type\": \"command\",\n            \"command\": \(quoted(call.command))\(args)"
            text += event == "SessionEnd" ? "" : ",\n            \"async\": true"
            text += "\n          }\n        ]\n      }\n    ]" + (index == events.count - 1 ? "\n" : ",\n")
        }
        return text + "  }\n}\n"
    }

    /// The handlers of one event that are not ours, in order.
    static func foreign(_ settings: JSONValue, _ event: String) -> [JSONValue] {
        (settings["hooks"]?[event]?.array ?? []).flatMap { $0["hooks"]?.array ?? [] }.filter { !HooksInstaller.isOurs($0) }
    }

    static func ours(_ settings: JSONValue, _ event: String) -> [JSONValue] {
        (settings["hooks"]?[event]?.array ?? []).flatMap { $0["hooks"]?.array ?? [] }.filter(HooksInstaller.isOurs)
    }

    // MARK: The command

    @Test func theCommandSpelledOut() {
        let usual = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".tishka/hook.sock")
        #expect(HooksInstaller.command(socket: usual) == #"curl -q -m 1 --unix-socket "$HOME/.tishka/hook.sock" -H 'Content-Type: application/json' -H "X-Tishka-App: $__CFBundleIdentifier" -H "X-Tishka-Term: $TERM_PROGRAM" --data-binary @- http://localhost/event >/dev/null 2>&1 || true #tishka"#)
        #expect(HooksInstaller.command(socket: URL(fileURLWithPath: "/tmp/second home/it's here/hook.sock"))
            .contains(#"--unix-socket '/tmp/second home/it'\''s here/hook.sock' -H"#))
        #expect(HooksInstaller.command(socket: URL(fileURLWithPath: "/tmp/a/../b/hook.sock")).contains("--unix-socket '/tmp/b/hook.sock' "))
        #expect(HooksInstaller.isOurs(["type": "command", "command": .string(Self.command)]))
    }

    @Test func onlyTheMarkerMakesAHandlerOurs() {
        for command in ["x #tishka", "x #tishka \n", "#tishka", "curl … || true\t#tishka"] {
            #expect(HooksInstaller.isOurs(["command": .string(command)]), "\(command)")
        }
        for command in ["x #bob", "x#tishka", "x #tishka y", "x #TISHKA", "x #tishka2", "", "x # tishka"] {
            #expect(!HooksInstaller.isOurs(["command": .string(command)]), "\(command)")
        }
        for handler: JSONValue in [["command": 5], ["command": ["x #tishka"]], ["url": "x #tishka"], "x #tishka", [], .null] {
            #expect(!HooksInstaller.isOurs(handler))
        }
    }

    // MARK: A fresh file

    @Test func aMissingFileIsCreated() throws {
        #expect(status() == .noFile)
        #expect(try install() == .changed(backup: nil))
        #expect(try text() == Self.fresh(HooksInstaller.events))
        #expect(HookTestFolder.has(file, mode: 0o600))
        #expect(status() == .installed)
        #expect(folder.names(in: "claude") == ["settings.json"])
    }

    @Test func installingTwiceChangesNothing() throws {
        try install()
        let once = try text()
        #expect(try install() == .unchanged)
        #expect(try text() == once)
        #expect(backups.isEmpty)
    }

    @Test func uninstallingWhatWasNeverThere() throws {
        #expect(try HooksInstaller.uninstall(file: file) == .unchanged)
        #expect(folder.names() == [])                               // not even the folder was made

        try write("{\n  \"model\": \"opus\"\n}\n")
        #expect(try HooksInstaller.uninstall(file: file) == .unchanged)
        #expect(try text() == "{\n  \"model\": \"opus\"\n}\n")
        #expect(backups.isEmpty)
    }

    @Test func blankFilesCountAsEmptySettings() throws {
        try write("")
        #expect(status() == .notInstalled)
        #expect(try HooksInstaller.uninstall(file: file) == .unchanged)
        #expect(try text() == "")
        #expect(try install() == .changed(backup: nil))             // nothing in it worth keeping
        #expect(try text() == Self.fresh(HooksInstaller.events))

        try write(" \n\t\n")
        #expect(try HooksInstaller.uninstall(file: file) == .unchanged)
        #expect(try text() == " \n\t\n")
        guard case .changed(let backup?) = try install() else { Issue.record("no backup"); return }
        #expect(try text(backup) == " \n\t\n")
        #expect(try HooksInstaller.uninstall(file: file) != .unchanged)
        #expect(try text() == "{}\n")
    }

    // MARK: Next to other people's hooks

    @Test func everythingElseSurvivesAndUninstallGivesTheBytesBack() throws {
        let original = try Self.fixture()
        try write(original)
        let before = try settings()
        #expect(status() == .notInstalled)

        guard case .changed(let backup?) = try install() else { Issue.record("no backup"); return }
        #expect(try text(backup) == original)
        #expect(status() == .installed)
        let after = try settings()

        // Every key that was there is still there, in its place, and nothing but "hooks" changed.
        #expect(after.members?.map(\.key) == before.members?.map(\.key))
        for member in before.members ?? [] where member.key != "hooks" { #expect(after[member.key] == member.value, "\(member.key)") }
        #expect(try text().contains("\"ratio\": 1.50,\n  \"big\": 1e3,"))

        // Their events keep their order; ours come after. Their groups keep their order; ours come after.
        let events = try #require(after["hooks"]?.members?.map(\.key))
        #expect(events == (before["hooks"]?.members?.map(\.key) ?? []) + ["PostToolBatch", "SessionEnd", "Interrupt"])
        for event in before["hooks"]?.members ?? [] {
            let groups = try #require(after["hooks"]?[event.key]?.array)
            #expect(Array(groups.prefix(event.value.array?.count ?? 0)) == event.value.array, "\(event.key)")
        }
        for event in HooksInstaller.events {
            let groups = try #require(after["hooks"]?[event]?.array)
            let expected: JSONValue = event == "PreToolUse" || event == "PostToolUse"
                ? ["matcher": "*", "hooks": [Self.mine(event)]] : ["hooks": [Self.mine(event)]]
            #expect(groups.last == expected, "\(event)")
            #expect(Self.ours(after, event).count == 1)
        }
        // The reference's hooks are exactly as they were: ten of them.
        let bob = (after["hooks"]?.members ?? []).flatMap { Self.foreign(after, $0.key) }.filter { $0["command"]?.string?.hasSuffix("#bob") == true }
        #expect(bob.count == 10)
        #expect(after["hooks"]?["PreCompact"] == [])

        #expect(try HooksInstaller.uninstall(file: file) != .unchanged)
        #expect(try text() == original)
        #expect(status() == .notInstalled)
        #expect(leftovers.isEmpty)
    }

    @Test func aFileThatOnlyLooksDifferentIsNotRewritten() throws {
        try install()
        // The same values as a person might reformat them: four spaces, no final newline.
        let reformatted = try settings().serialized(indent: "    ")
        try write(reformatted)
        #expect(status() == .installed)
        #expect(try install() == .unchanged)
        #expect(try text() == reformatted)
    }

    // MARK: Updating ours

    @Test func anOutdatedCommandIsReplacedWhereItStands() throws {
        let old = "curl -s -m 1 -o /dev/null --unix-socket '/old/place/hook.sock' --data-binary @- http://localhost/event || true #tishka"
        let original = """
        {
          "hooks": {
            "Stop": [
              {
                "hooks": [
                  {
                    "command": "\(old)",
                    "timeout": 3,
                    "type": "command"
                  }
                ]
              },
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "~/bin/after.sh"
                  }
                ]
              }
            ]
          },
          "model": "opus"
        }

        """
        try write(original, mode: 0o640)
        #expect(status() == .outdated)
        guard case .changed(let backup?) = try install() else { Issue.record("no backup"); return }
        #expect(try text(backup) == original)
        #expect(HookTestFolder.has(backup, mode: 0o640))
        #expect(HookTestFolder.has(file, mode: 0o640))

        let after = try settings()
        // Still first in its event, its own extra key kept, the missing one added at the end.
        #expect(after["hooks"]?["Stop"]?[0] == ["hooks": [Self.mine(from: ["command": "", "timeout": 3, "type": "command"])]])
        #expect(after["hooks"]?["Stop"]?[1] == ["hooks": [["type": "command", "command": "~/bin/after.sh"]]])
        #expect(after.members?.map(\.key) == ["hooks", "model"])
        #expect(after["hooks"]?.members?.first?.key == "Stop")
        #expect(status() == .installed)
        #expect(try install() == .unchanged)

        // Another socket is another command.
        #expect(HooksInstaller.status(file: file, socket: URL(fileURLWithPath: "/elsewhere/hook.sock"), claudeVersion: Self.current).state == .outdated)
        #expect(try install(socket: URL(fileURLWithPath: "/elsewhere/hook.sock")) != .unchanged)
        #expect(try text().contains("/elsewhere/hook.sock") && !(try text().contains("/tmp/tishka-tests")))
    }

    @Test func aGroupWeShareIsNotBentToOurNeeds() throws {
        func group(matcher: String?) -> JSONValue {
            var group: JSONValue = ["hooks": [["type": "command", "command": "theirs.sh"], ["type": "command", "command": "old #tishka", "async": true]]]
            if let matcher { group = ["matcher": .string(matcher), "hooks": group["hooks"] ?? []] }
            return group
        }
        // It matches every tool already: ours is brought up to date in place.
        try write((["hooks": ["PreToolUse": [group(matcher: nil)], "PostToolUse": [group(matcher: "")], "PermissionRequest": [group(matcher: "*")]]] as JSONValue).serialized(indent: "  "))
        try install()
        var after = try settings()
        let mine = Self.mine(from: ["type": "command", "command": "old #tishka", "async": true])
        #expect(after["hooks"]?["PreToolUse"] == [["hooks": [["type": "command", "command": "theirs.sh"], mine]]])
        #expect(after["hooks"]?["PostToolUse"] == [["matcher": "", "hooks": [["type": "command", "command": "theirs.sh"], mine]]])
        #expect(after["hooks"]?["PermissionRequest"] == [["matcher": "*", "hooks": [["type": "command", "command": "theirs.sh"], mine]]])

        // It is narrowed to one tool, and that is their choice: ours moves out into a group of its own.
        try write((["hooks": ["PreToolUse": [group(matcher: "Bash")]]] as JSONValue).serialized(indent: "  "))
        try install()
        after = try settings()
        #expect(after["hooks"]?["PreToolUse"] == [["matcher": "Bash", "hooks": [["type": "command", "command": "theirs.sh"]]], ["matcher": "*", "hooks": [Self.mine()]]])
    }

    @Test func aGroupOfOursGetsItsMatcherBack() throws {
        let old = Self.mine()
        try write((["hooks": ["PostToolUse": [["matcher": "Bash", "hooks": [old]]], "Stop": [["matcher": "x", "hooks": [old]]],
                              "PreToolUse": [["hooks": [old]]]]] as JSONValue).serialized(indent: "  "))
        #expect(status() == .outdated)
        try install()
        let after = try settings()
        #expect(after["hooks"]?["PostToolUse"] == [["matcher": "*", "hooks": [old]]])
        #expect(after["hooks"]?["Stop"] == [["hooks": [old]]])
        #expect(after["hooks"]?["PreToolUse"] == [["hooks": [old]]])            // no matcher means every tool: left as it is
    }

    @Test func copiesOfOursBecomeOne() throws {
        let old: JSONValue = ["type": "command", "command": "one #tishka", "async": true]
        try write((["hooks": ["Stop": [["hooks": [old]], ["hooks": [["type": "command", "command": "theirs.sh"]]], ["hooks": [old, old]]],
                              "SessionStart": [["hooks": [old]]]]] as JSONValue).serialized(indent: "  "))
        try install()
        let after = try settings()
        #expect(after["hooks"]?["Stop"] == [["hooks": [["type": "command", "command": "theirs.sh"]]],
                                            ["hooks": [Self.mine()]]])
        // An event we do not listen to (any more): ours leaves it, and the event with it.
        #expect(after["hooks"]?["SessionStart"] == nil)
        for event in HooksInstaller.events { #expect(Self.ours(after, event).count == 1, "\(event)") }
    }

    // MARK: Which Claude Code

    /// The events only a Claude Code gets that says it is new enough.
    static let newest = ["PostToolBatch", "Interrupt"]

    /// Which of our events each Claude Code is spared, because it does not know them yet.
    @Test(arguments: [
        ("2.1.335", []), ("2.1.358 (Claude Code)", []), ("2.2.0", []), ("3.0.0 (Claude Code)", []), ("v2.10.1", []), ("claude 2.1.1000-beta.2", []),
        ("2.1.334 (Claude Code)", ["Interrupt"]), ("2.1.118", ["Interrupt"]),
        ("2.1.117", ["PostToolBatch", "Interrupt"]), ("2.1.78", ["PostToolBatch", "Interrupt"]),
        ("2.1.77", ["PostToolBatch", "StopFailure", "Interrupt"]), ("2.0.56", ["PostToolBatch", "StopFailure", "Interrupt"]),
        ("2.0.55", ["PostToolUseFailure", "PostToolBatch", "StopFailure", "Interrupt"]), ("2.0.45", ["PostToolUseFailure", "PostToolBatch", "StopFailure", "Interrupt"]),
        ("2.0.44", ["PostToolUseFailure", "PostToolBatch", "PermissionRequest", "StopFailure", "Interrupt"]),
        ("2.0.42", ["PostToolUseFailure", "PostToolBatch", "PermissionRequest", "StopFailure", "SubagentStart", "Interrupt"]),
        ("1.0.84", ["PostToolUseFailure", "PostToolBatch", "PermissionRequest", "StopFailure", "SubagentStart", "SessionEnd", "Interrupt"]),
        ("1.0.40", ["UserPromptSubmit", "PostToolUseFailure", "PostToolBatch", "PermissionRequest", "StopFailure", "SubagentStart", "SubagentStop", "SessionEnd", "Interrupt"]),
        // It did not say, or not in words we know: taken for one that is not brand-new.
        (nil, newest), ("", newest), ("unknown", newest), ("2.1", newest), ("99999999999999999999.1.1", newest),
    ] as [(String?, [String])])
    func eachClaudeCodeGetsTheEventsItKnows(_ version: String?, _ spared: [String]) {
        #expect(HooksInstaller.events(for: version) == HooksInstaller.events.filter { !spared.contains($0) })
    }

    @Test func theNewestEventsOnlyForAClaudeCodeThatKnowsThem() throws {
        // Not known: they are not added.
        let older = HooksInstaller.events.filter { !Self.newest.contains($0) }
        try install(nil)
        #expect(try text() == Self.fresh(older))
        #expect(status(nil) == .installed)
        #expect(status() == .outdated)                              // a newer Claude Code would get two more
        // Known and new enough: added, after those that are there.
        try install()
        #expect(try text() == Self.fresh(older + Self.newest))
        // Not known again: those that are there stay, and are kept current.
        #expect(status(nil) == .installed)
        #expect(try install(nil) == .unchanged)
        try install(nil, socket: URL(fileURLWithPath: "/elsewhere/hook.sock"))
        #expect(try text() == Self.fresh(older + Self.newest, socket: URL(fileURLWithPath: "/elsewhere/hook.sock")))
        // Known and too old for one: it goes, since that Claude Code would complain about it at every start.
        #expect(status("2.1.334 (Claude Code)") == .outdated)
        try install("2.1.334 (Claude Code)")
        #expect(try text() == Self.fresh(older + ["PostToolBatch"]))
    }
}
