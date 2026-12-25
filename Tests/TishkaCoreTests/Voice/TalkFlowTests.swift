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
        await rig.talk()
        rig.quiet(0.3)
        rig.speech(0.5)
        await rig.talk()
        #expect(rig.sent == ["Hello"])
        #expect(rig.listening == [true, false])
        #expect(rig.opens == 1)
    }

    @Test func theWordsShowWhileTheyAreBeingSaid() async {
        let rig = VoiceRig()
        rig.transcripts = [.success("What is on port 3000?")]
        await rig.talk()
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

    // MARK: Talking softly, or too soon

    @Test func aQuestionTheRecogniserHeardIsNotThrownAwayBecauseItWasQuiet() async {
        let rig = VoiceRig()
        rig.transcripts = [.success("What time is it?")]
        await rig.talk()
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
        let words = "one two three four five six seven eight"
        rig.transcripts = [.success(words)]
        await rig.talk()
        for count in 1...8 {                    // twelve seconds, a word every second and a half
            rig.frames(23, rms: 0.011)
            rig.partial?(words.split(separator: " ").prefix(count).joined(separator: " "))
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
        await rig.talk()
        for rms in EndpointerTests.spoken[0] { rig.frames(1, rms: rms) }   // from the very first frame
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sent == ["Open Safari and go to the news."])
    }

    @Test func aQuestionGoesOnWithTheNextMicrophone() async {
        // A headset switches to call mode as soon as its microphone opens, in the middle of the first words.
        let rig = VoiceRig()
        rig.transcripts = [.success("What is the weather in Paris?"), .success("in Paris?")]
        await rig.talk()
        rig.quiet(2)
        rig.speech(1)
        await rig.loseMic()
        #expect(rig.listening == [true])
        rig.frames(15, rms: 0.2)
        rig.frames(17, rms: 0.03)               // and the next one stands in a louder place
        await rig.settle()
        #expect(rig.sent == ["What is the weather in Paris?"])
        #expect(rig.sessions.count == 1)
        #expect(rig.listening == [true, false])
    }

    @Test func theWordsOfACancelledQuestionAreNotTheNextOnes() async {
        let rig = VoiceRig()
        await rig.talk()
        rig.speech(0.5)
        let late = rig.partial
        rig.flow.cancel()
        await rig.talk()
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
        await rig.talk()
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
        await rig.talk()
        await rig.utter()
        #expect(rig.sent.isEmpty)
        #expect(rig.notices == [didNotCatch])
    }

    @Test func thankingHimIsNotNoise() async {
        // Asked for on purpose, so not a passing remark: only hands-free lets "thank you" go by.
        let rig = VoiceRig()
        rig.transcripts = [.success("Thank you.")]
        await rig.talk()
        await rig.utter()
        #expect(rig.sent == ["Thank you."])
        #expect(rig.notices.isEmpty)
    }

    @Test func aQuestionInRussianIsAQuestion() async {
        let rig = VoiceRig()
        rig.transcripts = [.success("Привет, как дела?")]
        await rig.talk()
        await rig.utter()
        #expect(rig.sent == ["Привет, как дела?"])
    }

    @Test func aTranscriptionProblemIsToldInItsOwnWords() async {
        let rig = VoiceRig()
        rig.transcripts = [.failure(.languageUnavailable("ru-RU"))]
        await rig.talk()
        await rig.utter()
        #expect(rig.sent.isEmpty)
        #expect(rig.notices == [VoiceProblem.languageUnavailable("ru-RU").notice])
    }

    @Test func withoutPermissionNothingOpensAndTheIslandSaysWhatToAllow() async {
        let rig = VoiceRig()
        rig.problems = [.microphone]
        await rig.talk()
        #expect(rig.opens == 0)
        #expect(rig.listening.isEmpty)
        #expect(rig.notices == [VoiceProblem.microphone.notice])
    }

    @Test func aMicrophoneThatWillNotOpenEndsTheQuestion() async {
        let rig = VoiceRig()
        rig.micProblem = .noMicrophone
        await rig.talk()
        #expect(rig.listening == [true, false])
        #expect(rig.notices == [VoiceProblem.noMicrophone.notice])
        rig.speech(1)   // nothing is recording
        #expect(rig.sessions.isEmpty)
    }

    @Test func aBusyChatSaysItIsStillThinking() async {
        let rig = VoiceRig()
        rig.transcripts = [.success("And another thing")]
        rig.chatBusy = true
        await rig.talk()
        rig.speech(0.5)
        rig.partial?("And another")
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sent.isEmpty)
        #expect(rig.heard.isEmpty)              // that would wipe the reply still arriving off the screen
        #expect(rig.notices == ["Still thinking about the last one…"])
    }

    /// A click on the microphone while his hands are at work: the words show as they are said, go to them, and the
    /// answer is still read out loud.
    @Test func aQuestionAskedWhileHisHandsWorkIsForThem() async {
        let rig = await VoiceRig.asked("Open the mail", "no, the calendar")
        rig.working = true
        await rig.talk()
        rig.speech(0.5)
        rig.partial?("no, the")
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.heard == ["no, the"] && rig.interjected == ["no, the calendar"])
        #expect(rig.sent == ["Open the mail"] && rig.notices.isEmpty)
        rig.working = false
        rig.reply("Your calendar is open.")
        #expect(rig.said == ["Your calendar is open."])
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
        await rig.talk()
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
        await rig.talk()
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
        await rig.talk()
        await rig.utter()
        #expect(rig.sent.first?.count == 4000)
    }
}
