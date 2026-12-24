import Foundation
import Testing
@testable import TishkaCore

@Suite struct JSONValueTests {
    @Test func keepsKeyOrderAndNumbersAsWritten() throws {
        let text = #"{"zeta":1,"alpha":1.0,"mid":1e3,"neg":-0.5,"list":[3,2,1]}"#
        let v = try JSONValue.parse(text)
        #expect(v.members?.map(\.key) == ["zeta", "alpha", "mid", "neg", "list"])
        #expect(v.serialized() == text)
    }

    @Test func prettyOutputMatchesJSONStringify() throws {
        let v = try JSONValue.parse(#"{"a":1,"b":[1,{"c":null}],"d":{},"e":[],"f":"x"}"#)
        let expected = """
        {
          "a": 1,
          "b": [
            1,
            {
              "c": null
            }
          ],
          "d": {},
          "e": [],
          "f": "x"
        }
        """
        #expect(v.serialized(indent: "  ") == expected)
    }

    @Test func stringsRoundTrip() throws {
        let tricky = "quote \" backslash \\ newline \n tab \t bell \u{07} emoji 🫥 кириллица / slash"
        let v = JSONValue.string(tricky)
        #expect(try JSONValue.parse(v.serialized()) == v)
        #expect(v.serialized().contains("\\u0007"))
        #expect(v.serialized().contains("/ slash"))   // a slash is not escaped
    }

    @Test func escapesAndSurrogates() throws {
        #expect(try JSONValue.parse(#""\u0041\n\/\ud83e\udee5""#).string == "A\n/🫥")
        #expect(try JSONValue.parse(#""a\ud83e""#).string == "a\u{FFFD}")           // lone high half
        #expect(try JSONValue.parse(#""\udee5b""#).string == "\u{FFFD}b")           // lone low half
        #expect(try JSONValue.parse(#""\ud83e\u0041""#).string == "\u{FFFD}A")      // high half, then a plain escape
    }

    @Test func accessors() throws {
        let v = try JSONValue.parse(#"{"s":"x","i":7,"f":1.5,"whole":2.0,"b":true,"n":null,"a":[1,2]}"#)
        #expect(v["s"]?.string == "x")
        #expect(v["i"]?.int == 7)
        #expect(v["f"]?.int == nil)
        #expect(v["f"]?.double == 1.5)
        #expect(v["whole"]?.int == 2)
        #expect(v["b"]?.bool == true)
        #expect(v["n"]?.isNull == true)
        #expect(v["a"]?[1]?.int == 2)
        #expect(v["a"]?[5] == nil)
        #expect(v["missing"] == nil)
        #expect(v["s"]?["nested"] == nil)
    }

    @Test func settingKeysKeepsPositions() throws {
        var v = try JSONValue.parse(#"{"a":1,"b":2,"c":3}"#)
        v["b"] = "two"
        v["d"] = [true]
        v["a"] = nil
        #expect(v.serialized() == #"{"b":"two","c":3,"d":[true]}"#)
    }

    @Test func aRepeatedKeyResolvesToItsLastValue() throws {
        let v = try JSONValue.parse(#"{"k":1,"k":2}"#)
        #expect(v["k"]?.int == 2)
    }

    @Test func literalsAndConversions() {
        let v: JSONValue = ["name": "t", "n": 3, "ok": true, "x": nil, "list": [1.5, "a"]]
        #expect(v.serialized() == #"{"name":"t","n":3,"ok":true,"x":null,"list":[1.5,"a"]}"#)
        #expect(JSONValue(2.0).serialized() == "2")
        #expect(JSONValue(Double.nan) == .null)
    }

    @Test func skipsAByteOrderMarkAndSurroundingSpace() throws {
        var data = Data([0xEF, 0xBB, 0xBF])
        data.append(Data(" \n\t{ \"a\" : [ ] }\r\n".utf8))
        #expect(try JSONValue.parse(data) == ["a": []])
    }

    @Test(arguments: [
        "", "{", "[1,]", "{\"a\":1,}", "{a:1}", "01", "1.", "-", "1e", "\"abc", "\"a\nb\"", "\"\\x\"", "tru", "nul", "[1] x", "{\"a\" 1}", "\"\\u12G4\"",
    ])
    func rejectsInvalidInput(_ text: String) {
        #expect(throws: JSONError.self) { try JSONValue.parse(text) }
    }

    @Test func refusesHostileNesting() {
        let deep = String(repeating: "[", count: 100_000)
        #expect(throws: JSONError.self) { try JSONValue.parse(deep) }
        let fine = String(repeating: "[", count: 200) + String(repeating: "]", count: 200)
        #expect(throws: Never.self) { try JSONValue.parse(fine) }
    }

    @Test func aLargePayloadParsesQuickly() throws {
        // A hook payload carrying a whole file: about 2 MB of string with escapes.
        let body = String(repeating: "let x = \\\"value\\\"\\n", count: 100_000)
        let text = "{\"tool_input\":{\"content\":\"\(body)\"},\"hook_event_name\":\"PreToolUse\"}"
        let start = Date()
        let v = try JSONValue.parse(text)
        #expect(v["hook_event_name"]?.string == "PreToolUse")
        #expect((v["tool_input"]?["content"]?.string?.count ?? 0) > 1_000_000)
        #expect(Date().timeIntervalSince(start) < 2)
    }
}
