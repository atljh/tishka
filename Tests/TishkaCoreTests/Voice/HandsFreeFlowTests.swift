import Foundation
import Testing
@testable import TishkaCore

/// Hands-free: listen, send, wait for the answer, listen again.
@MainActor @Suite struct HandsFreeFlowTests {
    /// A rig with hands-free on and the microphone open.
    private func listening() async -> VoiceRig {
        let rig = VoiceRig()
        rig.flow.toggleHandsFree()
        await rig.settle()
        return rig
    }

    @Test func itListensSendsWaitsForTheAnswerAndListensAgain() async {
        let rig = await listening()
        #expect(rig.flow.handsFree)
        #expect(rig.handsFree == [true])
        #expect(rig.reveals == 1)
        #expect(rig.opens == 1)

        rig.transcripts = [.success("What time is it?"), .success("And tomorrow?")]
        await rig.utter()
        #expect(rig.sent == ["What time is it?"])
        #expect(rig.heard == ["What time is it?"])

        // While he is on it, nothing is recorded.
        rig.speech(1)
        #expect(rig.sessions.count == 1)

        rig.reply("It is noon.")
        #expect(rig.said.isEmpty)   // spoken replies are off
        await rig.utter()
        #expect(rig.sent == ["What time is it?", "And tomorrow?"])

        // One microphone, opened once, for the whole session.
        #expect(rig.opens == 1)
        #expect(rig.closes == 0)
        rig.flow.toggleHandsFree()
        #expect(rig.handsFree == [true, false])
        #expect(rig.closes == 1)
        #expect(rig.listening.isEmpty)   // the chat's own "Listening…" belongs to click-to-talk
        #expect(rig.notices.isEmpty)
    }

    @Test func nothingIsTranscribedUntilSomebodyTalks() async {
        let rig = await listening()
        rig.quiet(20)   // three give-ups in a row: nothing to say about them
        await rig.settle()
        #expect(rig.sessions.isEmpty)
        rig.transcripts = [.success("Hello there")]
        await rig.utter()
        #expect(rig.sent == ["Hello there"])
        // The moment before the first sound went along.
        #expect(rig.sessions[0].frames > Int(2.1 * 1000 / Endpointer.frameMs))
    }

    @Test func whatIsSaidWhileNoiseBecomesTextIsNotLost() async {
        let rig = await listening()
        rig.slowTranscripts = true
        rig.transcripts = [.success("[BLANK_AUDIO]"), .success("What time is it?")]
        rig.quiet(0.3)
        rig.speech(1)       // a door, say
        rig.quiet(1.1)
        rig.speech(1)       // the user, while the recogniser is still on the door
        #expect(rig.sessions.count == 2)
        rig.sessions[0].deliver()
        for _ in 0..<100 { await Task.yield() }
        #expect(!rig.sessions[1].cancelled)
        rig.quiet(1.1)
        rig.sessions[1].deliver()
        await rig.settle()
        #expect(rig.sent == ["What time is it?"])
    }

    @Test func aBusyChatDropsTheUtteranceWithoutAWord() async {
        let rig = await listening()
        rig.transcripts = [.success("First"), .success("Second")]
        rig.chatBusy = true
        await rig.utter()
        #expect(rig.sent.isEmpty)
        #expect(rig.notices.isEmpty)
        // And goes on listening.
        rig.chatBusy = false
        await rig.utter()
        #expect(rig.sent == ["Second"])
    }

    @Test func noAnswerForAMinuteAndHeListensAgain() async {
        let rig = await listening()
        rig.transcripts = [.success("Anyone there?"), .success("Hello?")]
        await rig.utter()
        #expect(rig.sent == ["Anyone there?"])
        #expect(rig.scheduled == rig.now.addingTimeInterval(60))

        rig.advance(59)
        rig.speech(1)
        #expect(rig.sessions.count == 1)   // still waiting

        rig.advance(1)
        await rig.utter()
        #expect(rig.sent == ["Anyone there?", "Hello?"])
    }

    @Test func nothingListensWhileHeTalksNorRightAfter() async {
        let rig = await listening()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("What time is it?"), .success("And in Tokyo?")]
        await rig.utter()

