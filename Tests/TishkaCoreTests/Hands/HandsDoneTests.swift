import Foundation
import Testing
@testable import TishkaCore

/// "Done", said in the same reply as the last action: no model has to look once more, where what he did shows by itself.
@MainActor @Suite struct HandsDoneTests {
    private let clock = LeapingClock()
    private let rig: Rig
    /// What the list says once something has come of it.
    private let after: [HandsElement] = fiveLinks.dropLast() + [button(5, "Item 5, open", role: "AXLink")]

    init() {
        rig = Rig(clock: clock)
        rig.show(fiveLinks)
    }

    private func looked(_ outcome: HandsOutcome) -> Bool { rig.llm.requests.count == 2 && outcome.notes.last == "I looked." }

    @Test func whatShowsEndsTheTaskWithoutAnotherRequest() async {
        rig.desktop.during = { [rig, after] _ in rig.show(after) }
        rig.llm.then(.calls(Tool.press(5), Tool.done("Opened Item 5.")))
        let outcome = await rig.engine.run(task: "look at item 5")
        #expect(outcome == HandsOutcome(state: .done, actions: ["Pressing “Item 5”"], notes: ["Opened Item 5."], app: "TextEdit"))
        #expect(rig.llm.requests.count == 1 && rig.last?.mood == .done && rig.last?.text == "Opened Item 5.")
        // Nothing of it was said before it was so.
        #expect(rig.statuses.last == "Opened Item 5." && rig.statuses.count { $0 == "Opened Item 5." } == 1)
    }

    /// It may take a moment, as a page does.
    @Test func whatShowsALittleLaterIsWaitedFor() async {
        rig.desktop.whileReading = { [rig, after, clock] in if clock.passed > 700 { rig.show(after) } }
        rig.llm.then(.calls(Tool.press(5), Tool.done("Opened Item 5.")))
        #expect(await rig.engine.run(task: "look at item 5").notes == ["Opened Item 5."] && rig.llm.requests.count == 1)
        #expect((700...1300).contains(clock.passed), "\(clock.passed)")
    }

    @Test func whatDoesNotShowIsLookedAtByTheModel() async {
        rig.llm.then(.calls(Tool.press(5), Tool.done("Opened Item 5.")), .says("I looked."))
        let outcome = await rig.engine.run(task: "look at item 5")
        #expect(looked(outcome) && outcome.notes == ["I looked."], "what was not so was said to nobody")
        #expect(rig.llm.images(2) == 1 && rig.llm.text(2).contains("1. done: not yet (the screen does not show what you did last"))
        #expect(!rig.statuses.contains("Opened Item 5.") && clock.passed < 2500, "\(clock.passed)")
    }

    /// What he did before the last thing may show, and the last not.
    @Test func itIsTheLastThingThatHasToShow() async {
        rig.desktop.during = { [rig, after] action in if action == .pressElement(5) { rig.show(after) } }
        rig.llm.then(.calls(Tool.press(5), Tool.press(2), Tool.done("Both are open.")), .says("I looked."))
        #expect(looked(await rig.engine.run(task: "look at both")) && rig.desktop.inputs == [.pressElement(5), .pressElement(2)])
    }

    /// And where the last one did nothing, he does not know what it looked like before.
    @Test func whatHasNothingToBeComparedWithIsLookedAt() async {
        rig.desktop.during = { [rig, after] _ in rig.show(after) }
        rig.llm.then(.calls(Tool.press(5), Tool.quit("Nope"), Tool.done("Opened Item 5.")), .says("I looked."))
        #expect(looked(await rig.engine.run(task: "look at item 5")) && rig.llm.text(2).contains("done: not yet"))
    }

    /// He may wait or look in between, and what cannot be told is looked at.
    @Test(arguments: [Tool.wait(0.5), Tool.screenshot, ("move", ["x": 5, "y": 5, "say": ""])] as [(String, JSONValue)]) func whatComesInBetweenHidesNothing(tool: String, arguments: JSONValue) async {
        rig.llm.then(.calls(Tool.press(5), (tool, arguments), Tool.done("Opened Item 5.")), .says("I looked."))
        #expect(looked(await rig.engine.run(task: "look at item 5")))
        rig.desktop.during = { [rig, after] _ in rig.show(after) }
        rig.llm.then(.calls(Tool.press(5), (tool, arguments), Tool.done("Opened Item 5.")))
        #expect(await rig.engine.run(task: "look at item 5").notes == ["Opened Item 5."] && rig.llm.requests.count == 3)
    }

    /// "Do you want to save the changes?" is another picture, and not the end of it.
    @Test func aQuestionThatHasComeUpIsNoEnd() async {
        rig.desktop.during = { [rig, after] _ in
            rig.show(after)
            rig.desktop.button = HandsTarget(role: "AXButton", name: "Save")
        }
        rig.llm.then(.calls(Tool.press(5), Tool.done("Closed it.")), .says("I looked."))
        #expect(looked(await rig.engine.run(task: "look at item 5")))
        // A form keeps its button while it is filled in.
        rig.show([field(1, "To", value: "")])
        rig.desktop.during = { [rig] _ in rig.show([field(1, "To", value: "Ana")]) }
        rig.llm.then(.calls(Tool.typeInto(1, "Ana"), Tool.done("It is for Ana now.")))
        #expect(await rig.engine.run(task: "write to Ana").notes == ["It is for Ana now."] && rig.llm.requests.count == 3)
    }

