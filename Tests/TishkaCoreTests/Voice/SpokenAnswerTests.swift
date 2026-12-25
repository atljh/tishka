import Foundation
import Testing
@testable import TishkaCore

/// "May I?" is up. A no stops him whenever it is said (`VoiceAnswerTests` has the words); nothing
/// that is said lets him go on, and none of it reaches the chat.
@MainActor @Suite struct SpokenAnswerTests {
    /// Hands-free is on while a typed request is being carried out: he listens all the time.
    private func listening(_ next: String...) async -> VoiceRig {
        let rig = await VoiceRig.listening()
        rig.transcripts = next.map { .success($0) }
        rig.quiet(2)
        return rig
    }

    @Test func nothingSaidLetsHimGoOnAndANoStopsHim() async {
        let rig = await listening("Delete the build folder", "so what is it doing", "Да, давай", "Okay.", "ok, don't")
        await rig.utter()
        rig.ask()                       // now he listens even though the reply has not ended
        for _ in 0..<3 { await rig.utter() }
        #expect(rig.cancels == 0)
        #expect(rig.confirmPending)
        await rig.utter()
        #expect(rig.cancels == 1)
        #expect(rig.sent == ["Delete the build folder"])
        #expect(rig.notices.isEmpty)

        rig.flow.refresh()              // and he is back to waiting for the reply
        rig.speech(1)
        #expect(rig.sessions.count == 5)
    }

    /// The no begins this long after the question appears; or before it.
    @Test(arguments: [-0.5, 0, 0.2, 0.7, 30])
    func aNoCountsAtAnyTime(after: Double) async {
        let rig = await listening("Стой, не надо")
        rig.speech(max(0, -after))
        rig.ask()
        rig.quiet(max(0, after))
        rig.speech(1)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.cancels == 1)
        #expect(rig.sent.isEmpty)
    }

    @Test func soDoesOneThatIsStillBecomingTextAsTheQuestionAppears() async {
        let rig = await listening("no, leave it")
        rig.slowTranscripts = true
        rig.speech(1)
        rig.quiet(1.1)
        rig.ask()
        rig.sessions.last?.deliver()
        await rig.settle()
        #expect(rig.cancels == 1)
        #expect(rig.sent.isEmpty)
    }

    @Test(arguments: [false, true])
    func aNoTooShortToStandOutIsReadByTheRecogniser(byClick: Bool) async {
        let rig = await listening("Стоп.")
        rig.ask()
        if byClick { rig.flow.talk() }
        rig.quiet(5)                    // almost as long as he waits for somebody to say something
        rig.frames(3, rms: 0.2)         // a fifth of a second: to the level it is a cough
        rig.quiet(1.2)
        rig.partial?("Стоп")
        rig.quiet(2.1)
        await rig.settle()
        #expect(rig.cancels == 1)
    }

    @Test func aNoInTheRestOfADictationIsNotLetGoBy() async {
        let rig = await listening("Tell Anna it is fine", "no, not that")
        await rig.press()
        rig.speech(1)
        rig.flow.keyUp(at: 101.3)
        rig.speech(0.3)                 // not for him, until they ask
        rig.ask()
        rig.speech(0.5)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.cancels == 1)
        #expect(rig.sent.isEmpty)
    }

    @Test(arguments: ["go ahead", "", "what is it doing"])
    func aQuestionAskedByClickMeanwhileIsNeitherShownNorAnswered(said: String) async {
        let rig = VoiceRig()
        rig.chatBusy = true
        rig.working = true
        rig.transcripts = [.success(said)]
        rig.ask()
        await rig.talk()
        rig.speech(0.5)
        rig.partial?("go")
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.listening == [true, false])
        #expect([rig.heard, rig.notices, rig.sent, rig.interjected].joined().isEmpty)
        #expect(rig.cancels == 0)
    }

    /// The no is the answer; what stands beside it is for his hands all the same, and so is a stop of everything.
    @Test(arguments: [("No, to Ivan", true), ("нет, не этот, а соседний", true), ("стоп", true), ("нет", false), ("No, please don't!", false), ("to Ivan", false)])
    func whatIsSaidBesideTheNoIsForHisHands(said: String, passedOn: Bool) async {
        let rig = await listening(said)
        rig.working = true
        rig.ask()
        await rig.utter()
        #expect(rig.interjected == (passedOn ? [said] : []))
        #expect(rig.cancels == (said == "to Ivan" ? 0 : 1) && rig.sent.isEmpty)
    }

    /// A command that has its yes from the button is done in no time, and the chat is free again.
    @Test func whatWasSaidMeanwhileIsNotForTheChatAfterwardsEither() async {
        let rig = await listening("okay")
        rig.slowTranscripts = true
        rig.ask()
        rig.speech(0.5)
        rig.answered()                  // by the button, while the word is still in the air
        rig.quiet(1.1)
        rig.sessions.last?.deliver()
        await rig.settle()
        #expect(rig.sent.isEmpty)
    }

    @Test(arguments: [false, true])
    func whatIsSaidOnceTheyHaveTheirAnswerIsForTheChat(byClick: Bool) async {
        let rig = await listening("What time is it?")
        rig.ask()
        if byClick { rig.flow.talk() }
        rig.quiet(1)
        rig.frames(1, rms: 0.2)         // the click on the button
        rig.answered()
        rig.quiet(1)
        await rig.utter()
        #expect(rig.sent == ["What time is it?"])
    }
}