        rig.reply("It is noon. Time for", end: false)
        #expect(rig.said == ["It is noon."])
        rig.flow.speechEnded()          // a gap between two sentences of one reply
        rig.advance(1)
        rig.speech(1)
        #expect(rig.sessions.count == 1)

        rig.reply(" lunch.")
        #expect(rig.said == ["It is noon.", "Time for lunch."])
        rig.speech(1)                   // his own voice in the microphone
        #expect(rig.sessions.count == 1)

        rig.flow.speechEnded()
        rig.speech(0.2)                 // the room still rings
        #expect(rig.sessions.count == 1)
        rig.advance(0.3)
        await rig.utter()
        #expect(rig.sent == ["What time is it?", "And in Tokyo?"])
        #expect(rig.listening.isEmpty)  // hands-free never opens the chat's own listening row
    }

    @Test func switchingItOffAlsoStopsHimTalking() async {
        let rig = await listening()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("Tell me a story")]
        await rig.utter()
        rig.reply("Once upon a time. There was", end: false)
        #expect(rig.said == ["Once upon a time."])
        let stops = rig.stops
        rig.flow.toggleHandsFree()
        #expect(rig.stops == stops + 1)
        rig.reply(" a house spirit. The end.")   // the rest of the reply stays unspoken
        #expect(rig.said == ["Once upon a time."])
        #expect(!rig.micIsOpen)
    }

    @Test func noiseFillersAndPassingRemarksAreNotQuestions() async {
        let rig = await listening()
        rig.transcripts = [.success(" you"), .success("[BLANK_AUDIO]"), .success("Thank you."), .success("Хм…"), .success("Привет, Тишка")]
        for _ in 0..<5 { await rig.utter() }
        #expect(rig.sent == ["Привет, Тишка"])
        #expect(rig.notices.isEmpty)
    }

    @Test func aSpokenAnswerReachesTheHandsWhileHeWaits() async {
        let rig = await listening()
        rig.transcripts = [.success("Delete the build folder"), .success("so what is it doing"), .success("Да, давай"), .success("ok, don't")]
        await rig.utter()
        #expect(rig.sent == ["Delete the build folder"])

        // His hands ask "May I?": now he listens even though the reply has not ended.
        rig.confirmPending = true
        rig.flow.refresh()
        await rig.utter()               // not an answer, and he is still on the last one: dropped
        #expect(rig.sent.count == 1)
        #expect(rig.answers.isEmpty)
        await rig.utter()
        #expect(rig.answers == [true])
        await rig.utter()
        #expect(rig.answers == [true, false])
        #expect(rig.sent.count == 1)

        // Answered: back to waiting for the reply.
        rig.confirmPending = false
        rig.flow.refresh()
        rig.speech(1)
        #expect(rig.sessions.count == 4)
    }

    @Test func aClickToTalkOnTopTakesTheMicrophoneAndGivesItBack() async {
        let rig = await listening()
        rig.transcripts = [.success("dropped"), .success("What is on port 3000?"), .success("And 8080?")]
        rig.quiet(0.3)
        rig.speech(0.5)                 // hands-free is in the middle of an utterance
        #expect(rig.sessions.count == 1)

        rig.flow.talk()
        #expect(rig.sessions[0].cancelled)
        #expect(rig.listening == [true])
        rig.quiet(0.2)                  // a question is transcribed from its first frame
        #expect(rig.sessions.count == 2)
        rig.speech(1)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.listening == [true, false])
        #expect(rig.sent == ["What is on port 3000?"])

        rig.reply("Nothing.")
        await rig.utter()               // hands-free again, on the same open microphone
        #expect(rig.sent == ["What is on port 3000?", "And 8080?"])
        #expect(rig.opens == 1)
        #expect(rig.closes == 0)
        #expect(rig.flow.handsFree)
    }

    @Test func aRecordingCutShortBeforeItMeasuredTheRoomHandsOnNoLevel() async {
        let rig = await listening()             // the microphone is open and not one frame has come
        rig.flow.talk()                         // a question on top, at once
        rig.frames(110, rms: 0.05)              // seven seconds of a loud fan and nobody talking
        await rig.settle()
        #expect(rig.listening == [true, false]) // the fan was measured as the room, not taken for a voice
        #expect(rig.sent.isEmpty)
    }

    @Test func aNoiseThatStartsLaterIsTheRoomAfterAMinute() async {
        let rig = await listening()
        rig.transcripts = [.success("[noise]"), .success("What time is it?")]
        rig.quiet(0.3)
        rig.frames(940, rms: 0.05)              // a fan comes on: for a minute it passes for a voice
        await rig.settle()
        #expect(rig.sessions.count == 1)
        #expect(rig.sent.isEmpty)
        rig.frames(10, rms: 0.05)               // then it is measured as the room
        rig.frames(16, rms: 0.5)                // and a voice over it is heard again
        rig.frames(18, rms: 0.05)
        await rig.settle()
        #expect(rig.sent == ["What time is it?"])
    }

    @Test func switchingItOnEndsAQuestionBeingRecorded() async {
        let rig = VoiceRig()
        rig.flow.talk()
        await rig.settle()
        rig.quiet(0.3)
        rig.speech(0.5)
        rig.flow.toggleHandsFree()
        #expect(rig.listening == [true, false])
        #expect(rig.sessions[0].cancelled)
        await rig.settle()
        #expect(rig.sent.isEmpty)
        #expect(rig.opens == 1)         // the microphone it already had
        #expect(rig.flow.handsFree)
    }

    @Test func switchingItOffDropsWhatWasBeingTranscribed() async {
        let rig = await listening()
        rig.slowTranscripts = true
        rig.transcripts = [.success("Too late")]
        rig.quiet(0.3)
        rig.speech(1)
        rig.quiet(1.1)
        rig.flow.toggleHandsFree()
        #expect(!rig.micIsOpen)
        rig.sessions[0].deliver()
        await rig.settle()
        #expect(rig.sent.isEmpty)
        #expect(!rig.flow.handsFree)
    }

    @Test func withoutPermissionItStaysOffAndSaysWhatToAllow() async {
        let rig = VoiceRig()
        rig.problems = [.speechRecognition]
        rig.flow.toggleHandsFree()
        await rig.settle()
        #expect(!rig.flow.handsFree)
        #expect(rig.handsFree.isEmpty)
        #expect(rig.opens == 0)
        #expect(rig.notices == [VoiceProblem.speechRecognition.notice])
    }

    @Test func oneUnreadableUtteranceIsLetGoButAMissingLanguageSwitchesItOff() async {
        let rig = await listening()
        rig.transcripts = [.failure(.failed), .failure(.languageUnavailable("ru-RU"))]
        await rig.utter()
        #expect(rig.flow.handsFree)
        #expect(rig.notices.isEmpty)
        await rig.utter()
        #expect(!rig.flow.handsFree)
        #expect(rig.handsFree == [true, false])
        #expect(rig.notices == [VoiceProblem.languageUnavailable("ru-RU").notice])
        #expect(!rig.micIsOpen)
    }

    @Test func aMicrophoneThatWillNotOpenSwitchesItOff() async {
        let rig = VoiceRig()
        rig.micProblem = .noMicrophone
        rig.flow.toggleHandsFree()
        await rig.settle()
        #expect(rig.handsFree == [true, false])
        #expect(rig.notices == [VoiceProblem.noMicrophone.notice])
        #expect(rig.opens == 1)         // and it does not keep trying
    }

    @Test func aChangeOfMicrophoneIsSurvivedOnceButNotTwiceInARow() async {
        let rig = await listening()
        rig.micIsOpen = false           // the shell closed it: headphones were plugged in
        rig.flow.micLost()
        await rig.settle()
        #expect(rig.opens == 2)
        #expect(rig.flow.handsFree)
        rig.transcripts = [.success("Still here?")]
        await rig.utter()
        #expect(rig.sent == ["Still here?"])

        rig.advance(600)                // much later, another change: the same again
        rig.flow.micLost()
        await rig.settle()
        #expect(rig.opens == 3)

        rig.flow.micLost()              // and again at once: a device that will not stay
        await rig.settle()
        #expect(rig.opens == 3)
        #expect(!rig.flow.handsFree)
        #expect(rig.notices == [VoiceProblem.noMicrophone.notice])
    }
}
