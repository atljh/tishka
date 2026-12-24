import Foundation
import Testing
@testable import TishkaCore

/// Click-to-talk: one question by voice.
@MainActor @Suite struct TalkFlowTests {
    private let didNotCatch = "I didn't catch that."

    @Test func aQuestionIsSentAboutASecondAfterTheUserStopsTalking() async {
        let rig = VoiceRig()
        rig.transcripts = [.success(" What's the weather? ")]
        rig.flow.talk()
        #expect(rig.listening == [true])
        #expect(rig.reveals == 0)               // the button is on the island: there is nothing to reveal
        await rig.settle()
        #expect(rig.opens == 1)

        rig.quiet(0.3)
        rig.speech(1.5)
        #expect(rig.sent.isEmpty)
        #expect(rig.levels.last == 1)
        rig.quiet(1.1)
        await rig.settle()

        #expect(rig.sent == ["What's the weather?"])
        #expect(rig.heard.isEmpty)              // the chat shows what it accepts by itself
        #expect(rig.listening == [true, false])
        #expect(rig.levels.last == 0)
        #expect(!rig.micIsOpen)
        #expect(rig.notices.isEmpty)
    }

    @Test func aSecondClickSendsAtOnce() async {
        let rig = VoiceRig()
        rig.transcripts = [.success("Hello")]
        rig.flow.talk()
        await rig.settle()
        rig.quiet(0.3)
        rig.speech(0.5)
        rig.flow.talk()
        await rig.settle()
        #expect(rig.sent == ["Hello"])
        #expect(rig.listening == [true, false])
        #expect(rig.opens == 1)
    }

    @Test func theWordsShowWhileTheyAreBeingSaid() async {
        let rig = VoiceRig()
        rig.transcripts = [.success("What is on port 3000?")]
        rig.flow.talk()
        await rig.settle()
        rig.quiet(0.3)
        rig.speech(0.5)
        rig.partial?("What is")
        rig.partial?("What is on port")
        #expect(rig.heard == ["What is", "What is on port"])
        rig.quiet(1.1)
        rig.partial?("late")   // the recording is over: nothing more is shown from it
        await rig.settle()
        #expect(rig.heard == ["What is", "What is on port"])
        #expect(rig.sent == ["What is on port 3000?"])
    }

    @Test func aReplyStillArrivingIsNotWipedOffTheScreen() async {
        // `chatHeard` clears the reply. A question asked into a busy chat will not be taken, or is a yes for his hands.
        let rig = VoiceRig()
        rig.chatBusy = true
        rig.flow.talk()
        await rig.settle()
        rig.speech(0.5)
        rig.partial?("And another")
        #expect(rig.heard.isEmpty)
    }

    // MARK: Talking softly, or too soon

    @Test func aQuestionTheRecogniserHeardIsNotThrownAwayBecauseItWasQuiet() async {
        let rig = VoiceRig()
        rig.transcripts = [.success("What time is it?")]
        rig.flow.talk()
        await rig.settle()
        rig.frames(5, rms: 0.002)
        rig.frames(30, rms: 0.011)              // two seconds of soft speech, just under the floor
        rig.partial?("What time is it")         // the recogniser has the words
        rig.frames(70, rms: 0.002)
        await rig.settle()
        #expect(rig.sent == ["What time is it?"])
        #expect((rig.sessions.first?.frames ?? .max) < 5 + 30 + 35)   // two seconds after the last word, not at the six-second mark
    }

    @Test func aSoftVoiceIsHeardOutHoweverLongItTalks() async {
        let rig = VoiceRig()
        rig.transcripts = [.success("one two three four five six seven eight")]
        rig.flow.talk()
        await rig.settle()
        for count in 1...8 {                    // twelve seconds, a word every second and a half
            rig.frames(23, rms: 0.011)
            rig.partial?(["one", "two", "three", "four", "five", "six", "seven", "eight"].prefix(count).joined(separator: " "))
        }
        #expect(rig.listening == [true])
        rig.partial?("One, two, three, four, five, six, seven, eight.")   // the same words, dressed up: nobody is talking
        rig.frames(20, rms: 0.002)
        rig.partial?("One, two, three, four, five, six, seven, eight.")
        rig.frames(12, rms: 0.002)
        await rig.settle()
        #expect(rig.listening == [true, false])
        #expect(rig.sent.count == 1)
    }

