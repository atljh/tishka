import Foundation
import Testing
@testable import TishkaCore

/// The risk rules by themselves: an action and what it lands on in, a verdict out.
@Suite struct RiskRulesTests {
    private let message = HandsTarget(role: "AXTextArea", name: "Message", app: "Mail")
    private let noRole = HandsTarget(app: "Терминал", appID: "com.apple.Terminal")

    private func key(_ written: String, times: Int = 1) -> HandsAction {
        .key((try? KeyCombo.parse(written)) ?? KeyCombo(), written: written, repeats: times)
    }
    private func click(_ button: MouseButton = .left) -> HandsAction { .click(at: .zero, button: button, count: 1, modifiers: []) }
    private func named(_ name: String, role: String = "AXButton", app: String? = nil) -> HandsTarget { HandsTarget(role: role, name: name, app: app) }
    private func question(_ verdict: Verdict) -> String? { if case .ask(let question, _) = verdict { return question }; return nil }
    private func description(_ verdict: Verdict) -> String? { if case .decide(let description, _) = verdict { return description }; return nil }

    // MARK: - Clicks

    @Test func aControlNamedWithARiskyWordAsks() {
        #expect(RiskRules.check(.pressElement(1), target: named("Send")) == .ask("Click “Send”?", cover: .words(["send"])))
        for name in ["Place order", "Move to Trash", "Sign in", "Delete…", "Отправить", "Удалить заметку", "Force Quit", "Confirm"] {
            #expect(question(RiskRules.check(click(), target: named(name))) == "Click “\(name)”?", "\(name)")
        }
        for name in ["Search", "Sender details", "Posts", "Bookmarks", "Reservations", "Отправитель", "Развернуть"] {
            #expect(RiskRules.check(click(), target: named(name)) == .allow, "\(name): whole words only")
        }
        #expect(RiskRules.check(click(), target: nil) == .allow, "an unnamed control clicked by pixel passes the rules")
    }

    @Test func whichPointerActionsCountAsAClick() {
        let send = named("Send")
        #expect(question(RiskRules.check(click(.middle), target: send)) != nil)
        #expect(question(RiskRules.check(.drag(from: .zero, to: .zero, modifiers: []), target: send)) != nil)
        #expect(RiskRules.check(click(.right), target: send) == .allow, "a right click only opens a menu")
        #expect(RiskRules.check(.move(to: .zero), target: send) == .allow)
        #expect(RiskRules.check(.scroll(at: nil, direction: .down, amount: 3, modifiers: []), target: send) == .allow)
        #expect(RiskRules.check(.screenshot, target: send) == .allow && RiskRules.check(.wait(1), target: send) == .allow)
    }

    @Test func returnOrSpaceOnAFocusedRiskyButtonIsAClickOnIt() {
        #expect(question(RiskRules.check(key("space"), target: named("Delete"))) == "Press “Delete”?")
        #expect(question(RiskRules.check(key("Return"), target: named("Pay now"))) == "Press “Pay now”?")
        #expect(RiskRules.check(key("space"), target: named("Next")) == .allow)
        #expect(RiskRules.check(key("space"), target: named("Delete", role: "AXTextArea")) == .allow, "a space typed into text is a space")
    }

    // MARK: - Secrets

    @Test func passwordAndCodeFieldsAreNeverTypedInto() {
        let refusal = Verdict.refuse("That looks like a password or code field, so you need to type that yourself.")
        let secure = HandsTarget(role: "AXTextField", subrole: "AXSecureTextField")
        #expect(RiskRules.check(.type("hunter2"), target: secure) == refusal)
        #expect(RiskRules.check(.typeInto(element: 1, text: "123456"), target: named("Verification code", role: "AXTextField")) == refusal)
        for name in ["Password", "Passcode", "PIN", "CVV", "Card number", "One-time code", "API key", "2FA", "Пароль", "Код из SMS", "Номер карты"] {
            #expect(RiskRules.check(.type("x"), target: named(name, role: "AXTextField")) == refusal, "\(name)")
        }
        #expect(RiskRules.check(.type("x"), target: named("Search", role: "AXTextField")) == .allow)
        #expect(RiskRules.check(.type("x"), target: named("Shipping", role: "AXTextField")) == .allow, "“pin” inside a word is not a PIN")
        // One key at a time is still typing. Shortcuts are not.
        #expect(RiskRules.check(key("h"), target: secure) == refusal && RiskRules.check(key("shift+H"), target: secure) == refusal)
        #expect(RiskRules.check(key("cmd+a"), target: secure) == .allow && RiskRules.check(key("Tab"), target: secure) == .allow)
    }

    // MARK: - Keys

