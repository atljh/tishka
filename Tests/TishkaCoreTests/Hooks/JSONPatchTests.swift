import Foundation
import Testing
@testable import TishkaCore

@Suite struct JSONPatchTests {
    static func apply(_ new: JSONValue, to source: String) throws -> String {
        let text = Data(source.utf8)
        return String(decoding: JSONPatch.apply(new, to: text, holding: try JSONValue.parse(text)), as: UTF8.self)
    }

    @Test(arguments: [
        // something new is laid out like what is there
        ("{\n    \"a\": 1\n}", #"{"a": 1, "b": {"c": [true, {}]}}"#, "{\n    \"a\": 1,\n    \"b\": {\n        \"c\": [\n            true,\n            {}\n        ]\n    }\n}"),
        ("{\n\t\"a\": [\n\t\t1\n\t]\n}\n", #"{"a": [1, {"b": 2}]}"#, "{\n\t\"a\": [\n\t\t1,\n\t\t{\n\t\t\t\"b\": 2\n\t\t}\n\t]\n}\n"),
        ("{\r\n  \"a\": 1\r\n}\r\n", #"{"a": 1, "b": [2]}"#, "{\r\n  \"a\": 1,\r\n  \"b\": [\r\n    2\r\n  ]\r\n}\r\n"),
        ("{\"a\": 1}", #"{"a": 1, "b": {"c": [2]}}"#, "{\"a\": 1, \"b\": {\"c\":[2]}}"),
        ("{ \"a\": [1] }\n", #"{"a": [1, 2]}"#, "{ \"a\": [1, 2] }\n"),
        ("{\n  \"a\": [{\n    \"b\": 1\n  }]\n}", #"{"a": [{"b": 1, "c": 2}, 3]}"#, "{\n  \"a\": [{\n    \"b\": 1,\n    \"c\": 2\n  }, 3]\n}"),
        // into empty brackets
        ("{}", #"{"a": 1}"#, "{\n  \"a\": 1\n}"),
        ("\n {} \n\n", #"{"a": []}"#, "\n {\n  \"a\": []\n} \n\n"),
        ("{\n\t\"a\": {}\n}\n", #"{"a": {"b": [1]}}"#, "{\n\t\"a\": {\n\t\t\"b\": [\n\t\t\t1\n\t\t]\n\t}\n}\n"),
        ("{\"a\": {}, \"b\": []}", #"{"a": {"c": 1}, "b": [2, 3]}"#, "{\"a\": {\"c\": 1}, \"b\": [2,3]}"),
        // taking out: the first, one between, the last, the only one
        ("{\n  \"a\": 1,\n  \"b\": 2 ,\n\n  \"c\": 3\n}", #"{"b": 2, "c": 3}"#, "{\n  \"b\": 2 ,\n\n  \"c\": 3\n}"),
        ("{\n  \"a\": 1,\n  \"b\": 2 ,\n\n  \"c\": 3\n}", #"{"a": 1, "c": 3}"#, "{\n  \"a\": 1,\n\n  \"c\": 3\n}"),
        ("{\n  \"a\": 1,\n  \"b\": 2 ,\n\n  \"c\": 3\n}", #"{"a": 1, "b": 2}"#, "{\n  \"a\": 1,\n  \"b\": 2\n}"),
        ("[1, 2, 3, 2]", "[2, 2]", "[2, 2]"),
        ("{ \"a\" : [ 1 ] }", #"{"a": []}"#, "{ \"a\" : [] }"),
        ("\u{FEFF}{\n  \"a\": 1\n}\n", "{}", "\u{FEFF}{}\n"),
        // changing one thing in the middle of things written oddly
        ("{\"\\u0061\" :\"\\u0434\\/\",\"b\":  1.50 ,\"c\":[ 1E3,\"old\"]}", #"{"a": "д/", "b": 1.50, "c": [1E3, "new"]}"#, "{\"\\u0061\" :\"\\u0434\\/\",\"b\":  1.50 ,\"c\":[ 1E3,\"new\"]}"),
        ("[{\"k\": 1,\"x\": [\"}\\\"]\"]}, {\"k\": 2}]", #"[{"k": 1, "x": ["}\"]"]}, {"k": 3}]"#, "[{\"k\": 1,\"x\": [\"}\\\"]\"]}, {\"k\": 3}]"),
        // another kind of value altogether
        ("{\n  \"a\": 1\n}", #"{"a": {"b": 2}}"#, "{\n  \"a\": {\n    \"b\": 2\n  }\n}"),
        ("{\"a\": [1]}", #"{"a": {"b": 2}}"#, "{\"a\": {\"b\":2}}"),
        ("5", "[5]", "[\n  5\n]"),
        // nothing at all
        (" [ ]\n", "[]", " [ ]\n"),
    ])
    func writes(_ source: String, _ new: String, _ expected: String) throws {
        let result = try Self.apply(try JSONValue.parse(new), to: source)
        #expect(Data(result.utf8) == Data(expected.utf8), "\(result.debugDescription)")
        #expect(try JSONValue.parse(result) == JSONValue.parse(new))
    }

    // MARK: Random documents

    static func value(_ depth: Int, _ random: inout HookTestRandom) -> JSONValue {
        switch Int.random(in: depth > 0 ? 0...7 : 0...4, using: &random) {
        case 0: return .number(["0", "-1.50", "1E3", "12345678901234567890"].randomElement(using: &random)!)
        case 1: return [true, false, nil].randomElement(using: &random)!
        case 2, 3, 4: return .string(["", "x", "д/\"\\", "a,b", "]}", "e\u{301}", "👩‍👩‍👧‍👦", "line\nbreak"].randomElement(using: &random)!)
        case 5: return .array((0..<Int.random(in: 0...3, using: &random)).map { _ in value(depth - 1, &random) })
        default: return .object((0..<Int.random(in: 0...3, using: &random)).map { .init("k\($0)", value(depth - 1, &random)) })
        }
    }

    /// `value` written by somebody in a hurry: blanks of any kind between the tokens, escapes nobody asked for.
    static func scrawl(_ value: JSONValue, _ random: inout HookTestRandom) -> String {
        func blank() -> String { ["", "", " ", "\n", "\t", "\r\n", "\n\n    "].randomElement(using: &random)! }
        func string(_ text: String) -> String {
            "\"" + text.unicodeScalars.map { scalar -> String in
                if scalar.value > 0xFFFF { return String(scalar) }
                if "\"\\\n".unicodeScalars.contains(scalar) || Int.random(in: 0..<4, using: &random) == 0 { return "\\u" + String(format: "%04X", scalar.value) }
                return String(scalar)
            }.joined() + "\""
        }
        switch value {
        case .string(let text): return string(text)
        case .array(let items):
            let written = items.map { [blank(), scrawl($0, &random), blank()].joined() }
            return "[\(written.isEmpty ? blank() : written.joined(separator: ","))]"
        case .object(let members):
            let written = members.map { [blank(), string($0.key), blank(), ":", blank(), scrawl($0.value, &random), blank()].joined() }
            return "{\(written.isEmpty ? blank() : written.joined(separator: ","))}"
        default: return value.serialized()
        }
    }

    /// One change somewhere: something added, taken out, or replaced.
    static func changed(_ value: JSONValue, _ random: inout HookTestRandom) -> JSONValue {
        let new = JSONPatchTests.value(1, &random)
        switch value {
        case .array(var items):
            let index = Int.random(in: 0...items.count, using: &random)
            if index == items.count { items.append(new) } else if Bool.random(using: &random) { items.remove(at: index) } else { items[index] = changed(items[index], &random) }
            return .array(items)
        case .object(var members):
            let index = Int.random(in: 0...members.count, using: &random)
            if index == members.count { members.append(.init("new", new)) } else if Bool.random(using: &random) { members.remove(at: index) } else { members[index].value = changed(members[index].value, &random) }
            return .object(members)
        default: return new
        }
    }

    /// Whatever the document and whatever the change: the result holds the new value, and each member of the
    /// top level that stayed the same is there with the very bytes it had.
    @Test func anyChangeToAnyDocument() throws {
        var random = HookTestRandom(seed: 7)
        for round in 0..<3_000 {
            let members = (0..<4).map { JSONValue.Member("m\($0)", Self.value(3, &random)) }
            let pieces = members.map { "\"\($0.key)\": " + Self.scrawl($0.value, &random) }
            let source = "{ " + pieces.joined(separator: " ,\n") + "}"
            let old = JSONValue.object(members)
            var new = old
            for _ in 0..<Int.random(in: 1...3, using: &random) { new = Self.changed(new, &random) }

            let result = try Self.apply(new, to: source)
            guard try JSONValue.parse(result) == new else { Issue.record("round \(round): \(source)\nbecame\n\(result)\ninstead of \(new.serialized())"); return }
            for (member, piece) in zip(members, pieces) where new[member.key] == member.value {
                #expect(result.utf8.count >= piece.utf8.count && Data(result.utf8).range(of: Data(piece.utf8)) != nil, "round \(round): \(piece) is not in\n\(result)")
            }
        }
    }

    /// In the layout Claude Code writes, the patched text is what writing the whole value anew would give.
    @Test func inClaudeCodesOwnLayoutNobodyCanTell() throws {
        var random = HookTestRandom(seed: 8)
        for _ in 0..<2_000 {
            let old = JSONValue.object((0..<3).map { .init("m\($0)", Self.value(3, &random)) }), new = Self.changed(old, &random)
            #expect(try Self.apply(new, to: old.serialized(indent: "  ") + "\n") == new.serialized(indent: "  ") + "\n")
        }
    }
}
