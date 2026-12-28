import Foundation
import Testing
@testable import TishkaCore

/// Every byte that is not ours stays as it was, however the file is written.
extension HooksInstallerTests {
    /// Files as people and other programs write them. None of ours in them, and no empty `hooks`.
    static let layouts: [String] = [
        // four spaces, short lists on one line, escapes of every kind, no newline at the end
        """
        {
            "permissions": {"allow": ["Bash(ls)", "Read(~/.zshrc)"], "deny": []},
            "note": "\\u0434\\u043e\\u043c \\/ caf\\u00E9 café \\ud83d half",
            "hooks": {
                "Stop": [{"hooks": [{"type": "command", "command": "say \\u0433\\u043e\\u0442\\u043e\\u0432\\u043e"}]}],
                "PreToolUse": [
                    { "matcher": "Bash", "hooks": [ { "type": "command", "command": "~/check.sh" } ] }
                ]
            },
            "ratio": 1.50, "big": 1E3
        }
        """,
        // tabs, and `hooks` first
        "{\n\t\"hooks\": {\n\t\t\"Notification\": [\n\t\t\t{\n\t\t\t\t\"hooks\": [\n\t\t\t\t\t{\n\t\t\t\t\t\t\"type\": \"command\",\n\t\t\t\t\t\t\"command\": \"ding\"\n\t\t\t\t\t}\n\t\t\t\t]\n\t\t\t}\n\t\t]\n\t},\n\n\t\"model\": \"opus\"\n}\n",
        // Windows line ends behind a byte-order mark
        "\u{FEFF}{\r\n  \"model\": \"opus\",\r\n  \"env\": {}\r\n}\r\n",
        // all on one line
        "{\"model\":\"opus\",\"hooks\":{\"Stop\":[{\"hooks\":[{\"type\":\"command\",\"command\":\"x\"}]}]}}",
        "{ \"model\": \"opus\" }\n\n",
        // brackets hugging, blanks in odd places
        "{\n  \"hooks\": {\n    \"SubagentStop\": [{\n      \"hooks\": [{\n        \"type\": \"command\",\n        \"command\": \"x\"\n      }]\n    }]\n  } ,\n  \"model\" : \"opus\"  }\n",
        "\n\n  {\n  \"model\"\n:\n\"opus\"\n\n}\n\n\n",
        "{}",
        "{}\n",
    ]

    @Test(arguments: layouts) func whatIsNotOursKeepsItsBytes(_ original: String) throws {
        try write(original)
        try install()
        let installed = try text()
        #expect(status() == .installed)
        // Installing only ever puts something in between: take that away and the original is left.
        var left = Array(original.utf8)[...]
        for byte in installed.utf8 where byte == left.first { left = left.dropFirst() }
        #expect(left.isEmpty, "lost from \(String(decoding: left, as: UTF8.self)) on, in\n\(installed)")

        #expect(try install() == .unchanged)
        try HooksInstaller.uninstall(file: file)
        #expect(try text() == original)
        #expect(try Data(contentsOf: file) == Data(original.utf8))      // `==` on text would take é for e and an accent
        try install()
        #expect(try text() == installed)
    }

    /// Bytes that are no text at all: half a character in a string. Claude Code reads the file, so do we, and they stay.
    @Test func bytesThatAreNotTextStay() throws {
        let original = Data("{\n  \"note\": \"half ".utf8) + [0xD0] + Data("\",\n  \"model\": \"opus\"\n}\n".utf8)
        try write("")
        try original.write(to: file)
        try install()
        #expect(try Data(contentsOf: file).starts(with: original.dropLast(3)))
        try HooksInstaller.uninstall(file: file)
        #expect(try Data(contentsOf: file) == original)
    }