    @Test func dangerKeysAskWithTheirOwnSentence() {
        #expect(question(RiskRules.check(key("super+q"), target: message)) == "Press super+q? It quits the app.")
        #expect(question(RiskRules.check(key("cmd+BackSpace"), target: message)) == "Press cmd+BackSpace? It moves it to the Trash.")
        #expect(question(RiskRules.check(key("cmd+shift+Delete"), target: nil)) == "Press cmd+shift+Delete? It empties the Trash.")
        #expect(question(RiskRules.check(key("cmd+alt+BackSpace"), target: nil)) == "Press cmd+alt+BackSpace? It deletes it right away.")
        #expect(question(RiskRules.check(key("cmd+shift+q"), target: nil)) == "Press cmd+shift+q? It logs you out.")
        #expect(question(RiskRules.check(key("cmd+option+shift+Escape"), target: nil)) == "Press cmd+option+shift+Escape? It force-quits the app.")
        #expect(question(RiskRules.check(.holdKey(KeyCombo(modifiers: .command, key: "q"), written: "cmd+q", seconds: 2), target: nil)) != nil)
        #expect(RiskRules.check(key("cmd+t"), target: message) == .allow && RiskRules.check(key("cmd+w"), target: message) == .allow)
    }

    @Test func returnOutsideTerminalsIsForTheQuickCheckUnlessItOnlySearches() {
        #expect(description(RiskRules.check(key("Return"), target: message)) == "press Return in \"Message\"")
        #expect(description(RiskRules.check(key("KP_Enter"), target: message)) == "press KP_Enter in \"Message\"")
        #expect(description(RiskRules.check(key("cmd+Return"), target: message)) == "press cmd+Return in \"Message\"")
        #expect(description(RiskRules.check(key("Return"), target: nil)) == "press Return in that")
        #expect(RiskRules.check(key("shift+Return"), target: message) == .allow, "a line break in a chat box")
        #expect(RiskRules.check(key("Return"), target: HandsTarget(role: "AXTextField", subrole: "AXSearchField")) == .allow)
        for name in ["Search Mail", "Address and search bar", "Find", "URL", "Filter", "Поиск", "Адрес"] {
            #expect(RiskRules.check(key("Return"), target: named(name, role: "AXTextField")) == .allow, "\(name)")
        }
        #expect(description(RiskRules.check(key("cmd+Return"), target: named("Search", role: "AXTextField"))) != nil)
        #expect(description(RiskRules.check(.type("hello\n"), target: message)) == "type \"hello\\n\" (which presses Return) into \"Message\"")
        #expect(RiskRules.check(.type("hello"), target: message) == .allow)
        // What he asks when the check cannot answer.
        guard case .decide(_, let fallback) = RiskRules.check(key("Return"), target: message) else { return }
        #expect(fallback == "Press Return in “Message”?")
        guard case .decide(_, let bare) = RiskRules.check(key("Return"), target: nil) else { return }
        #expect(bare == "Press Return?")
    }

    // MARK: - Terminals and editors

    @Test func returnInATerminalShowsExactlyWhatWasTyped() {
        #expect(RiskRules.check(key("Return"), target: terminal, typed: "rm -rf ~") == .ask("Press Return in Terminal? I typed \"rm -rf ~\"."))
        for spelling in ["KP_Enter", "shift+Return", "cmd+Return", "ctrl+j", "ctrl+m", "ctrl+o", "Return+", "fn+Return", "a+Return", "ctrl+shift+m", "cmd+ctrl+j", "ctrl++o"] {
            #expect(question(RiskRules.check(key(spelling), target: terminal, typed: "ls"))?.hasPrefix("Press Return in Terminal?") == true, "\(spelling)")
        }
        #expect(question(RiskRules.check(.holdKey(KeyCombo(key: "return"), written: "Return", seconds: 1), target: terminal, typed: "ls")) != nil)
        #expect(RiskRules.check(key("Tab"), target: terminal) == .allow && RiskRules.check(key("ctrl+c"), target: terminal) == .allow)
    }

    @Test func theLineIsNeverCut() {
        let long = String(repeating: "echo padding; ", count: 20) + "rm -rf ~" + String(repeating: " ; echo more", count: 24)
        #expect(long.count > 570)
        #expect(question(RiskRules.check(key("Return"), target: terminal, typed: long)) == "Press Return in Terminal? I typed \(long.jsonQuoted).")
    }

