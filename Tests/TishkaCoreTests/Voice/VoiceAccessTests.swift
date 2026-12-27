import Foundation
import Testing
@testable import TishkaCore

/// A click that needs the microphone asks for it there and then, and goes on by itself once it is allowed.
@MainActor @Suite struct VoiceAccessTests {
    enum Click: CaseIterable { case button, handsFree }

    private func click(_ click: Click, _ rig: VoiceRig) {
        switch click {
        case .button: rig.flow.talk()
        case .handsFree: rig.flow.toggleHandsFree()
        }
    }

    @Test(arguments: Click.allCases)
    func oneClickAsksForAllThatIsMissingAndThenListens(by way: Click) async {
        let rig = VoiceRig()
        rig.problems = [.microphone, .speechRecognition]
        rig.grants = [true, true]
        click(way, rig)
        await rig.settle()
        #expect(rig.asked == [.microphone, .speech])
        #expect(rig.micIsOpen)
        #expect(rig.listening == (way == .button ? [true] : []))
        #expect(rig.flow.handsFree == (way == .handsFree))
        #expect(rig.notices.isEmpty)
    }

    @Test(arguments: Click.allCases)
    func aNoIsAskedForOnceAndAnsweredWithWhereToAllowIt(by way: Click) async {
        let rig = VoiceRig()
        rig.problems = [.microphone]
        click(way, rig)
        await rig.settle()
        #expect(rig.asked == [.microphone])
        #expect(rig.opens == 0)
        #expect(!rig.flow.handsFree)
        #expect(rig.notices == [VoiceProblem.microphone.notice])
    }

    @Test func whatNoPermissionCanFixIsOnlySaid() async {
        let rig = VoiceRig()
        rig.problems = [.needsAppBundle]
        await rig.talk()
        #expect(rig.asked.isEmpty)
        #expect(rig.notices == [VoiceProblem.needsAppBundle.notice])
    }

    @Test func clickingAgainUnderTheQuestionDoesNotAskTwice() async {
        let rig = VoiceRig()
        rig.problems = [.microphone, .microphone]
        rig.grants = [true]
        rig.slowAnswer = true
        rig.flow.talk()
        await rig.untilAsked()
        rig.flow.talk()
        await rig.answerPrompt()
        #expect(rig.asked == [.microphone])
        #expect(rig.listening == [true])
        #expect(rig.opens == 1)
    }

    @Test(arguments: [true, false])
    func anAnswerAfterTheChatIsClosedStartsNothing(granted: Bool) async {
        let rig = VoiceRig()
        rig.problems = [.microphone]
        rig.grants = [granted]
        rig.slowAnswer = true
        rig.flow.talk()
        await rig.untilAsked()
        rig.flow.leave()
        await rig.answerPrompt()
        #expect(rig.opens == 0)
        #expect(rig.listening.isEmpty)
        #expect(rig.notices.isEmpty)
    }

    @Test func aLateAnswerDoesNotTouchAQuestionAlreadyBeingRecorded() async {
        let rig = VoiceRig()
        rig.problems = [.microphone]
        rig.grants = [true]
        rig.slowAnswer = true
        rig.flow.talk()
        await rig.untilAsked()
        rig.flow.talk()             // allowed in System Settings meanwhile: this click finds nothing in the way
        await rig.answerPrompt()
        #expect(rig.listening == [true])
        #expect(rig.micIsOpen)
    }

    @Test func aHeldKeyNeverAsks() async {
        // Without Accessibility, Fn held with the arrows looks just like a dictation.
        let rig = VoiceRig.raw()
        rig.problems = [.microphone]
        rig.flow.keyDown(app: nil, at: 100)
        rig.advance(Dictation.holdThreshold)
        rig.flow.keyUp(at: 101)
        await rig.settle()
        #expect(rig.asked.isEmpty)
        #expect(rig.notices == [VoiceProblem.microphone.notice])
    }
}
