import Foundation
import Testing
@testable import TishkaCore

/// The user's own hands come first.
@MainActor @Suite(.timeLimit(.minutes(5))) struct HandsYieldTests {
    private let rig = Rig()
    private let ask = "You are in Mail now. Go back to TextEdit and carry on?"

    init() { rig.show(fiveLinks) }

    private var doing: String? { rig.works.last??.doing }

    @Test func heKeepsStillWhileTheUsersHandIsOnTheMouse() async {
        rig.llm.before { [rig] _ in await MainActor.run { rig.desktop.user.last = rig.clock.now } }
        rig.llm.then(.calls(Tool.press(1)))
        async let running = rig.engine.run(task: "do it")
        await rig.eventually("keeping still") { rig.clock.waits.contains(1) }
        #expect(rig.desktop.inputs.isEmpty && doing == "Waiting for you to finish")

        rig.clock.advance(by: 0.5)
        rig.desktop.user.last = rig.clock.now   // it moves again
        rig.clock.advance(by: 0.5)
        await rig.eventually("still at it") { rig.clock.waits.contains(0.5) }
        #expect(rig.desktop.inputs.isEmpty)

        rig.clock.advance(by: 0.5)
        #expect(await running.state == .done)
        #expect(rig.desktop.inputs == [.pressElement(1)], "a pointer that only moved has changed nothing on the screen")
        #expect(rig.works.contains { $0?.doing == "Pressing “Item 1”" } && rig.llm.requests.count == 2)
    }

    @Test func noKeyIsPressedWhileTheUserWritesToHim() async {
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Body", value: "")
        rig.desktop.user.writing = true
        rig.llm.then(.calls(Tool.type("hello")))
        async let running = rig.engine.run(task: "do it")
        for _ in 1...3 {
            await rig.eventually("waiting") { rig.clock.waits.contains(1) }
            #expect(rig.desktop.freed == 0 && rig.desktop.inputs.isEmpty, "to press one he would take the keyboard from them")
            rig.clock.advance(by: 1)
        }
        await rig.eventually("waiting") { rig.clock.waits.contains(1) }
        rig.desktop.user.writing = false
        rig.clock.advance(by: 1)
        _ = await running
        #expect(rig.desktop.inputs == [.type("hello")])
    }

    @Test func onceTheUserHasClickedOrTypedHeLooksAgain() async {
        rig.llm.before { [rig] n in await MainActor.run { if n == 1 { rig.desktop.user.acts += 1 } } }
        rig.llm.then(.calls(Tool.press(1)), .calls(Tool.press(2)))
        _ = await rig.engine.run(task: "do it")
        #expect(rig.desktop.inputs == [.pressElement(2)])
        #expect(rig.llm.text(2).contains("1. the user clicked or typed, so nothing more of your reply ran: look again first\n") && rig.llm.images(2) == 1)
    }

    /// They read the letter through before they let it go, and scroll for that.
    @Test func aYesHoldsForWhatItWasAskedAboutWhateverTheUserDidFirst() async {
        rig.show([button(1, "Send")] + fiveLinks.dropFirst())
        rig.onQuestion = { [rig] in
            rig.desktop.user.acts += 1
            rig.engine.answer($0.id, approved: true)
        }
        rig.llm.then(.calls(Tool.press(1), Tool.press(2)))
        _ = await rig.engine.run(task: "do it")
        #expect(rig.desktop.inputs == [.pressElement(1)], "the rest was thought out for the screen as it was before")
        #expect(rig.llm.text(2).contains("the user clicked or typed, so nothing more of your reply ran"))
    }

    /// ⌘↩ is two presses there, or one: whether the app in front hears of the ↩ too is up to the system.
    @Test(arguments: [1, 2]) func aYesByKeysIsNothingElse(_ presses: Int) async {
        rig.show([button(1, "Send")] + fiveLinks.dropFirst())
        rig.onQuestion = { [rig] in
            rig.desktop.user.acts += presses
            rig.desktop.user.signs += presses
            rig.engine.answer($0.id, approved: true)
        }
        rig.llm.then(.calls(Tool.press(1), Tool.press(2)))
        _ = await rig.engine.run(task: "do it")
        #expect(rig.desktop.inputs == [.pressElement(1), .pressElement(2)], "one reply, carried out to its end")
    }

    /// A menu they have opened is theirs until it closes: a click of his would close it, and a key would go into it.
    @Test func aMenuTheUserHasOpenedIsLeftToThem() async {
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Body", value: "")
        rig.llm.before { [rig] n in
            await MainActor.run {
                guard n == 1 else { return }
                (rig.desktop.user.last, rig.desktop.user.clicks, rig.desktop.user.acts) = (rig.clock.now, 1, 1)
                rig.desktop.menu = HandsTarget(role: "AXMenuItem", app: "TextEdit", element: 7)
            }
        }
        rig.llm.then(.calls(Tool.type("one")), .calls(Tool.type("two")))
        async let running = rig.engine.run(task: "do it")
        await rig.eventually("keeping still") { rig.clock.waits.contains(HandsLimits.userPause) }
        rig.clock.advance(by: HandsLimits.userPause)
        for _ in 1...3 {
            await rig.eventually("it is still open") { rig.clock.waits.contains(HandsLimits.frontPoll) }
            #expect(rig.llm.requests.count == 1 && doing == "Waiting for you to finish")
            rig.clock.advance(by: HandsLimits.frontPoll)
        }
        await rig.eventually("it is still open") { rig.clock.waits.contains(HandsLimits.frontPoll) }
        rig.desktop.menu = nil
        rig.clock.advance(by: HandsLimits.frontPoll)
        #expect(await running.state == .done)
        #expect(rig.desktop.inputs == [.type("two")] && rig.questions.isEmpty)
    }

    /// The one he has opened himself is his to choose in, whatever they clicked before. So is one that may be no menu at all:
    /// something else that floats as high may stay there for ever.
    @Test func onlyTheirMenuIsWaitedFor() async {
        rig.desktop.during = { [rig] in if $0 == .pressElement(1) { rig.desktop.menu = HandsTarget(role: "AXMenuItem", app: "TextEdit", element: 7) } }
        rig.llm.before { [rig] n in
            await MainActor.run {
                if n == 1 || n == 4 { rig.desktop.user.clicks += 1; rig.desktop.user.acts += 1 }
                if n == 4 { rig.desktop.menu?.element = nil }
            }
        }
        rig.llm.then(.calls(Tool.press(2)), .calls(Tool.press(1)), .calls(Tool.key("Down")), .calls(Tool.key("Up")), .calls(Tool.key("Escape")))
        #expect(await rig.engine.run(task: "do it").state == .done)
        #expect(rig.desktop.inputs.count == 3 && rig.questions.isEmpty)
    }

    // MARK: - The user in another app

    @Test func heAsksBeforeHeTakesTheUserBack() async {
        rig.llm.before { [rig] n in await MainActor.run { if n < 3 { rig.desktop.front = mail } } }
        rig.answers = [true, true]
        rig.llm.then(.calls(Tool.press(1)), .calls(Tool.press(2)), .calls(Tool.press(3)))
        #expect(await rig.engine.run(task: "do it").state == .done)
        #expect(rig.questions == [ask, ask], "a yes is for once")
        #expect(rig.desktop.inputs == [.pressElement(3)] && !rig.desktop.reads.contains("Mail"))
    }

    @Test func whoComesBackByThemselvesNeedNotAnswer() async throws {
        let textEdit = rig.desktop.front
        rig.onQuestion = { _ in }
        rig.llm.before { [rig] n in await MainActor.run { if n == 1 { rig.desktop.front = mail } } }
        rig.llm.then(.calls(Tool.press(1)), .calls(Tool.press(2)))
        async let running = rig.engine.run(task: "do it")
        await rig.eventually("asking") { rig.questions == [ask] && rig.clock.waits.contains(0.5) }
        rig.clock.advance(by: 0.5)
        await rig.eventually("still elsewhere") { rig.clock.waits.contains(0.5) }
        #expect(rig.desktop.front == mail && rig.llm.requests.count == 1)
        rig.desktop.front = textEdit
        rig.clock.advance(by: 0.5)
        #expect(await running.state == .done)
        #expect(rig.desktop.inputs == [.pressElement(2)] && rig.clock.waits.isEmpty, "nothing of the question is left")
    }

    /// Typed instead of an answer: he goes on from where they are. With a no they are for the chat: he does not carry on.
    @Test(arguments: [false, true]) func wordsInsteadOfAnAnswer(no: Bool) async {
        rig.show([button(1, "Reply")], app: "Mail")
        rig.llm.before { [rig] n in await MainActor.run { if n == 1 { rig.desktop.front = mail } } }
        rig.onQuestion = { [rig] in
            if no { rig.engine.answer($0.id, approved: false) }
            #expect(rig.engine.hear("do it here instead"))
        }
        rig.llm.then(.calls(Tool.press(1)), .says("Here it is."))
        let outcome = await rig.engine.run(task: "do it")
        #expect(rig.questions == [ask] && rig.desktop.inputs.isEmpty && rig.desktop.front == mail)
        #expect(outcome.added == ["do it here instead"] && !outcome.halted, "the chat goes on, and knows what they said")
        if no {
            #expect(outcome.notes == ["I stopped because you went to another app."] && rig.llm.requests.count == 1)
        } else {
            #expect(outcome.state == .done && rig.desktop.reads == ["TextEdit", "Mail"] && rig.llm.text(2).contains("- \"do it here instead\""))
        }
    }

    /// What they said before the question is no answer to it.
    @Test func wordsBeforeTheQuestionAnswerNothing() async {
        rig.llm.before { [rig] n in
            await MainActor.run {
                if n == 1 { #expect(rig.engine.hear("and then close it")) }
                if n == 1 { rig.desktop.front = mail }
            }
        }
        rig.llm.then(.calls(Tool.press(1)))
        let outcome = await rig.engine.run(task: "do it")   // the answer is no
        #expect(rig.questions == [ask] && outcome.halted && !rig.desktop.reads.contains("Mail"))
    }

    /// To move the pointer looks at nothing and changes nothing, but it is under their hand.
    @Test func thePointerIsNotTakenOutOfTheUsersHand() async {
        rig.llm.before { [rig] _ in await MainActor.run { rig.desktop.user.last = rig.clock.now } }
        rig.llm.then(.calls(("move", ["x": 5, "y": 5, "say": ""])))
        async let running = rig.engine.run(task: "do it")
        await rig.eventually("keeping still") { rig.clock.waits.contains(1) }
        #expect(rig.desktop.inputs.isEmpty)
        rig.clock.advance(by: 1)
        _ = await running
        #expect(rig.desktop.inputs.count == 1)
    }

    @Test func whoStaysWhereTheyAreIsLeftInPeace() async {
        rig.llm.before { [rig] n in await MainActor.run { if n == 2 { rig.desktop.front = mail } } }
        rig.llm.then(.calls(Tool.screenshot), .calls(Tool.press(1)))
        let outcome = await rig.engine.run(task: "do it")   // the answer is no
        #expect(outcome.state == .stopped && outcome.halted && outcome.notes == ["I stopped because you went to another app."])
        #expect(rig.last?.interrupted == true, "nothing failed")
        #expect(rig.desktop.front == mail && rig.desktop.inputs.isEmpty)
    }

    /// A press they have allowed opens Mail: that is his own doing, also when they scrolled through the page before the yes.
    @Test(arguments: [false, true]) func theAppHisOwnPressBroughtForwardIsWhereHeGoesOn(scrolledFirst: Bool) async {
        rig.show([button(1, "Send with Mail")] + fiveLinks.dropFirst())
        rig.show(fiveLinks, app: "Mail")
        rig.onQuestion = { [rig] in
            if scrolledFirst { rig.desktop.user.acts += 1 }
            rig.engine.answer($0.id, approved: true)
        }
        rig.desktop.during = { [rig] in if $0 == .pressElement(1) { rig.desktop.front = mail } }
        rig.llm.then(.calls(Tool.press(1)), .calls(Tool.press(2)))
        #expect(await rig.engine.run(task: "send this page with Mail").state == .done)
        #expect(rig.questions.count == 1 && rig.desktop.reads.suffix(2) == ["Mail", "Mail"] && rig.desktop.inputs == [.pressElement(1), .pressElement(2)])
    }

    @Test func anAppThatCameForwardWhileTheUserClickedIsTheirs() async {
        rig.llm.before { [rig] n in await MainActor.run { if n == 2 { (rig.desktop.front, rig.desktop.user.acts) = (mail, 1) } } }
        rig.llm.then(.calls(Tool.press(1)), .calls(Tool.press(2)), .calls(Tool.press(3)))
        rig.answers = [true]
        _ = await rig.engine.run(task: "do it")
        #expect(rig.questions == [ask] && !rig.desktop.reads.contains("Mail") && rig.desktop.inputs == [.pressElement(1), .pressElement(3)])
    }
}