    /// It comes up a moment after the window has changed.
    @Test func aQuestionThatIsStillOnItsWayIsNoEndEither() async {
        let rig = Rig(clock: clock, pauses: HandsPauses())
        rig.show(fiveLinks)
        var pressed: Int?
        rig.desktop.during = { [rig, after, clock] _ in
            rig.show(after)
            pressed = clock.passed
        }
        rig.desktop.whileAsked = { [rig, clock] in if let pressed, clock.passed >= pressed + 200 { rig.desktop.button = HandsTarget(role: "AXButton", name: "Save") } }
        rig.llm.then(.calls(Tool.press(5), Tool.done("Closed it.")), .says("I looked."))
        #expect(await rig.engine.run(task: "look at item 5").notes.last == "I looked." && rig.llm.requests.count == 2)
    }

    @Test(arguments: [false, true]) func anAppHasQuitWhenItIsGone(asks: Bool) async {
        rig.desktop.running = [HandsApp(name: "TextEdit", bundleID: "com.apple.TextEdit", pid: 10), mail]
        rig.desktop.asksFirst = asks
        rig.answers = [true]
        rig.llm.then(.calls(Tool.quit("Mail"), Tool.done("Mail is closed.")), .says("I looked."))
        let outcome = await rig.engine.run(task: "quit Mail for me")
        #expect(rig.llm.requests.count == (asks ? 2 : 1) && outcome.notes.last == (asks ? "I looked." : "Mail is closed."))
    }

    /// It was thought out without what they have done, or said, since: while he pressed, while he waited for it to show, and
    /// while a question may still have come up.
    @Test(arguments: ["press", "wait", "question"], [false, true]) func theUserComesFirst(at moment: String, speaks: Bool) async {
        let user = { [rig] in if speaks { _ = rig.engine.hear("no, item 4") } else { rig.desktop.user.acts += 1 } }
        rig.desktop.during = { [rig, after] _ in
            rig.show(after)
            if moment == "press" { user() }
        }
        rig.desktop.whileReading = { [rig] in if moment == "wait", rig.desktop.compared.count == 2 { user() } }
        rig.desktop.whileAsked = { if moment == "question" { user() } }
        rig.llm.then(.calls(Tool.press(5), Tool.done("Opened Item 5.")), .says("I looked."))
        #expect(looked(await rig.engine.run(task: "look at item 5")) && !rig.statuses.contains("Opened Item 5."))
    }

    @Test func aStopWhileHeWaitsForItToShowIsAStop() async {
        rig.show([field(1, "To", value: "")])
        rig.desktop.during = { [rig] _ in rig.show([field(1, "To", value: "Ana")]) }
        rig.desktop.whileReading = { [rig] in if rig.desktop.compared.count == 2 { rig.engine.stop() } }
        rig.llm.then(.calls(Tool.typeInto(1, "Ana"), Tool.done("Wrote it.")))
        let outcome = await rig.engine.run(task: "write to Ana")
        #expect(outcome.halted && outcome.state == .stopped && !rig.statuses.contains("Wrote it."))
    }

    /// Busy with what it was told, an app answers nothing. That is no other picture.
    @Test func anAppThatDoesNotAnswerShowsNothing() async {
        rig.desktop.during = { [rig] _ in
            var none = HandsScreen()
            none.silent = true
            rig.desktop.lists["TextEdit"] = none
        }
        rig.llm.then(.calls(Tool.press(5), Tool.done("Exported it.")), .says("I looked."))
        #expect(looked(await rig.engine.run(task: "export it")))
    }

    /// What has changed while the user read his question, and what a row shows as soon as the pointer is over it.
    @Test(arguments: [false, true]) func whatCameBeforeThePressIsNotItsDoing(byHover: Bool) async {
        rig.show(byHover ? fiveLinks : fiveLinks.dropLast() + [button(5, "Send")])
        let more = { [rig] in rig.show(fiveLinks + [button(6, "New message", role: "AXStaticText")]) }
        rig.desktop.hit = { _ in HandsTarget(role: "AXLink", name: "Item 5", app: "TextEdit", appID: "com.apple.TextEdit") }
        rig.desktop.whileHovering = { if byHover { more() } }
        rig.onQuestion = { [rig] in
            rig.show(fiveLinks.dropLast() + [button(5, "Send"), button(6, "New message", role: "AXStaticText")])
            rig.engine.answer($0.id, approved: true)
        }
        rig.llm.then(.calls(byHover ? Tool.click(250, 25) : Tool.press(5), Tool.done("It is sent.")), .says("I looked."))
        #expect(looked(await rig.engine.run(task: "send it")) && rig.desktop.inputs.count == 1)
    }