    @Test func aQuestionBegunBeforeTheMicrophoneOpenedIsNotLost() async {
        let rig = VoiceRig()
        rig.transcripts = [.success("Open Safari and go to the news.")]
        rig.flow.talk()
        await rig.settle()
        // Two seconds of running speech from the very first frame: syllables and the dips between them.
        let syllables = [0.20, 0.12, 0.24, 0.15, 0.09, 0.21, 0.17, 0.10, 0.23, 0.14]
        for index in 0..<31 { rig.frames(1, rms: syllables[index % syllables.count]) }
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sent == ["Open Safari and go to the news."])
    }

    @Test func aQuestionGoesOnWithTheNextMicrophone() async {
        // A headset switches to call mode as soon as its microphone opens, in the middle of the first words.
        let rig = VoiceRig()
        rig.transcripts = [.success("What is the weather in Paris?"), .success("in Paris?")]
        rig.flow.talk()
        await rig.settle()
        rig.quiet(2)
        rig.speech(1)
        rig.micIsOpen = false
        rig.flow.micLost()
        await rig.settle()
        #expect(rig.listening == [true])
        rig.speech(1)
        rig.frames(17, rms: 0.03)               // and the next one stands in a louder place
        await rig.settle()
        #expect(rig.sent == ["What is the weather in Paris?"])
        #expect(rig.sessions.count == 1)
        #expect(rig.listening == [true, false])
    }

    @Test func aWordBegunAsHeGivesUpIsHeardOut() async {
        let rig = VoiceRig()
        rig.transcripts = [.success("Never mind, open Safari")]
        rig.flow.talk()
        await rig.settle()
        rig.frames(92, rms: 0.002)              // 5.9 s of thinking about it
        rig.speech(1)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sent == ["Never mind, open Safari"])
    }

    @Test func theWordsOfACancelledQuestionAreNotTheNextOnes() async {
        let rig = VoiceRig()
        rig.flow.talk()
        await rig.settle()
        rig.speech(0.5)
        let late = rig.partial
        rig.flow.cancel()
        rig.flow.talk()
        await rig.settle()
        rig.quiet(0.3)
        late?("the old question")               // still on its way from the recogniser
        #expect(rig.heard.isEmpty)
        rig.quiet(6)                            // and nobody has said a word to the new one
        await rig.settle()
        #expect(rig.sent.isEmpty)
        #expect(rig.sessions.last?.cancelled == true)
        #expect(rig.notices.isEmpty)
    }

    @Test func sixSecondsWithoutAWordEndItWithoutOne() async {
        let rig = VoiceRig()
        rig.flow.talk()
        await rig.settle()
        rig.quiet(6.1)
        await rig.settle()
        #expect(rig.listening == [true, false])
        #expect(rig.sent.isEmpty)
        #expect(rig.notices.isEmpty)
        #expect(rig.sessions.first?.cancelled == true)
        #expect(!rig.micIsOpen)
    }

    @Test(arguments: ["", "  ", "[BLANK_AUDIO]", "(music)", "Hmm."])
    func nothingIntelligibleSaysSo(_ transcript: String) async {
        // Unlike the reference, a question goes through the noise filter too.
        let rig = VoiceRig()
        rig.transcripts = [.success(transcript)]
        rig.flow.talk()
        await rig.settle()
        await rig.utter()
        #expect(rig.sent.isEmpty)
        #expect(rig.notices == [didNotCatch])
    }

    @Test func thankingHimIsNotNoise() async {
        // Asked for on purpose, so not a passing remark: only hands-free lets "thank you" go by.
        let rig = VoiceRig()
        rig.transcripts = [.success("Thank you.")]
        rig.flow.talk()
        await rig.settle()
        await rig.utter()
        #expect(rig.sent == ["Thank you."])
        #expect(rig.notices.isEmpty)
    }

    @Test func aQuestionInRussianIsAQuestion() async {
        let rig = VoiceRig()
        rig.transcripts = [.success("Привет, как дела?")]
        rig.flow.talk()
        await rig.settle()
        await rig.utter()
        #expect(rig.sent == ["Привет, как дела?"])
    }

    @Test func aTranscriptionProblemIsToldInItsOwnWords() async {
        let rig = VoiceRig()
        rig.transcripts = [.failure(.languageUnavailable("ru-RU"))]
        rig.flow.talk()
        await rig.settle()
        await rig.utter()
        #expect(rig.sent.isEmpty)
        #expect(rig.notices == [VoiceProblem.languageUnavailable("ru-RU").notice])
    }

    @Test func withoutPermissionNothingOpensAndTheIslandSaysWhatToAllow() async {
        let rig = VoiceRig()
        rig.problems = [.microphone]
        rig.flow.talk()
        await rig.settle()
        #expect(rig.opens == 0)
        #expect(rig.listening.isEmpty)
        #expect(rig.notices == [VoiceProblem.microphone.notice])
    }

    @Test func aMicrophoneThatWillNotOpenEndsTheQuestion() async {
        let rig = VoiceRig()
        rig.micProblem = .noMicrophone
        rig.flow.talk()
        await rig.settle()
        #expect(rig.listening == [true, false])
        #expect(rig.notices == [VoiceProblem.noMicrophone.notice])
        rig.speech(1)   // nothing is recording
        #expect(rig.sessions.isEmpty)
    }

    @Test func aBusyChatSaysItIsStillThinking() async {
        let rig = VoiceRig()
        rig.transcripts = [.success("And another thing")]
        rig.chatBusy = true
        rig.flow.talk()
        await rig.settle()
        await rig.utter()
        #expect(rig.sent.isEmpty)
        #expect(rig.heard.isEmpty)
        #expect(rig.notices == ["Still thinking about the last one…"])
    }

    @Test func aStopWhileTheMicrophoneIsOpeningIsHonouredWhenItOpens() async {
        let rig = VoiceRig()
        rig.slowMic = true
        rig.flow.talk()
        await Task.yield()
        #expect(rig.listening == [true])
        rig.flow.talk()   // changed their mind before it was even open
        #expect(rig.listening == [true, false])
        await rig.finishOpening()
        #expect(rig.opens == 1)
        #expect(rig.closes == 1)
        #expect(!rig.micIsOpen)
        rig.speech(1)
        await rig.settle()
        #expect(rig.sessions.isEmpty)
        #expect(rig.sent.isEmpty)
        #expect(rig.notices.isEmpty)
    }

    @Test func tuckingTheChatAwayStopsListeningAndTalking() async {
        let rig = VoiceRig()
        rig.flow.talk()
        await rig.settle()
        rig.quiet(0.3)
        rig.speech(0.5)
        let stopsBefore = rig.stops
        rig.flow.cancel()
        await rig.settle()
        #expect(rig.listening == [true, false])
        #expect(rig.sessions.first?.cancelled == true)
        #expect(rig.stops == stopsBefore + 1)
        #expect(rig.sent.isEmpty)
        #expect(!rig.micIsOpen)
    }

    @Test func aQuestionCancelledWhileItIsBeingTranscribedIsNotSent() async {
        let rig = VoiceRig()
        rig.slowTranscripts = true
        rig.transcripts = [.success("Never mind this")]
        rig.flow.talk()
        await rig.settle()
        rig.quiet(0.3)
        rig.speech(1)
        rig.quiet(1.1)
        await Task.yield()
        rig.flow.talk()     // a click with nothing recording and a transcript on its way: not a new question
        #expect(rig.listening == [true, false])
        rig.flow.cancel()
        #expect(rig.sessions.first?.cancelled == true)   // the recogniser is told to stop reading

        rig.slowTranscripts = false
        rig.transcripts = [.success("A new one")]
        rig.flow.talk()     // the button is free at once, however long the recogniser takes to let go
        #expect(rig.listening == [true, false, true])
        await rig.untilMicOpens()
        rig.sessions.first?.deliver()
        await rig.utter()
        #expect(rig.sent == ["A new one"])
        #expect(rig.notices.isEmpty)
    }

    @Test func aLongTranscriptIsCutToWhatTheChatTakes() async {
        let rig = VoiceRig()
        rig.transcripts = [.success(String(repeating: "я", count: 5000))]
        rig.flow.talk()
        await rig.settle()
        await rig.utter()
        #expect(rig.sent.first?.count == 4000)
    }
}
