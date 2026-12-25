import Foundation
import Testing
@testable import TishkaCore

@Suite struct KeyComboTests {
    @Test(arguments: [
        ("super+BackSpace", "cmd+delete"), ("shift+Command+q", "cmd+shift+q"), ("KP_Enter", "return"), ("Return+", "return"),
        ("+Return", "return"), ("fn+Return", "return"), ("Return+fn", "return"), ("a+Return", "return"), ("enter+Return", "return"),
        ("ctrl++j", "ctrl+j"), ("Page_Down", "pagedown"), ("Meta+Opt+Esc", "cmd+alt+escape"), ("cmd+Delete", "cmd+delete"),
        ("CONTROL+option+win+SHIFT+x", "cmd+ctrl+alt+shift+x"), ("shift", "shift"), ("", ""),
        ("cmd+del", "cmd+delete"), ("cmd+Forward_Delete", "cmd+delete"), ("fn+cmd+Delete", "cmd+delete"), ("ctrl+shift+J", "ctrl+shift+j"),
    ])
    func oneSpellingPerComboForTheRiskRules(written: String, normal: String) throws {
        // Read off the parsed combo: the rules cannot judge one key while another is pressed.
        #expect(try KeyCombo.parse(written).normalized == normal)
    }

    @Test func combosParseAsPeopleAndModelsWriteThem() throws {
        #expect(try KeyCombo.parse("ctrl+shift+Tab") == KeyCombo(modifiers: [.control, .shift], key: "tab"))
        #expect(try KeyCombo.parse("super+c") == KeyCombo(modifiers: .command, key: "c"))
        #expect(try KeyCombo.parse("Page_Down") == KeyCombo(key: "pagedown"))
        #expect(try KeyCombo.parse(" Cmd + Opt + ESC ") == KeyCombo(modifiers: [.command, .option], key: "escape"))
        #expect(try KeyCombo.parse("a+Return") == KeyCombo(key: "return"), "the last key named is the one pressed")
        #expect(try KeyCombo.parse("ctrl++o") == KeyCombo(modifiers: .control, key: "o"), "empty parts are dropped")
        #expect(try KeyCombo.parse("fn+F13") == KeyCombo(key: "f13"))
        #expect(try KeyCombo.parse("cmd+shift") == KeyCombo(modifiers: [.command, .shift], key: nil))
        #expect(try KeyCombo.parse("") == KeyCombo())
    }

    @Test func theKeypadEnterKeyCanBePressed() throws {
        let combo = try KeyCombo.parse("KP_Enter")
        #expect(combo.key == "kpenter" && KeyCombo.fixedCodes["kpenter"] == 76)
        #expect(try KeyCombo.parse("Return").key == "return" && KeyCombo.fixedCodes["return"] == 36)
    }

    @Test func deleteIsTheKeyAMacCallsDelete() throws {
        #expect(try KeyCombo.parse("Delete").key == "backspace" && KeyCombo.fixedCodes["backspace"] == 51)
        #expect(try KeyCombo.parse("cmd+BackSpace") == KeyCombo.parse("cmd+delete"))
        #expect(try KeyCombo.parse("Forward_Delete").key == "forwarddelete" && KeyCombo.fixedCodes["forwarddelete"] == 117)
        #expect(try KeyCombo.parse("fn+Delete") == KeyCombo(key: "forwarddelete"), "as Fn and Delete do on the keyboard itself")
        #expect(try KeyCombo.parse("fn+d") == KeyCombo(key: "d"), "fn+d starts dictation: what is pressed is the letter that was judged")
    }

    @Test(arguments: [("cmd+plus", "+"), ("cmd++", "+"), ("cmd+minus", "-"), ("cmd+comma", ","), ("cmd+,", ","), ("period", "."),
                      ("slash", "/"), ("cmd+bracketleft", "["), ("ё", "ё"), ("cmd+shift+P", "p")])
    func punctuationHasNamesAndCharactersAreKeys(written: String, key: String) throws {
        #expect(try KeyCombo.parse(written).key == key)
    }

    @Test(arguments: ["hyper+q", "cmd+ok", "send", "cmd+\u{07}", "ctrl+ab"])
    func whatIsNotAKeyIsAnError(written: String) {
        #expect(throws: HandsError.self) { try KeyCombo.parse(written) }
    }

    @Test func everyNamedKeyHasACode() {
        for name in KeyCombo.aliases.values where name.count > 1 { #expect(KeyCombo.fixedCodes[name] != nil, "\(name)") }
        #expect(KeyCombo.fixedCodes["tab"] == 48 && KeyCombo.fixedCodes["escape"] == 53 && KeyCombo.fixedCodes["f5"] == 96)
        #expect(KeyCombo.ansiCodes["a"] == 0 && KeyCombo.ansiCodes["v"] == 9 && KeyCombo.ansiShiftedCodes["+"] == 24)
    }
}

@Suite struct HandsInputRulesTests {
    @Test func escTwiceWithinSixTenthsOfASecondStops() {
        var esc = DoublePress()
        // The second of two close presses stops; the third starts a new pair; 0.7 s apart is two single presses.
        #expect([10.0, 10.6, 10.7, 11.4, 11.5].map { esc.press(at: $0) } == [false, true, false, false, true])
    }

    @Test func typedTextIsNeverSplitInsideACharacter() {
        #expect(TypingRules.chunks("hello") == ["hello"])
        #expect(TypingRules.chunks("") == [])
        #expect(TypingRules.chunks(String(repeating: "a", count: 40)).map(\.count) == [16, 16, 8])
        // An emoji is two UTF-16 units, a family of four is eleven: neither straddles two events.
        let text = String(repeating: "a", count: 15) + "😀" + "👨‍👩‍👧‍👦" + "b"
        let chunks = TypingRules.chunks(text)
        #expect(chunks == [String(repeating: "a", count: 15), "😀👨‍👩‍👧‍👦b"])
        #expect(chunks.joined() == text && chunks.allSatisfy { $0.utf16.count <= 16 })
        #expect(TypingRules.chunks("привет, мир: это довольно длинная строка").joined() == "привет, мир: это довольно длинная строка")
    }

    @Test func theBubbleShowsTheEndOfALongText() {
        #expect(TypingRules.bubble("short") == "short")
        let long = String(repeating: "x", count: 100) + String(repeating: "y", count: 700)
        #expect(TypingRules.bubble(long) == "…" + String(repeating: "y", count: 700))
    }
}
