import Foundation
import Testing
@testable import TishkaCore

@Suite struct MenuActionTests {
    /// The settings as the file holds them: the file's own key names, independent of the menu's table.
    private func json(_ settings: Settings) throws -> [String: JSONValue] {
        let members = try #require(try JSONValue.parse(settings.encoded()).members)
        return Dictionary(members.map { ($0.key, $0.value) }, uniquingKeysWith: { $1 })
    }

    @Test(arguments: MenuAction.Flag.allCases)
    func switchingAFlagChangesThatSettingAndNoOther(flag: MenuAction.Flag) throws {
        for value in [true, false] {
            let before = Settings()
            var after = before
            MenuAction.Setting.set(flag, value).apply(to: &after)

            var expected = try json(before)
            #expect(expected[flag.rawValue] != nil)   // a key the file really has, not one this test invents
            expected[flag.rawValue] = .bool(value)
            #expect(try json(after) == expected)
        }
    }

    @Test func aChoiceWritesItsOwnSetting() throws {
        let changes: [(MenuAction.Setting, key: String, value: String)] = [
            (.provider("gemini"), "provider", "gemini"),
            (.language("ru"), "language", "ru"),
            (.display("builtin"), "display", "builtin"),
            (.dictationKey("rightOption"), "dictationKey", "rightOption"),
            (.voiceLanguage("ru-RU"), "voiceLanguage", "ru-RU"),
        ]
        for (change, key, value) in changes {
            var settings = Settings()
            change.apply(to: &settings)
            var expected = try json(Settings())
            #expect(expected[key] != nil)
            expected[key] = .string(value)
            #expect(try json(settings) == expected)
        }
    }

    @Test func hotKeysAreWrittenTheWayMacOSWritesThem() {
        #expect(HotKey.handsFree.label == "⇧⌘Space")
        #expect(HotKey.chat.label == "⌃Space" && HotKey.chatToo.label == "⌥⇧Space" && HotKey.chatToo.caps == ["⌥", "⇧", "Space"])
        #expect(HotKey.micMute.label == "⌥⇧M")
        #expect(HotKey.allow.label == "⌘↩")
        #expect(HotKey.allowKeypad.label == "⌘⌤")
        #expect(HotKey.cancel.label == "⌘⎋")
        #expect(HotKey(.q, [.command, .shift, .option, .control]).label == "⌃⌥⇧⌘Q")
    }
}
