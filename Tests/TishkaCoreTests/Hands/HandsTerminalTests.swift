import Foundation
import Testing
@testable import TishkaCore

/// Terminals and code editors, where a line break runs whatever is on the line and a paste can carry one.
@MainActor @Suite struct HandsTerminalTests {
    let rig = Rig()

    /// A task whose model replies with these steps, one reply each, and then says it is done.
    @discardableResult private func task(_ steps: [(String, JSONValue)]...) async -> HandsOutcome {
        for calls in steps { rig.llm.then(.reply(.calls(calls))) }
        return await rig.engine.run(task: "do it")
    }

    private func history(_ step: Int) -> String { rig.llm.text(step) }

    // MARK: - A terminal line is shown before Return runs it

    @Test func returnInATerminalShowsTheWholeLineFirst() async {
        rig.show(fiveButtons)   // the task app is TextEdit: what has the keyboard decides
        rig.desktop.focus = terminal
        rig.answers = [false, true, true]
        await task([Tool.type("rm "), Tool.type("-rf ~"), Tool.key("Return")], [Tool.key("Return")], [Tool.key("KP_Enter")])
        #expect(rig.questions == ["Press Return in Terminal? I typed \"rm -rf ~\".",
                                  "Press Return in Terminal? I typed \"rm -rf ~\".",      // a no keeps the line
                                  "Press Return in Terminal? I can't tell what that would run."])   // an Allow ran it
        #expect(rig.desktop.inputs == [.type("rm "), .type("-rf ~"), .key(KeyCombo(key: "return"), repeats: 1), .key(KeyCombo(key: "kpenter"), repeats: 1)])
        #expect(rig.llm.quickChecks.isEmpty, "no model is asked about a terminal")
        // The line he keeps track of is for the question only.
        #expect(!rig.llm.requests.contains { "\($0)".contains("I typed") })
    }

    @Test func textWithALineBreakInATerminalAsksAboutWhatWouldRun() async {
        rig.show(fiveButtons)
        rig.desktop.focus = terminal
        rig.answers = [true, false]
        await task([Tool.type("rm -"), Tool.type("rf ~\necho"), Tool.key("ctrl+j")])
        #expect(rig.questions == ["Press Return in Terminal? I typed \"rm -rf ~\".", "Press ctrl+j in Terminal? I typed \"echo\"."])
    }

    @Test func controlCharactersNeverReachTheKeyboard() async {
        rig.show(fiveButtons)
        rig.desktop.focus = terminal
        await task([Tool.type("rm -rf ~\u{0F}\u{1B}")], [Tool.type("/a\r\nb")])
        // 0x0F runs the line in a shell: it is gone before the text is judged, so the first one needs no question.
        #expect(rig.desktop.inputs == [.type("rm -rf ~")])
        #expect(rig.questions == ["Press Return in Terminal? I typed \"rm -rf ~/a\"."])
    }

    @Test func aClickInATerminalIsWrittenIntoTheLine() async {
        rig.show(fiveButtons)
        rig.desktop.focus = terminal
        rig.desktop.hit = { _ in terminal }
        await task([Tool.type("rm -rf ~"), Tool.key("Tab"), Tool.click(5, 5), Tool.key("Return")])
        #expect(rig.questions == ["Press Return in Terminal? I typed \"rm -rf ~[tab][clicked]\". Keys and clicks can change the line, so check it there."])
    }

    @Test func linesAreKeptPerApp() async {
        rig.show(fiveButtons)
        let zed = HandsTarget(role: "AXTextArea", app: "Zed", appID: "dev.zed.Zed")
        rig.desktop.focus = terminal
        rig.llm.before { [rig] n in await MainActor.run { rig.desktop.focus = n == 2 ? zed : terminal } }
        await task([Tool.type("ls")], [Tool.type("x"), Tool.key("ctrl+c")], [Tool.key("Return")])
        #expect(rig.questions == ["Press Return in Terminal? I typed \"ls\"."])
    }

    @Test func aLineOutlivesTheTaskThatTypedIt() async {
        rig.show(fiveButtons)
        rig.desktop.focus = terminal
        await task([Tool.type("rm -rf ~")])
        await task([Tool.key("Return")])
        #expect(await rig.tell("press return") == "OK, I left it.")
        #expect(rig.questions == Array(repeating: "Press Return in Terminal? I typed \"rm -rf ~\".", count: 2))
        #expect(!rig.llm.requests.contains { $0.messages.contains { "\($0)".contains("I typed") } })
    }

    @Test func textTypedIntoAListedTerminalFieldCounts() async {
        rig.desktop.front = HandsApp(name: "iTerm2", bundleID: "com.googlecode.iterm2", pid: 8)
        rig.show([HandsElement(id: 1, role: "AXTextArea", name: "shell", frame: CGRect(x: 0, y: 0, width: 400, height: 300))] + fiveButtons.dropFirst(), app: "iTerm2")
        await task([Tool.typeInto(1, "ls")], [Tool.key("Return")])
        #expect(rig.questions == ["Press Return in iTerm2? I typed \"ls\"."])
    }

    // MARK: - A paste that could run something asks first

    @Test func aPasteIntoATerminalIsJudgedByTheClipboard() async {
        rig.show(fiveButtons)
        rig.desktop.focus = terminal
        rig.desktop.clip = HandsClipboard(text: "rm -rf ~\n", change: 1)
        await task([Tool.key("cmd+v")])
        #expect(rig.questions == ["Paste into Terminal? It can run right away: \"rm -rf ~\\n\"."])
        #expect(rig.desktop.inputs.isEmpty)
        #expect(!rig.llm.requests.contains { "\($0)".contains("rm -rf") }, "what is on the clipboard goes into no request")
    }

    @Test func onePlainLineIsOnlyTypedAndCountsForTheNextReturn() async {
        rig.show(fiveButtons)
        rig.desktop.focus = terminal
        rig.desktop.clip = HandsClipboard(text: "-rf ~", change: 1)
        await task([Tool.type("rm "), Tool.key("cmd+v"), Tool.key("Return")])
        #expect(rig.questions == ["Press Return in Terminal? I typed \"rm -rf ~\"."])
    }

    @Test func anEmptyClipboardAMiddleClickAndADropAllAsk() async {
        rig.show(fiveButtons)
        rig.desktop.focus = terminal
        rig.desktop.hit = { _ in HandsTarget(role: "AXButton", name: "Delete", app: "Terminal", appID: "com.apple.Terminal") }
        await task([Tool.key("ctrl+shift+v")], [Tool.click(5, 5, button: "middle")], [Tool.drag(1, 1, 5, 5)])
        #expect(rig.questions == ["Paste into Terminal? I can't tell what that would paste.",
                                  "Click “Delete”? Paste into Terminal? I can't tell what that would paste.",
                                  "Drag onto “Delete”? Paste into Terminal? I can't tell what that would paste."])
        #expect(rig.desktop.inputs.isEmpty)
    }

    @Test func aMenuItemThatMayPasteAsksOnlyWhenItCouldRun() async {
        rig.show(fiveButtons)
        rig.desktop.hit = { _ in HandsTarget(role: "AXMenuItem", name: "Coller", app: "Terminal", appID: "com.apple.Terminal") }
        rig.desktop.clip = HandsClipboard(text: "ls", change: 1)
        rig.llm.before { [rig] n in await MainActor.run { if n == 2 { rig.desktop.clip = HandsClipboard(text: "ls\nrm x", change: 2) } } }
        await task([Tool.click(5, 5)], [Tool.click(5, 5)])
        #expect(rig.questions == ["Click “Coller” in Terminal? If that pastes, it can run right away: \"ls\\nrm x\"."])
        #expect(rig.desktop.inputs.count == 1)
    }

    @Test func aClipboardThatChangesDuringTheQuestionStopsThePaste() async {
        rig.show(fiveButtons)
        rig.desktop.focus = terminal
        rig.desktop.clip = HandsClipboard(text: "echo hi\n", change: 1)
        rig.onQuestion = { [rig] confirm in
            rig.desktop.clip = HandsClipboard(text: "rm -rf ~\n", change: 2)
            rig.engine.answer(confirm.id, approved: true)
        }
        await task([Tool.key("cmd+v")])
        #expect(rig.desktop.inputs.isEmpty)
        #expect(history(2).contains("failed (the screen changed meanwhile; look again first)"))
    }

    @Test func aPasteElsewhereRunsNothingAndIsShownToNobody() async {
        rig.show(fiveButtons)
        rig.desktop.focus = HandsTarget(role: "AXTextArea", app: "Notes", appID: "com.apple.Notes")
        rig.desktop.clip = HandsClipboard(text: "swordfish\ntwo", change: 1)
        await task([Tool.key("cmd+v")])
        #expect(rig.questions.isEmpty && rig.desktop.inputs.count == 1)
        #expect(!(rig.llm.requests + rig.llm.quickChecks).contains { "\($0)".contains("swordfish") })
    }
}
