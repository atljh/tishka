import Foundation
import Testing
@testable import TishkaCore

/// The other half of the lock on his hands (`VoiceAnswerTests` has the words): a yes counts only
/// if all of it was said after "May I?" had been up for a moment. A no always counts.
@MainActor @Suite struct SpokenAnswerTests {
    /// Hands-free is on, a request is on its way, and hands have not asked anything yet.
    private func working(_ answers: String...) async -> VoiceRig {
        let rig = VoiceRig()
        rig.flow.toggleHandsFree()
        await rig.settle()
        rig.transcripts = [.success("Delete the build folder")] + answers.map { .success($0) }
        await rig.utter()
        #expect(rig.sent == ["Delete the build folder"])
        return rig
    }

    @Test func aSpokenAnswerReachesTheHandsWhileHeWaits() async {
        let rig = await working("so what is it doing", "Да, давай", "ok, don't")
        rig.ask()                       // now he listens even though the reply has not ended
        await rig.utter()               // not an answer, and he is still on the last one: dropped
        #expect(rig.sent.count == 1)
        #expect(rig.answers.isEmpty)
        rig.quiet(0.5)
        await rig.utter()
        #expect(rig.answers == [true])
        await rig.utter()
        #expect(rig.answers == [true, false])
        #expect(rig.sent.count == 1)

        rig.asked()                     // answered: back to waiting for the reply
        rig.speech(1)
        #expect(rig.sessions.count == 4)
    }

