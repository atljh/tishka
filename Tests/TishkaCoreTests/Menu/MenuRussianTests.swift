import Foundation
import Testing
@testable import TishkaCore

#if compiler(>=6.2)   // a test in a process of its own needs Swift 6.2
/// The Russian menu. The language is one global (`L10n.language`), and switching it would change
/// the strings under every test running beside this one, so the check runs in a process of its own.
///
/// To read both menus side by side after a change, name a file for them:
///
///     TISHKA_MENUS_TXT=.tmp/menus.txt swift test --filter MenuRussianTests
@Suite struct MenuRussianTests {
    @Test func theRussianMenuHasTheSameShapeAndNoEnglishLeftInIt() async {
        await #expect(processExitsWith: .success) {
            /// Names, and what the states bring with them: the same in every language.
            let names: Set<String> = ["Claude Code", "Claude", "Gemini", "GitHub", "fn", "English", "Русский", "Midnight City · M83",
                                      "No key yet", "why", "api", "Working", "1 working"]
            /// An example prompt is sent as written, so its text differs with the language and so does its action.
            func isPrompt(_ action: MenuAction?) -> Bool {
                if case .ask? = action { return true }
                return false
            }
            /// A language to speak in is written in itself.
            func isLanguage(_ action: MenuAction?) -> Bool {
                if case .setting(.voiceLanguage)? = action { return true }
                return false
            }
            var page = ""

            for state in MenuFixture.variety {
                L10n.language = .en
                let english = buildMenu(state).flat
                L10n.language = .ru
                let russian = buildMenu(state).flat

                #expect(english.count == russian.count)
                for (en, ru) in zip(english, russian) where !en.isSeparator {
                    page += en.label + (en.sublabel.map { "  [\($0)]" } ?? "") + " | " + ru.label + (ru.sublabel.map { "  [\($0)]" } ?? "") + "\n"
                    // The same row in both languages: only the words differ.
                    #expect((en.action, en.checked, en.enabled, en.hotKey, en.children.count) == (ru.action, ru.checked, ru.enabled, ru.hotKey, ru.children.count)
                            || isPrompt(en.action), "\(en.label) and \(ru.label) are not the same row")
                    if !names.contains(en.label), !isLanguage(en.action) {
                        #expect(ru.label.contains { ("а"..."я").contains($0) }, "\(ru.label) is not in Russian")
                    }
                    if let line = ru.sublabel, !names.contains(line) {
                        #expect(line.contains { ("а"..."я").contains($0) } || line.hasPrefix("Ключ"), "\(line) is not in Russian")
                    }
                    #expect(!ru.label.contains("—") && ru.sublabel?.contains("—") != true, "\(ru.label) has an em dash")
                }
                page += "\n"
            }
            if let file = ProcessInfo.processInfo.environment["TISHKA_MENUS_TXT"] {
                #expect((try? page.write(toFile: file, atomically: true, encoding: .utf8)) != nil, "could not write \(file)")
            }
        }
    }
}
#endif