    /// An older hook of ours is brought up to date where it stands: only its command's text changes.
    @Test func anUpdateChangesOnlyItsOwnWords() throws {
        try write(Self.layouts[0])
        try install()
        let installed = try text()
        try write(installed.replacingOccurrences(of: "/tmp/tishka-tests/hook.sock", with: "/an/older/place.sock"))
        #expect(status() == .outdated)
        try install()
        #expect(try text() == installed)
    }

    /// Random settings in random layouts: what `uninstall` leaves is what `install` found, byte for byte.
    @Test func anyLayoutComesBack() throws {
        var random = HookTestRandom(seed: 9)
        let theirs: JSONValue = ["hooks": [["type": "command", "command": "theirs.sh"]]]
        for round in 0..<200 {
            var members = (0..<Int.random(in: 1...3, using: &random)).map { JSONValue.Member("m\($0)", JSONPatchTests.value(2, &random)) }
            if Bool.random(using: &random) {
                let events = (HooksInstaller.events + ["SessionStart"]).shuffled(using: &random).prefix(Int.random(in: 1...4, using: &random))
                members.insert(.init("hooks", .object(events.map { .init($0, .array(Array(repeating: theirs, count: Int.random(in: 1...2, using: &random)))) })),
                               at: Int.random(in: 0...members.count, using: &random))
            }
            let original = JSONPatchTests.scrawl(.object(members), &random)
            try write(original)
            try install()
            try HooksInstaller.uninstall(file: file)
            guard try Data(contentsOf: file) == Data(original.utf8) else { Issue.record("round \(round): \(original)\ncame back as\n\(try text())"); return }
        }
    }

    /// Ours twice in one event, once beside somebody else's: one goes, one is written anew, and theirs is not touched.
    @Test(arguments: [true, false]) func aNeighbourOfOursKeepsItsBytes(_ installing: Bool) throws {
        let theirs = #"{"type":"command",  "command":"say \u0433\u043e \/x"}"#, ours = #"{"type":"command","command":"old || true #tishka"}"#
        try write("{\"hooks\": {\"Stop\": [{\"hooks\": [\(ours)]}, {\"hooks\": [\(ours), \(theirs)]}, {\"hooks\": [\(theirs)]}]}}\n")
        if installing { try install() } else { try HooksInstaller.uninstall(file: file) }
        let left = try text()
        #expect(left.hasPrefix("{\"hooks\": {\"Stop\": [{\"hooks\": [\(theirs)]}, {\"hooks\": [\(theirs)]}" + (installing ? "," : "]}}\n")), "\(left)")
    }

    /// Whoever's hooks stand in whichever groups: after an install, and after an uninstall, theirs are all there as they were written, in their order.
    @Test func theirHooksKeepTheirBytes() throws {
        var random = HookTestRandom(seed: 10)
        for round in 0..<400 {
            var theirs: [String] = []
            let groups = (0..<Int.random(in: 1...4, using: &random)).map { _ -> String in
                let handlers = (0..<Int.random(in: 1...3, using: &random)).map { _ -> String in
                    if Bool.random(using: &random) { return (Bool.random(using: &random) ? Self.mine() : ["type": "command", "command": "an older one #tishka", "async": true]).serialized() }
                    theirs.append(JSONPatchTests.scrawl(["command": .string(["го/x", "\"ding\"", "x"].randomElement(using: &random)!)], &random))
                    return theirs.last!
                }
                return "{\"hooks\": [" + handlers.joined(separator: ", ") + "]}"
            }
            let original = "{\"hooks\": {\"Stop\": [" + groups.joined(separator: ", ") + "]}}"
            for installing in [true, false] {
                try write(original)
                if installing { try install() } else { try HooksInstaller.uninstall(file: file) }
                var rest = try Data(contentsOf: file)[...]
                for handler in theirs {
                    guard let found = rest.range(of: Data(handler.utf8)) else { Issue.record("round \(round): \(handler) is gone from\n\(original)\nin\n\(try text())"); return }
                    rest = rest[found.upperBound...]
                }
            }
        }
    }
}
