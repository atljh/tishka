import Foundation
import Testing
@testable import TishkaCore

/// The user's own hands come first.
@MainActor @Suite struct HandsYieldTests {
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

    @Test func whoStaysWhereTheyAreIsLeftInPeace() async {
        rig.llm.before { [rig] n in await MainActor.run { if n == 2 { rig.desktop.front = mail } } }
        rig.llm.then(.calls(Tool.screenshot), .calls(Tool.press(1)))
        let outcome = await rig.engine.run(task: "do it")   // the answer is no
        #expect(outcome.state == .stopped && outcome.halted && outcome.notes == ["I stopped because you went to another app."])
        #expect(rig.last?.interrupted == true, "nothing failed")
        #expect(rig.desktop.front == mail && rig.desktop.inputs.isEmpty)
    }

    @Test func anAppThatCameForwardWhileTheUserClickedIsTheirs() async {
        rig.llm.before { [rig] n in await MainActor.run { if n == 2 { (rig.desktop.front, rig.desktop.user.acts) = (mail, 1) } } }
        rig.llm.then(.calls(Tool.press(1)), .calls(Tool.press(2)), .calls(Tool.press(3)))
        rig.answers = [true]
        _ = await rig.engine.run(task: "do it")
        #expect(rig.questions == [ask] && !rig.desktop.reads.contains("Mail") && rig.desktop.inputs == [.pressElement(1), .pressElement(3)])
    }
}