    @Test func typedTextWithALineBreakAsksAboutEverythingBeforeItsLastOne() {
        #expect(question(RiskRules.check(.type("rf ~\necho"), target: terminal, typed: "rm -")) == "Press Return in Terminal? I typed \"rm -rf ~\".")
        #expect(question(RiskRules.check(.typeInto(element: 1, text: "ls\n"), target: terminal)) == "Press Return in Terminal? I typed \"ls\".")
        #expect(question(RiskRules.check(.type("\n"), target: terminal)) == "Press Return in Terminal? I can't tell what is on the line.")
        #expect(question(RiskRules.check(key("Return"), target: terminal)) == "Press Return in Terminal? I can't tell what is on the line.")
        #expect(RiskRules.check(.type("ls"), target: terminal) == .allow)
    }

    @Test func aTerminalIsKnownByNameOrBundleIDAndItsOneLineBoxesAreNot() {
        #expect(question(RiskRules.check(key("Return"), target: noRole, typed: "ls")) == "Press Return in Терминал? I typed \"ls\".")
        #expect(RiskRules.isShell(HandsTarget(role: "AXTextArea", app: "Code", appID: "com.microsoft.VSCode")))
        #expect(RiskRules.isShell(HandsTarget(role: "AXGroup", app: "Cursor", appID: "com.todesktop.230313mzl4w4u92")))
        for app in ["iTerm2", "Ghostty", "Warp", "kitty", "WezTerm", "Zed", "Windsurf", "Visual Studio Code", "PyCharm"] {
            #expect(RiskRules.isShell(HandsTarget(role: "AXTextArea", app: app, appID: app == "PyCharm" ? "com.jetbrains.pycharm" : nil)), "\(app)")
        }
        for app in ["Notes", "Safari", "Mail", "Slack", "Hyperlink", "Warpaint"] { #expect(!RiskRules.isShell(HandsTarget(role: "AXTextArea", app: app)), "\(app)") }
        #expect(!RiskRules.isShell(nil))
        // Find and go-to-file boxes inside an editor only find things.
        let box = HandsTarget(role: "AXTextField", name: "Search files", app: "Code", appID: "com.microsoft.VSCode")
        #expect(RiskRules.check(key("Return"), target: box) == .allow)
        // A terminal pane that calls itself a search field is still a terminal.
        #expect(question(RiskRules.check(key("Return"), target: HandsTarget(role: "AXTextArea", name: "search results", app: "Terminal"))) != nil)
    }

    // MARK: - The line at the prompt

    @Test func theLineFollowsWhatWasTypedPressedAndClicked() {
        func after(_ typed: String, _ action: HandsAction, _ target: HandsTarget? = terminal) -> String { TerminalRules.typedAfter(typed, action, target: target) }
        #expect(after("rm ", .type("-rf ~")) == "rm -rf ~")
        #expect(after("ls", .type(" -l\ncd x")) == "cd x")
        #expect(after("rm -rf ~/Doc", key("Tab")) == "rm -rf ~/Doc[tab]")
        #expect(after("ls", key("Left", times: 3)) == "ls[left ×3]")
        #expect(after("ls", key("ctrl+u")) == "ls[ctrl+u]", "the shell can bring it back with ctrl+y")
        #expect(after("", key("Up")) == "[up]")
        #expect(after("ls", key("Return")) == "" && after("ls", key("ctrl+j")) == "" && after("ls", key("ctrl+c")) == "")
        for pointer in [click(), click(.right), click(.middle), .drag(from: .zero, to: .zero, modifiers: []), .pressElement(1)] {
            #expect(after("ls", pointer) == "ls[clicked]")
        }
        #expect(after("ls ", click(), HandsTarget(role: "AXMenuItem", name: "Paste", app: "Terminal")) == "ls [clicked Paste]")
        #expect(after("ls", .move(to: .zero)) == "ls" && after("ls", .scroll(at: nil, direction: .up, amount: 1, modifiers: [])) == "ls")
        // What happens in other apps says nothing about the terminal's line.
        #expect(after("ls", .type("x\n"), HandsTarget(role: "AXTextArea", app: "Notes")) == "ls")
        #expect(after("ls", key("Return"), HandsTarget(role: "AXTextField", app: "Safari")) == "ls")
    }

    @Test func aLineThatPassedThroughAClickSaysSo() {
        #expect(question(RiskRules.check(key("Return"), target: terminal, typed: "rm -rf ~\t[clicked]"))
            == "Press Return in Terminal? I typed \"rm -rf ~\\t[clicked]\". A click can paste or change the line, so check it there.")
    }

    // MARK: - Pastes

