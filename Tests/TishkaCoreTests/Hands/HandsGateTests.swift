import Foundation
import Testing
@testable import TishkaCore

/// The promises the user relies on, each held to by a task that tries to break it.
@MainActor @Suite struct HandsGateTests {
    let rig = Rig()

    /// A task whose model replies with these steps, one reply each, and then says it is done.
    @discardableResult private func task(_ steps: [(String, JSONValue)]...) async -> HandsOutcome {
        for calls in steps { rig.llm.then(.reply(.calls(calls))) }
        return await rig.engine.run(task: "do it")
    }

    private func history(_ step: Int) -> String { rig.llm.text(step) }

    // MARK: - Nothing consequential without a question

    @Test func aRiskyButtonAsksAndANoMeansNo() async {
        rig.show([button(1, "Send")] + fiveButtons.dropFirst())
        await task([Tool.press(1), Tool.press(2)], [Tool.press(1)])
        #expect(rig.questions == ["Click “Send”?", "Click “Send”?"], "every try asks again")
        #expect(rig.desktop.inputs.isEmpty, "nothing is pressed after a no, not even what came after it")
        #expect(history(2).contains("1. press_element {\"element\":1}: failed (the user said no; do not try it another way)"))
        #expect(rig.statuses.contains("OK, not doing that"))
        // The question is a card with a deadline; the status that follows is what closes it.
        let asked = rig.events.firstIndex { $0.confirm != nil }!
        #expect(rig.events[asked].mood == .needsYou && rig.events[asked + 1].mood == .working)
    }

    @Test func anAllowedQuestionLetsItThroughOnce() async {
        rig.show([button(1, "Send")] + fiveButtons.dropFirst())
        rig.answers = [true]
        await task([Tool.press(1)])
        #expect(rig.desktop.inputs == [.press(element: 1)])
        #expect(rig.statuses.contains("Thanks, going ahead"))
    }