    /// Nor what the press before it does a moment later.
    @Test func whatTheOneBeforeDoesLateIsNotTheLastOnesDoing() async {
        let rig = Rig(clock: clock, pauses: HandsPauses())
        rig.show(fiveLinks)
        var pressed: Int?
        rig.desktop.during = { [clock] in if $0 == .pressElement(5) { pressed = clock.passed } }
        rig.desktop.whileReading = { [rig, after, clock] in if let pressed, clock.passed >= pressed + 200 { rig.show(after) } }
        rig.llm.then(.calls(Tool.press(5), Tool.press(2), Tool.done("Both are open.")), .says("I looked."))
        #expect(await rig.engine.run(task: "look at both").notes.last == "I looked." && rig.llm.requests.count == 2)
    }

    /// "That name is taken": a Return in a text brings that up as well as one that is pressed.
    @Test(arguments: [false, true]) func whatAReturnBringsUpIsNoEnd(asKey: Bool) async {
        rig.show([field(1, "Name", value: "")])
        rig.desktop.during = { [rig] action in
            guard action.pressesReturn else { return rig.show([field(1, "Name", value: "Report")]) }
            rig.show([field(1, "Name", value: "Report"), button(2, "The name “Report” is already taken.", role: "AXStaticText"), button(3, "OK")])
            rig.desktop.button = HandsTarget(role: "AXButton", name: "OK")
        }
        let typed = asKey ? [Tool.typeInto(1, "Report"), Tool.key("return")] : [Tool.typeInto(1, "Report\n")]
        rig.llm.then(.reply(.calls(typed + [Tool.done("Renamed it.")])), .says("I looked."))
        #expect(looked(await rig.engine.run(task: "rename it")))
    }

    /// He has waited, or asked, or found nothing to quit: whatever the model takes for done, it has not seen.
    @Test(arguments: [Tool.wait(5), Tool.ask("Shall I open it?"), Tool.quit("VS Code")]) func whoHasDoneNothingIsNotDone(tool: String, arguments: JSONValue) async {
        rig.answers = [true]
        rig.llm.then(.calls((tool, arguments), Tool.done("It is done.")), .says("I looked."))
        #expect(looked(await rig.engine.run(task: "do it")) && rig.llm.text(2).contains("done: not yet"))
    }

    /// What an app opens elsewhere is its doing: a link brings the browser forward.
    @Test func aLinkMayLeadToAnotherApp() async {
        rig.desktop.whileReading = { [rig] in
            if rig.desktop.compared.count == 2 { rig.desktop.front = HandsApp(name: "Safari", bundleID: "com.apple.Safari", pid: 60) }
        }
        rig.llm.then(.calls(Tool.press(5), Tool.done("Opened it in Safari.")))
        #expect(await rig.engine.run(task: "look at item 5").notes == ["Opened it in Safari."] && rig.llm.requests.count == 1)
    }

    /// The model ends without a word. What he had been about to do is no result, and after a no nothing was done.
    @Test func withoutALastWordHeTellsWhatHeDid() async {
        rig.show(fiveLinks.dropLast() + [button(5, "Send")])
        rig.answers = [false, false]
        rig.llm.then(.calls(("press_element", ["element": 5, "say": "Sending it"])), .says(""))
        let none = await rig.engine.run(task: "send it")
        #expect(none.state == .stopped && none.notes == ["Sending it", "I didn't do anything on your Mac for that one."])
        rig.llm.then(.calls(Tool.press(1), Tool.press(5)), .says(""))
        #expect(await rig.engine.run(task: "send it").notes == ["What I did: Pressing “Item 1”."])
    }

    @Test func itEndsTheReplyAndFollowsNothingThatWentWrong() async {
        rig.llm.then(.calls(Tool.done("There is no such item."), Tool.press(5)))
        #expect(await rig.engine.run(task: "look at item 6").notes == ["There is no such item."] && rig.desktop.inputs.isEmpty)
        rig.desktop.refuse = { _ in "that element can't be pressed" }
        rig.llm.then(.calls(Tool.press(5), Tool.done("Opened Item 5.")), .says("I looked."))
        _ = await rig.engine.run(task: "look at item 5")
        #expect(rig.llm.requests.count == 3 && !rig.llm.text(3).contains("done: not yet"))
    }

    /// One can come to the front while he waits for something to show.
    @Test func aPasswordManagerIsNotRead() async {
        rig.desktop.whileReading = { [rig] in
            if rig.desktop.compared.count == 2 { rig.desktop.front = HandsApp(name: "1Password", bundleID: "com.1password.1password", pid: 77) }
        }
        rig.llm.then(.calls(Tool.press(5), Tool.done("Opened it.")), .says("I looked."))
        #expect(looked(await rig.engine.run(task: "look at item 5")), "nor does it show that anything was done")
        #expect(rig.desktop.compared == ["TextEdit", "TextEdit"], "that it is in front is seen without a look into it")
    }
}