    @Test func whatCountsAsAPaste() {
        #expect(TerminalRules.pastes(key("cmd+v"), target: terminal) == .clipboard)
        #expect(TerminalRules.pastes(key("ctrl+shift+V"), target: terminal) == .clipboard)
        #expect(TerminalRules.pastes(key("cmd+c"), target: terminal) == nil)
        #expect(TerminalRules.pastes(click(.middle), target: terminal) == .unknown)
        #expect(TerminalRules.pastes(.drag(from: .zero, to: .zero, modifiers: []), target: terminal) == .unknown)
        #expect(TerminalRules.pastes(click(), target: HandsTarget(role: "AXMenuItem", name: "Paste and Match Style", app: "Terminal")) == .clipboard)
        #expect(TerminalRules.pastes(.pressElement(1), target: HandsTarget(role: "AXButton", name: "Вставить", app: "Terminal")) == .clipboard)
        #expect(TerminalRules.pastes(click(), target: HandsTarget(role: "AXMenuItem", name: "Coller", app: "Terminal")) == .maybe)
        #expect(TerminalRules.pastes(click(), target: terminal) == nil)
        #expect(TerminalRules.pastes(key("cmd+v"), target: HandsTarget(role: "AXTextArea", app: "Notes")) == nil, "only terminals and editors")
    }

    @Test func aPasteAsksWhenItCouldRun() {
        #expect(TerminalRules.checkPaste(.clipboard, target: terminal, clip: "rm -rf ~\n") == .ask("Paste into Terminal? It can run right away: \"rm -rf ~\\n\"."))
        #expect(TerminalRules.checkPaste(.clipboard, target: terminal, clip: "rm -rf ~") == .allow, "one plain line is only typed")
        #expect(TerminalRules.checkPaste(.clipboard, target: terminal, clip: "a\tb") == .allow, "a tab is harmless")
        #expect(TerminalRules.checkPaste(.clipboard, target: terminal, clip: "ls\u{1B}[201~") != .allow, "an escape can end bracketed paste")
        #expect(TerminalRules.checkPaste(.clipboard, target: terminal, clip: "") == .ask("Paste into Terminal? I can't tell what that would paste."))
        #expect(TerminalRules.checkPaste(.unknown, target: terminal, clip: "") == .ask("Paste into Terminal? I can't tell what that would paste."))
        let item = HandsTarget(role: "AXMenuItem", name: "Coller", app: "Terminal")
        #expect(TerminalRules.checkPaste(.maybe, target: item, clip: "ls\nrm x") == .ask("Click “Coller” in Terminal? If that pastes, it can run right away: \"ls\\nrm x\"."))
        #expect(TerminalRules.checkPaste(.maybe, target: item, clip: "ls") == .allow && TerminalRules.checkPaste(.maybe, target: item, clip: "") == .allow)
    }

    // MARK: - What an Allow covers

    @Test func anAllowCoversOnlyWhatItNamed() {
        #expect(Cover.risks(in: "Delete").accepts("Delete the note?"))
        #expect(Cover.risks(in: "Delete and send").accepts("Send it and delete the draft?"))
        #expect(!Cover.risks(in: "Delete and send").accepts("Delete the draft?"), "every risky word must have been named")
        #expect(!Cover.risks(in: "Delete").accepts("Open this page?"))
        #expect(!Cover.risks(in: "Next").accepts("Delete the note?"), "a question with nothing risky in it is never covered")
        #expect(!Cover.risks(in: "Log in").accepts("Login now?"), "words compare as they are matched")
        // A yes in one language covers the button named in the other.
        #expect(Cover.risks(in: "Send").accepts("Отправить письмо Ане?") && Cover.risks(in: "Удалить").accepts("Delete the note?"))
        #expect(Cover.pattern(#"\b(quit|close)\b"#).accepts("Quit Safari now?") && !Cover.pattern(#"\b(quit|close)\b"#).accepts("Disclose it?"))
        guard case .ask(_, let cover?) = RiskRules.check(key("cmd+q"), target: nil) else { Issue.record("no cover"); return }
        #expect(cover.accepts("Close the app?") && cover.accepts("Закрыть приложение?") && !cover.accepts("Delete it?"))
        guard case .ask(_, let none) = RiskRules.check(key("Return"), target: terminal, typed: "ls") else { return }
        #expect(none == nil, "nothing covers a command")
    }

    @Test func aFailedCheckAlwaysMeansAsk() {
        #expect(QuickCheck.parse("```json\n{\"consequential\": true, \"question\": \"Send the message to Ana?\"}\n```") == QuickCheck.Answer(consequential: true, question: "Send the message to Ana?"))
        #expect(QuickCheck.parse("{\"consequential\":false,\"question\":\"\"}")?.consequential == false)
        for broken in ["", "yes", "{\"consequential\": \"true\"}", "{\"question\": \"Go?\"}", "{\"consequential\": tru", "[true]"] {
            #expect(QuickCheck.parse(broken) == nil, "\(broken)")
        }
        #expect(QuickCheck.parse("{\"consequential\": true, \"question\": \"\(String(repeating: "x", count: 900))\"}")?.question.count == 300)
    }
}