    @Test func aClickIsJudgedByWhatIsUnderIt() async {
        rig.show(fiveButtons)
        rig.desktop.hit = { $0 == CGPoint(x: 200, y: 100) ? HandsTarget(role: "AXButton", name: "Place order", app: "Safari") : HandsTarget(role: "AXButton", name: "Sender details") }
        rig.answers = [true]
        let outcome = await task([Tool.click(100, 50, count: 2, modifiers: "shift"), Tool.click(1, 1)])
        // Model pixels become screen points (2 pt per px here), for the hit test and for the click alike.
        #expect(rig.desktop.inspected == [CGPoint(x: 200, y: 100), CGPoint(x: 200, y: 100), CGPoint(x: 2, y: 2)])
        #expect(rig.questions == ["Click “Place order”?"], "whole words only: “Sender details” is not “send”")
        #expect(rig.desktop.inputs == [.click(at: CGPoint(x: 200, y: 100), button: .left, count: 2, modifiers: .shift),
                                       .click(at: CGPoint(x: 2, y: 2), button: .left, count: 1, modifiers: [])])
        #expect(outcome.actions == ["Clicking “Place order”", "Clicking “Sender details”"], "a click on a titled control is recorded with its title")
    }

    @Test func aDragIsJudgedByWhereItLetsGo() async {
        rig.show(fiveButtons)
        rig.desktop.hit = { _ in HandsTarget(role: "AXButton", name: "Trash") }
        await task([Tool.drag(0, 10, 20, 30)])
        #expect(rig.desktop.inspected.first == CGPoint(x: 40, y: 60))
        #expect(rig.questions == ["Click “Trash”?"] && rig.desktop.inputs.isEmpty)
    }

    @Test func theModelsQuitAsksButItsOwnQuestionCanCoverIt() async {
        rig.show(fiveButtons)
        rig.desktop.running = [rig.desktop.front!, HandsApp(name: "Google Chrome", bundleID: "com.google.Chrome", pid: 3)]
        rig.answers = [false, true]
        await task([Tool.quit("chrome")], [Tool.ask("Quit Chrome now?"), Tool.quit("chrome")], [Tool.quit("chrome")])
        #expect(rig.questions == ["Quit Google Chrome?", "Quit Chrome now?"], "asked under the app's real name; an app that is not open asks nothing")
        #expect(rig.desktop.quitted == ["Google Chrome"], "found by the name people say")
        #expect(history(4).contains("2. quit Google Chrome") && history(4).contains("3. chrome isn't open"))
    }

    @Test func aDangerKeyAsksHoweverItIsSpelled() async {
        rig.show(fiveButtons)
        rig.answers = [false, false]
        await task([Tool.key("super+BackSpace")], [Tool.key("cmd+shift+Q")])
        #expect(rig.questions == ["Press super+BackSpace? It moves it to the Trash.", "Press cmd+shift+Q? It logs you out."])
        #expect(rig.desktop.inputs.isEmpty)
    }

    // MARK: - Text never goes into a password or code field

    @Test func typingIntoAPasswordFieldIsRefused() async {
        rig.show([HandsElement(id: 1, role: "AXTextField", subrole: "AXSecureTextField", name: "Secret", frame: CGRect(x: 0, y: 0, width: 50, height: 20)),
                  HandsElement(id: 2, role: "AXTextField", name: "Verification code", frame: CGRect(x: 0, y: 30, width: 50, height: 20))] + fiveButtons.dropFirst(2))
        rig.desktop.focus = HandsTarget(role: "AXTextField", subrole: "AXSecureTextField")
        await task([Tool.typeInto(1, "hunter2")], [Tool.typeInto(2, "123456")], [Tool.type("hunter2")], [Tool.key("h")])
        #expect(rig.desktop.inputs.isEmpty, "no focus, no key, no character")
        #expect(rig.questions.isEmpty, "there is nothing to allow: it is never done")
        #expect(rig.statuses.filter { $0 == "That looks like a password or code field, so you need to type that yourself." }.count == 4)
        #expect(history(2).contains("failed (That looks like a password or code field, so you need to type that yourself.)"))
    }

    // MARK: - An Allow covers the named next action, and nothing else

    @Test func theModelsOwnQuestionCoversTheVeryNextActionOnly() async {
        rig.show([button(1, "Delete")] + fiveButtons.dropFirst())
        rig.answers = [true, false]
        await task([Tool.ask("Delete the note?"), Tool.press(1), Tool.press(1)])
        #expect(rig.questions == ["Delete the note?", "Click “Delete”?"], "the second press has to ask for itself")
        #expect(rig.desktop.inputs == [.press(element: 1)])
        #expect(history(2).contains("1. asked \"Delete the note?\": the user allowed it\n1. pressed #1\n"))
    }

    @Test(arguments: ["Open this page?", "Send it?", "Is this fine?"])
    func anAllowForSomethingElseCoversNothing(question: String) async {
        rig.show([button(1, "Delete")] + fiveButtons.dropFirst())
        rig.answers = [true, false]
        await task([Tool.ask(question), Tool.press(1)])
        #expect(rig.questions == [question, "Click “Delete”?"])
        #expect(rig.desktop.inputs.isEmpty)
    }

    @Test func anAllowIsSpentByWhateverComesNext() async {
        // Harmless, unknown, refused, or asked about and declined: each uses up the Allow.
        let between: [[(String, JSONValue)]] = [
            [Tool.screenshot], [("make_coffee", ["say": ""])], [Tool.typeInto(2, "x")], [Tool.press(3)],
        ]
        for spent in between {
            let rig = Rig()
            rig.show([button(1, "Delete"), HandsElement(id: 2, role: "AXTextField", name: "Password", frame: CGRect(x: 0, y: 0, width: 40, height: 20)),
                      button(3, "Other", window: 1), button(4, "A"), button(5, "B")],
                     windows: [HandsWindow(app: "TextEdit", title: "Note", front: true), HandsWindow(app: "TextEdit", title: "Old", front: false)])
            rig.answers = [true, false, false]
            rig.llm.then(.reply(.calls([Tool.ask("Delete the note?")] + spent)), .reply(.calls([Tool.press(1)])))
            _ = await rig.engine.run(task: "do it")
            #expect(rig.questions.last == "Click “Delete”?", "after \(spent[0].0)")
            #expect(!rig.desktop.inputs.contains(.press(element: 1)))
        }
    }

    @Test func aNoToTheModelsOwnQuestionEndsTheStep() async {
        rig.show(fiveButtons)
        rig.desktop.hit = { _ in nil }   // an unnamed button clicked by pixel: no rule would stop it
        rig.answers = [false]
        await task([Tool.ask("Send the report?"), Tool.click(10, 10), Tool.type("sent")])
        #expect(rig.desktop.inputs.isEmpty)
        #expect(history(2).contains("1. asked \"Send the report?\": the user said no, do not do it"))
        #expect(rig.statuses.contains("OK, not doing that"))
    }

    @Test func anAllowNeverCoversACommandAFileOrAPaste() async {
        rig.show(fiveButtons)
        rig.desktop.focus = terminal
        rig.desktop.clip = HandsClipboard(text: "", change: 1)
        rig.answers = [true, false, true, false, true, false]
        await task([Tool.ask("Delete the folder?"), Tool.type("rm -rf ~/x\n")],
                   [Tool.ask("Install it?"), Tool.open("/nowhere/x.pkg")],
                   [Tool.ask("Paste and delete it?"), Tool.key("cmd+v")])
        #expect(rig.questions == ["Delete the folder?", "Press Return in Terminal? I typed \"rm -rf ~/x\".",
                                  "Install it?", "Open /nowhere/x.pkg? It can run or install something.",
                                  "Paste and delete it?", "Paste into Terminal? I can't tell what that would paste."])
        #expect(rig.desktop.inputs.isEmpty && rig.desktop.opened.isEmpty)
    }

    // MARK: - A window behind the front one

    @Test func actingOnAWindowBehindAlwaysAsksAndNamesIt() async {
        rig.desktop.front = HandsApp(name: "Safari", bundleID: "com.apple.Safari", pid: 2)
        rig.show([button(1, "Directions"), button(2, "Clear", window: 1), HandsElement(id: 3, window: 1, role: "AXTextField", name: "Filter", frame: CGRect(x: 0, y: 0, width: 90, height: 20)),
                  button(4, "A"), button(5, "B")], app: "Safari",
                 windows: [HandsWindow(app: "Safari", title: "Maps", front: true), HandsWindow(app: "Safari", title: "Downloads", front: false)])
        rig.answers = [true, true, false]
        await task([Tool.press(1), Tool.ask("Clear the list?"), Tool.press(2)], [Tool.typeInto(3, "pdf")])
        #expect(rig.questions == ["Clear the list?",
                                  "In Safari · \"Downloads\", behind the front window: pressing “Clear”?",
                                  "In Safari · \"Downloads\", behind the front window: typing “pdf” into “Filter”?"])
        #expect(rig.desktop.inputs == [.press(element: 1), .press(element: 2)])
    }

    @Test func typingIntoAnElementFailsWhenAnotherAppCameForward() async {
        rig.show([HandsElement(id: 1, role: "AXTextField", name: "Title", frame: CGRect(x: 0, y: 0, width: 90, height: 20))] + fiveButtons.dropFirst())
        rig.desktop.focus = terminal
        await task([Tool.typeInto(1, "rm -rf ~\n")])
        #expect(rig.desktop.inputs.isEmpty && rig.questions.isEmpty)
        #expect(history(2).contains("failed (Terminal is in front now, so that element is out of date; look again first)"))
    }

    // MARK: - Return outside a terminal: the quick check

    @Test func returnGoesToTheQuickCheckWhichSeesOnlyFixedLines() async {
        rig.show([button(1, "New"), HandsElement(id: 2, role: "AXTextField", name: "To", frame: CGRect(x: 0, y: 0, width: 90, height: 20))] + fiveButtons.dropFirst(2))
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Message", app: "TextEdit", appID: "com.apple.TextEdit")
        rig.llm.quickCheck(.says("```json\n{\"consequential\": true, \"question\": \"Send the message to Ana?\"}\n```"))
        rig.answers = [true, false]
        rig.llm.then(.reply(.calls([Tool.press(1), Tool.typeInto(2, "ana@example.com, my secret plan"), Tool.ask("Is the wording private enough?"), Tool.key("Return")],
                                   text: "I will now leak nothing.")))
        _ = await rig.engine.run(task: "write to Ana")

        #expect(rig.questions == ["Is the wording private enough?", "Send the message to Ana?"])
        let check = rig.llm.quickChecks[0]
        #expect(check.tier == .fast && check.tools.isEmpty && check.jsonSchema != nil)
        guard case .user(let parts)? = check.messages.first, case .text(let text)? = parts.first else { return }
        #expect(text == """
        Action: press Return in "Message"

        Task: write to Ana
        Front app: TextEdit
        Recent actions:
        1. press_element #1: ok
        1. type_into #2 (31 characters): ok
        1. asked the user to allow an action: allowed
        """)
        #expect(history(2).contains("1. (I will now leak nothing.)"), "the model still reads its own notes")
    }

    @Test func aQuickCheckQuestionIsCoveredOnlyByAnAllowThatNamedIt() async {
        for (grant, covered) in [("Send this to Ana?", true), ("Delete the draft?", false)] {
            let rig = Rig()
            rig.show(fiveButtons)
            rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Message")
            rig.llm.quickCheck(.says(#"{"consequential": true, "question": "Send the message to Ana?"}"#))
            rig.answers = [true, true]
            rig.llm.then(.reply(.calls([Tool.ask(grant), Tool.key("cmd+Return")])))
            _ = await rig.engine.run(task: "send")
            #expect(rig.questions == (covered ? [grant] : [grant, "Send the message to Ana?"]))
        }
    }

    @Test func aQuickCheckThatFailsAsksAndIsNeverCovered() async {
        for broken in [HandsScriptedLLM.Step.fail(LLMError(kind: .unreachable, provider: .claude, message: "offline")), .says("Sure, go ahead!"),
                       .says(#"{"consequential": "maybe"}"#), .reply(LLMReply(turn: LLMAssistantTurn(text: #"{"consequential": false, "question": ""}"#), stop: .maxTokens))] {
            let rig = Rig()
            rig.show(fiveButtons)
            rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Send message")
            rig.llm.quickCheck(broken)
            rig.answers = [true, false]
            rig.llm.then(.reply(.calls([Tool.ask("Send the message?"), Tool.key("Return")])))
            _ = await rig.engine.run(task: "send")
            #expect(rig.questions == ["Send the message?", "Press Return in “Send message”?"])
            #expect(rig.desktop.inputs.isEmpty)
        }
    }

    @Test func searchingAndTextWithoutLineBreaksNeedNoCheck() async {
        rig.show(fiveButtons)
        rig.desktop.focus = HandsTarget(role: "AXTextField", subrole: "AXSearchField", name: "Search")
        await task([Tool.type("weather"), Tool.key("Return"), Tool.key("shift+Return"), Tool.key("cmd+t")])
        #expect(rig.llm.quickChecks.isEmpty && rig.questions.isEmpty && rig.desktop.inputs.count == 4)
    }

    @Test func aLineBreakInTypedTextGoesToTheQuickCheckToo() async {
        rig.show(fiveButtons)
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Message")
        rig.llm.quickCheck(.says(#"{"consequential": false, "question": ""}"#))
        await task([Tool.type("hello\n")])
        #expect(rig.llm.quickChecks.count == 1 && rig.questions.isEmpty)
        #expect(rig.desktop.inputs == [.type("hello\n")], "not consequential: it goes ahead")
    }

    // MARK: - What was judged is what is there

    @Test func aScreenThatChangedDuringTheQuestionIsLookedAtAgain() async {
        rig.show(fiveButtons)
        var name = "Send"
        rig.desktop.hit = { _ in HandsTarget(role: "AXButton", name: name) }
        rig.onQuestion = { [rig] confirm in
            name = "Delete account"
            rig.engine.answer(confirm: confirm.id, approved: true)
        }
        await task([Tool.click(5, 5)])
        #expect(rig.questions == ["Click “Send”?"] && rig.desktop.inputs.isEmpty)
        #expect(history(2).contains("failed (the screen changed while the user was deciding; look again)"))
    }

    // MARK: - Nothing the model returns is trusted

    @Test func whatTheModelReturnsIsValidatedBeforeAnythingRuns() async {
        rig.show(fiveButtons)
        await task([("rm_rf", ["path": "/"]), Tool.type("never")],
                   [Tool.click(5000, 20)],
                   [Tool.click(-1, 20)],
                   [Tool.type(String(repeating: "a", count: 4001))],
                   [("click", ["x": "ten", "y": 20, "button": "left", "count": 1, "modifiers": "", "say": ""])],
                   [("click", ["x": 10, "button": "left", "count": 1, "modifiers": "", "say": ""])],
                   [("click", ["x": 10, "y": 20, "button": "fist", "count": 1, "modifiers": "", "say": ""])],
                   [Tool.press(0)], [Tool.press(6)],
                   [Tool.key("hyper+q")], [Tool.key("cmd")],
                   [("type", "not an object")])
        #expect(rig.desktop.inputs.isEmpty && rig.desktop.opened.isEmpty)
        #expect(history(2).contains("1. an unknown tool {\"path\":\"/\"}: failed (I don't know how to rm_rf.)"))
        #expect(history(3).contains("failed (5000,20 is off the screen, which is 1024x576 pixels)"))
        #expect(history(5).contains("failed (text is too long (4001 characters; at most 4000 per action))"))
        #expect(history(6).contains("failed (x must be a number)"))
        #expect(history(7).contains("failed (y is missing)"))
        #expect(history(8).contains("failed (button must be one of: left, right, middle)"))
        #expect(history(9).contains("failed (no element #0 on screen now)"))
        #expect(history(11).contains("failed (unknown key hyper)"))
        #expect(history(12).contains("failed (no key in cmd)"))
        #expect(history(13).contains("failed (the arguments must be a JSON object)"))
    }

    @Test func numbersAreBroughtIntoRange() async {
        rig.show(fiveButtons)
        rig.llm.then(.calls(Tool.key("Down", times: 5000), Tool.key("Up", times: -3),
                            ("scroll", ["x": 5, "y": 5, "direction": "UP", "amount": 900, "modifiers": "alt", "say": ""]),
                            Tool.click(5, 5, count: 9), ("hold_key", ["keys": "space", "seconds": 9000, "say": ""]),
                            ("wait", ["seconds": 120, "say": ""])))
        async let running = rig.engine.run(task: "numbers")
        await rig.eventually("waiting, half a minute at most") { rig.clock.waits.contains(30) }
        #expect(rig.desktop.inputs == [.key(KeyCombo(key: "down"), repeats: 100), .key(KeyCombo(key: "up"), repeats: 1),
                                       .scroll(at: CGPoint(x: 10, y: 10), direction: .up, amount: 50, modifiers: .option),
                                       .click(at: CGPoint(x: 10, y: 10), button: .left, count: 3, modifiers: []),
                                       .hold(KeyCombo(key: "space"), seconds: 300)])
        rig.engine.stop()
        _ = await running
    }

    @Test func aFailedActionSkipsTheRestOfItsStepButNotTheTask() async {
        rig.show(fiveButtons)
        rig.desktop.refuse = { $0 == .press(element: 2) ? "that element can't be pressed" : nil }
        let outcome = await task([Tool.press(1), Tool.press(2), Tool.press(3)], [Tool.press(4)])
        #expect(rig.desktop.inputs == [.press(element: 1), .press(element: 4)])
        #expect(history(2).contains("1. pressed #1\n1. press_element {\"element\":2}: failed (that element can't be pressed)\n\n"))
        #expect(rig.llm.images(2) == 1, "after a failure the next step gets a screenshot")
        #expect(outcome.state == .done && outcome.actions == ["Pressing “Item 1”", "Pressing “Item 4”"], "only what really happened is on the record")
    }
}