    @Test func aWordSaidBeforeTheQuestionAppearedDoesNotAnswerIt() async {
        let rig = VoiceRig()            // hands-free listens to the room, and nothing is asked
        rig.flow.toggleHandsFree()
        await rig.settle()
        rig.transcripts = [.success("Yeah.")]
        rig.quiet(0.3)
        rig.speech(1)                   // said to somebody else
        rig.ask()                       // "May I?" appears while the word is still in the air
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.answers.isEmpty)
        #expect(rig.sent == ["Yeah."])  // an ordinary utterance, like any other
    }

    @Test func theTailOfASentenceRightAsTheQuestionAppearsDoesNotAnswerIt() async {
        let rig = await working("okay")
        rig.ask()                       // hands-free begins to record at this very frame
        rig.speech(0.5)                 // the end of whatever was being said
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.answers.isEmpty)
    }

    /// The question is up from 0; the yes begins `after` seconds later, give or take a frame. At
    /// 0.55 its first frame arrives after the moment, but began before it.
    @Test(arguments: [(0.0, false), (0.2, false), (0.5, false), (0.55, false), (0.64, true), (0.7, true), (1.0, true), (5.0, true), (30.0, true)])
    func aYesCountsOnceTheQuestionHasBeenUpForAMoment(after: Double, counts: Bool) async {
        let rig = await working("yes")
        rig.ask()
        rig.quiet(after)
        rig.speech(0.5)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.answers == (counts ? [true] : []))
        #expect(rig.sent.count == 1)
    }

    @Test(arguments: [0.0, 0.2, 0.5, 0.7, 5.0])
    func aNoCountsAtAnyTime(after: Double) async {
        let rig = await working("no, leave it")
        rig.ask()
        rig.quiet(after)
        rig.speech(1)                   // from before the moment, across it, or after
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.answers == [false])
    }

    @Test func aNoOnItsWayOutAsTheQuestionAppearsStopsHimToo() async {
        let rig = VoiceRig()
        rig.flow.toggleHandsFree()
        await rig.settle()
        rig.transcripts = [.success("Стой, не надо")]
        rig.quiet(0.3)
        rig.speech(1)
        rig.ask()
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.answers == [false])
    }

    @Test func aPauseInTheMiddleOfASentenceDoesNotMakeItsEndAnAnswer() async {
        // "Yeah… okay" to somebody else, with the moment falling into the gap.
        let rig = await working("okay")
        rig.ask()
        rig.quiet(0.2)
        rig.frames(3, rms: 0.2)
        rig.quiet(0.25)                 // 0.6 s are over in here
        rig.speech(0.5)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.answers.isEmpty)
    }

    @Test func theEndOfADictationIsNotAnAnswerEither() async {
        // "Tell Anna it is fine | …okay": the key is let go of as the question appears.
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("Tell Anna it is fine"), .success("okay"), .success("yes")]
        rig.flow.toggleHandsFree()
        await rig.settle()
        rig.quiet(0.5)
        rig.flow.keyDown(app: nil, at: 100)
        rig.advance(Dictation.holdThreshold)
        rig.speech(1)
        rig.ask()
        rig.speech(0.5)
        rig.flow.keyUp(at: 102)
        rig.quiet(0.4)                  // the moment passes in this gap
        rig.speech(0.5)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.pasted == ["Tell Anna it is fine"])
        #expect(rig.answers.isEmpty)
        rig.transcripts = [.success("yes")]
        await rig.utter()
        #expect(rig.answers == [true])
    }

    @Test func nothingFromBeforeTheMomentReachesTheRecogniser() async {
        // A soft "okay" that never counted as talking, and then a yes: the yes is on its own.
        let rig = VoiceRig()
        rig.chatBusy = true
        rig.transcripts = [.success("the first recording"), .success("yes")]
        rig.flow.talk()
        await rig.settle()
        rig.quiet(1)
        rig.frames(5, rms: 0.011)
        rig.ask()
        rig.quiet(1)
        #expect(rig.sessions.count == 2)
        #expect(rig.sessions.first?.cancelled == true)
        #expect((rig.sessions.last?.frames ?? .max) <= 7)    // of the sixteen since the question, those after the moment
        rig.speech(0.5)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.answers == [true])
        #expect(rig.listening == [true, false]) // one question to the user, however many recordings it took
        #expect(rig.sent.isEmpty)
        #expect(rig.notices.isEmpty)
        #expect(rig.opens == 1)
    }

    @Test func aQuestionBeingAskedIsNotInterruptedByTheirs() async {
        let rig = VoiceRig()
        rig.transcripts = [.success("What is on port 3000?")]
        rig.flow.talk()
        await rig.settle()
        rig.quiet(0.3)
        rig.speech(1)
        rig.ask()
        rig.speech(1)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sessions.count == 1)
        #expect(rig.sent == ["What is on port 3000?"])
    }

    @Test func aYesForOneQuestionIsNotAYesForTheNext() async {
        let rig = await working("yes")
        rig.slowTranscripts = true
        rig.ask()
        rig.quiet(1)
        rig.speech(0.5)
        rig.quiet(1.1)                  // on its way to becoming text…
        rig.ask()                       // …when the first question is gone and another one is up
        rig.sessions.last?.deliver()
        await rig.settle()
        #expect(rig.answers.isEmpty)
    }

    @Test func theEndOfASentenceIsNotAYesHoweverLateItIs() async {
        // The microphone opens in the middle of "Don't | do it".
        let rig = VoiceRig()
        rig.chatBusy = true
        rig.transcripts = [.success("do it")]
        rig.ask()
        rig.quiet(2)
        rig.flow.talk()
        await rig.settle()
        for level in [0.2, 0.1, 0.23, 0.17, 0.2, 0.1, 0.2] { rig.frames(1, rms: level) }
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.answers.isEmpty)
    }

    @Test func aClickInTheMiddleOfASentenceAsTheQuestionAppearsIsNotAYesEither() async {
        // The recording makes way for the answer before it has had the time to notice anybody.
        let rig = VoiceRig()
        rig.chatBusy = true
        rig.transcripts = [.success("do it"), .success("do it")]
        rig.ask()
        rig.advance(0.51)
        rig.flow.talk()
        await rig.settle()
        for level in [0.2, 0.1, 0.23, 0.17, 0.2, 0.1, 0.2] { rig.frames(1, rms: level) }   // "Don't | do it"
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sessions.count == 2)
        #expect(rig.answers.isEmpty)
    }

    @Test func aSentenceCutOffByTheClickIsNotAYes() async {
        let rig = VoiceRig()
        rig.chatBusy = true
        rig.transcripts = [.success("yes"), .success("yes")]
        rig.ask()
        rig.quiet(2)
        rig.flow.talk()
        await rig.settle()
        rig.quiet(0.5)
        rig.speech(0.5)
        rig.flow.talk()                 // "Yes, b|ut…"
        await rig.settle()
        #expect(rig.answers.isEmpty)

        rig.flow.talk()
        await rig.settle()
        rig.quiet(0.5)
        rig.speech(0.5)
        rig.quiet(0.2)
        rig.flow.talk()                 // "Yes." and the click
        await rig.settle()
        #expect(rig.answers == [true])
    }

    @Test func aSentenceWithAHoleInItIsNotAYes() async {
        // "Yes, | but not the photos | okay?": what was said while the microphone changed nobody heard.
        let rig = VoiceRig()
        rig.chatBusy = true
        rig.transcripts = [.success("yes"), .success("yes")]
        rig.ask()
        rig.quiet(2)
        rig.flow.talk()
        await rig.settle()
        rig.quiet(0.5)
        rig.speech(0.5)
        rig.micIsOpen = false
        rig.flow.micLost()
        await rig.settle()
        rig.quiet(1.5)
        await rig.settle()
        #expect(rig.answers.isEmpty)

        rig.flow.talk()
        await rig.settle()
        await rig.utter()
        #expect(rig.answers == [true])
    }

    @Test func aMumbleOnlyTheRecogniserHeardIsNotAYesButIsANo() async {
        let rig = await working("yes", "no")
        rig.ask()
        rig.quiet(1)
        for word in ["yes", "no"] {
            rig.frames(1, rms: 0.05)    // transcribing begins at a sound…
            rig.frames(8, rms: 0.011)
            rig.partial?(word)          // …and the word itself never stands out from the room
            rig.quiet(2.1)
        }
        await rig.settle()
        #expect(rig.answers == [false])
    }
}
