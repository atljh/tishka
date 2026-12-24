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
        #expect(rig.heard.isEmpty)      // the chat shows what it accepts by itself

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
        rig.quiet(20)
        await rig.settle()
        #expect(rig.sessions.isEmpty)
        rig.transcripts = [.success("Hello there")]
        await rig.utter()
        #expect(rig.sent == ["Hello there"])
        // The moment before the first sound went along.
        #expect((rig.sessions.first?.frames ?? 0) > Int(2.1 * 1000 / Endpointer.frameMs))
    }

    @Test(arguments: [92, 93, 94, 95, 187, 1000])
    func anUtteranceIsHeardFromItsFirstSoundWheneverItBegins(silentFrames: Int) async {
        // Listening once began afresh every six seconds and lost what was being said just then.
        let rig = await listening()
        rig.transcripts = [.success("first"), .success("second")]
        rig.frames(silentFrames, rms: 0.002)
        rig.frames(15, rms: 0.2)
        rig.frames(18, rms: 0.002)
        await rig.settle()
        #expect(rig.sessions.count == 1)
        #expect(rig.sent == ["first"])
        #expect(rig.sessions.first?.frames == 8 + 15 + 16)   // the half second before it, the words, the pause
    }

    @Test func aWordBegunAsAKnockIsGivenUpIsHeard() async {
        let rig = await listening()
        rig.transcripts = [.success("What was that?"), .success("too late")]
        rig.quiet(2)
        rig.frames(1, rms: 0.3)                 // something falls: transcribing has begun, and nobody talks
        rig.frames(92, rms: 0.002)
        rig.speech(1)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sent == ["What was that?"])
    }

    @Test func theFirstSentenceAfterSwitchingItOnIsHeard() async {
        let rig = await listening()             // and he is being talked to before the first frame arrives
        rig.transcripts = [.success("What time is it?")]
        let syllables = [0.20, 0.12, 0.24, 0.15, 0.09, 0.21, 0.17, 0.10, 0.23, 0.14]
        for index in 0..<20 { rig.frames(1, rms: syllables[index % syllables.count]) }
        rig.quiet(1.5)
        await rig.settle()
        #expect(rig.sent == ["What time is it?"])
        #expect((rig.sessions.first?.frames ?? 0) >= 20 + 15)       // from its first sound, not from where the room was understood
    }

    @Test func aShortWordTheRecogniserReadsIsAnUtterance() async {
        let rig = await listening()
        rig.transcripts = [.success("Привет")]
        rig.quiet(0.5)
        rig.frames(2, rms: 0.1)                 // two loud frames are a cough to the level
        rig.partial?("Привет")
        rig.quiet(2.1)
        await rig.settle()
        #expect(rig.sent == ["Привет"])
        #expect(rig.heard.isEmpty)              // what the room says is not shown until the chat takes it
    }

    @Test func aSilentRoomDoesNotKeepTellingTheIslandTheSameLevel() async {
        let rig = await listening()
        rig.quiet(1)
        let before = rig.levels.count
        for index in 0..<160 { rig.frames(1, rms: 0.002 + 0.003 * Double(index % 3)) }   // ten seconds, never quite the same
        #expect(rig.levels.count == before)
        rig.speech(0.5)
        rig.quiet(1.1)
        #expect(rig.levels.dropFirst(before) == [1, 0.02, 0])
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
        rig.sessions.first?.deliver()
        for _ in 0..<100 { await Task.yield() }
        #expect(rig.sessions.last?.cancelled == false)
        rig.quiet(1.1)
        rig.sessions.last?.deliver()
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

    @Test func aClickToTalkOnTopTakesTheMicrophoneAndGivesItBack() async {
        let rig = await listening()
        rig.transcripts = [.success("dropped"), .success("What is on port 3000?"), .success("And 8080?")]
        rig.quiet(0.3)
        rig.speech(0.5)                 // hands-free is in the middle of an utterance
        #expect(rig.sessions.count == 1)

        rig.flow.talk()
        #expect(rig.sessions.first?.cancelled == true)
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

    @Test(arguments: [0.05, 0.3])
    func aNoiseThatStartsLaterIsTheRoomAfterAMinute(noise: Double) async {
        let rig = await listening()
        rig.transcripts = [.success("[noise]"), .success("What time is it?")]
        rig.quiet(0.3)
        rig.frames(940, rms: noise)             // a fan comes on, or loud music: for a minute it passes for a voice
        await rig.settle()
        #expect(rig.sessions.count == 1)
        #expect(rig.sent.isEmpty)
        rig.frames(15, rms: noise)              // then it is measured as the room
        rig.frames(16, rms: 1)                  // and a voice over it is heard again
        rig.frames(18, rms: noise)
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
        #expect(rig.sessions.first?.cancelled == true)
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
        rig.sessions.first?.deliver()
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

    @Test func anotherMicrophoneHearsTheRoomAtItsOwnLevel() async {
        let rig = await listening()
        rig.transcripts = [.success("Can you hear me now?")]
        rig.frames(30, rms: 0.05)       // the first one is near the fan
        rig.micIsOpen = false
        rig.flow.micLost()
        await rig.settle()
        // The next one is not, and is spoken into at once: that is a voice, and not half as loud as the fan would need.
        for rms in EndpointerTests.spoken[0] { rig.frames(1, rms: max(0.002, rms * 0.5)) }
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sent == ["Can you hear me now?"])
        #expect((rig.sessions.first?.frames ?? 0) >= EndpointerTests.spoken[0].count)
    }

    @Test func aSentenceCutInTwoByAChangeOfMicrophoneIsNotSentInHalves() async {
        let rig = await listening()
        rig.transcripts = [.success("Move everything to the trash"), .success("except the photos"), .success("What time is it?")]
        rig.quiet(0.3)
        rig.speech(1)
        rig.micIsOpen = false
        rig.flow.micLost()
        await rig.settle()
        rig.quiet(0.3)
        rig.speech(1)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sent.isEmpty)
        #expect(rig.sessions.count == 1)
        rig.transcripts = [.success("What time is it?")]
        await rig.utter()
        #expect(rig.sent == ["What time is it?"])
    }

    @Test func aHeadsetArrivingIsSurvivedButNotADeviceThatWillNotStay() async {
        let rig = await listening()
        func lose() async {             // the shell has closed the microphone: the sound goes elsewhere
            rig.micIsOpen = false
            rig.flow.micLost()
            await rig.settle()
        }
        await lose()                    // headphones appear
        rig.advance(1.2)
        await lose()                    // and switch to call mode
        #expect(rig.opens == 3)
        #expect(rig.flow.handsFree)
        rig.transcripts = [.success("Still here?")]
        await rig.utter()
        #expect(rig.sent == ["Still here?"])

        rig.advance(600)                // much later, another device: the same again
        await lose()
        rig.advance(2)
        await lose()
        #expect(rig.opens == 5)
        #expect(rig.flow.handsFree)
        rig.advance(2)
        await lose()                    // the third time in five seconds: it will not stay
        #expect(rig.opens == 5)
        #expect(!rig.flow.handsFree)
        #expect(rig.notices == [VoiceProblem.noMicrophone.notice])
    }
}
