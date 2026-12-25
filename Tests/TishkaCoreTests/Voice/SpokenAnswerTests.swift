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
        let before = rig.sessions.count
        rig.speech(1)
        #expect(rig.sessions.count == before)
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

    /// The question comes up while he reads his reply aloud: he falls silent and listens at once. Also right after his last word.
    @Test(arguments: [false, true])
    func aNoCountsWhileHeReadsAloud(lastWord: Bool) async {
        let rig = await listening("Delete the build folder", "No.")
        rig.store.update { $0.speak = true }
        await rig.utter()
        rig.reply("All right, I am deleting the build folder now. ", end: false)
        if lastWord { rig.flow.speechEnded() }
        let stops = rig.stops
        rig.ask()
        #expect(rig.stops == stops + (lastWord ? 0 : 1))
        rig.speech(0.4)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.cancels == 1 && rig.sent.count == 1)
    }

    enum Then: CaseIterable { case losesTheMicrophone, tapsTheKey, dictates, switchesOff, switchesOffAsItIsRead }

    /// "No, my wife is calling", and before its pause is over the recording is taken away. The no counts, and nothing else of it goes anywhere.
    @Test(arguments: Then.allCases, [false, true])
    func aNoCountsWhateverBecomesOfItsRecording(then: Then, read: Bool) async {
        let rig = await listening("no, my wife is calling", "See you on Friday")
        rig.working = true
        rig.chatBusy = true
        rig.ask()
        rig.slowTranscripts = then == .switchesOffAsItIsRead
        rig.speech(0.7)
        if read { rig.partial?("no, my wife") }        // the recogniser has read that much already
        rig.quiet(then == .switchesOffAsItIsRead ? 1.1 : 0.4)
        switch then {
        case .losesTheMicrophone: await rig.loseMic()
        case .tapsTheKey:
            rig.flow.keyDown(app: nil, at: 100)
            rig.advance(0.2)
            rig.flow.keyUp(at: 100.2)
        case .dictates: await rig.dictate()
        case .switchesOff, .switchesOffAsItIsRead: rig.flow.toggleHandsFree()
        }
        rig.sessions.forEach { $0.deliver() }
        await rig.settle()
        #expect(rig.cancels == 1 && !rig.confirmPending)
        #expect([rig.interjected, rig.sent].joined().isEmpty)
        #expect(rig.pasted == (then == .dictates ? ["See you on Friday"] : []))
    }

    /// A dictation that is called off while they ask was never for him, and nobody looks into it.
    @Test func aDictationCalledOffIsNoAnswer() async {
        let rig = await listening("no, my PIN is four four one two")
        rig.working = true
        rig.ask()
        await rig.press()
        rig.speech(1)
        rig.flow.keyCancelled()
        await rig.settle()
        #expect(rig.cancels == 0)
        #expect([rig.interjected, rig.sent, rig.pasted].joined().isEmpty)
    }

    /// With a television on nothing ends an utterance but its cap, a minute later.
    @Test func overATelevisionANoCountsAsItIsRead() async {
        let rig = await listening("and now the weather, no, stop, tomorrow it will rain")
        rig.ask()
        rig.speech(0.5)
        rig.partial?("and now the weather")
        #expect(rig.cancels == 0)
        rig.speech(0.5)
        rig.partial?("and now the weather no stop")
        #expect(rig.cancels == 1)
        rig.speech(0.5)
        rig.partial?("and now the weather no stop tomorrow")
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.cancels == 1 && rig.sent.isEmpty)
    }

    /// Too soft to stand out from the room. While they ask, the recogniser gets everything.
    @Test func aSoftNoIsRead() async {
        let rig = await listening("no, please don't")
        rig.ask()
        rig.quiet(1)
        rig.frames(10, rms: 0.011)
        rig.partial?("no, please don't")
        #expect(rig.cancels == 1)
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
        for early in [false, true] {   // the no is read while the rest is still being said
            let rig = await listening(said)
            rig.working = true
            rig.ask()
            rig.speech(0.5)
            if early { rig.partial?(String(said.prefix(5))) }
            rig.speech(0.5)
            rig.quiet(1.1)
            await rig.settle()
            #expect(rig.interjected == (passedOn ? [said] : []))
            #expect(rig.cancels == (said == "to Ivan" ? 0 : 1) && rig.sent.isEmpty)
        }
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
