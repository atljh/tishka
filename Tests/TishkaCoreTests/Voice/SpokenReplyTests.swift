import Foundation
import Testing
@testable import TishkaCore

/// Replies read out loud, and the conversation that follows from them.
@MainActor @Suite struct SpokenReplyTests {
    @Test func aSpokenReplyIsReadSentenceBySentenceAndThenItIsTheUsersTurn() async {
        let rig = VoiceRig()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("Is it sunny?")]
        rig.flow.talk()
        await rig.settle()
        await rig.utter()
        #expect(rig.sent == ["Is it sunny?"])

        rig.reply("Sure. It is sun", end: false)
        #expect(rig.said == ["Sure."])
        rig.reply("ny today. Anything", " else?")
        #expect(rig.said == ["Sure.", "It is sunny today.", "Anything else?"])
        #expect(rig.listening == [true, false])   // not while he talks
        #expect(rig.speaking == [true])

        rig.flow.speechEnded()
        await rig.settle()
        #expect(rig.speaking == [true, false])
        #expect(rig.listening == [true, false, true])
        #expect(rig.opens == 2)

        // Staying quiet ends the conversation.
        rig.quiet(6.1)
        await rig.settle()
        #expect(rig.listening == [true, false, true, false])
        rig.flow.speechEnded()
        #expect(rig.listening.count == 4)
    }

    @Test func withSpokenRepliesOffNothingIsReadAndNothingListensAgain() async {
        let rig = VoiceRig()
        rig.transcripts = [.success("Is it sunny?")]
        rig.flow.talk()
        await rig.settle()
        await rig.utter()
        rig.reply("Sure. It is sunny today.")
        rig.flow.speechEnded()
        await rig.settle()
        #expect(rig.said.isEmpty)
        #expect(rig.speaking.isEmpty)
        #expect(rig.listening == [true, false])
        #expect(rig.opens == 1)
    }

    /// A rig that has asked one question and gets its reply read out loud.
    private func answered() async -> VoiceRig {
        let rig = VoiceRig()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("Tell me a story"), .success("Are you there?")]
        rig.flow.talk()
        await rig.settle()
        await rig.utter()
        return rig
    }

    @Test func theIslandHearsOnceThatHeBeganAndOnceThatHeIsDone() async {
        let rig = await answered()
        rig.reply("Once upon a time. ", end: false)
        #expect(rig.speaking == [true])
        rig.flow.speechEnded()                      // the rest is still being written: he has not finished
        rig.advance(20)
        #expect(rig.speaking == [true])
        rig.reply("There was a house spirit. ", end: false)
        rig.reply("The end.")
        #expect(rig.speaking == [true])
        rig.flow.speechEnded()
        #expect(rig.speaking == [true, false])
        rig.flow.speechEnded()                      // said twice, or late
        rig.advance(600)
        #expect(rig.speaking == [true, false])
    }

    @Test func stoppedInTheMiddleHeIsDoneAtOnce() async {
        let rig = await answered()
        rig.reply("Once upon a time. There was", end: false)
        rig.flow.silence()
        #expect(rig.speaking == [true, false])
        rig.reply(" a house spirit. The end.")
        rig.flow.speechEnded()
        #expect(rig.speaking == [true, false])
    }

    @Test func anUtteranceReadLateDoesNotHideThatHeIsStillTalking() async {
        let rig = VoiceRig()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("Tidy my desktop"), .success("and what time is it?")]
        rig.flow.toggleHandsFree()
        await rig.settle()
        await rig.utter()
        rig.ask()
        rig.slowTranscripts = true
        rig.quiet(0.3)
        rig.speech(1)                               // while his hands ask, but no answer to them
        rig.quiet(1.1)
        rig.asked()
        rig.reply("Done. ")
        #expect(rig.speaking == [true])
        rig.sessions.last?.deliver()                   // it has become text only now
        await rig.settle()
        #expect(rig.sent == ["Tidy my desktop", "and what time is it?"])
        #expect(rig.speaking == [true])
        rig.flow.speechEnded()
        #expect(rig.speaking == [true, false])
        rig.reply("It is noon. ")
        #expect(rig.speaking == [true, false, true])
    }

    @Test func ifTheSynthesiserNeverReportsTheEndTheClockDoes() async {
        let rig = await answered()
        rig.reply("Once upon a time there was a house spirit.")
        let bound = rig.scheduled?.timeIntervalSince(rig.now) ?? 0
        let stops = rig.stops
        rig.advance(bound - 0.1)
        #expect(rig.speaking == [true])
        rig.advance(0.2)
        #expect(rig.speaking == [true, false])
        #expect(rig.stops == stops + 1)             // should he be talking after all, he does not talk into the microphone
        await rig.settle()
        #expect(rig.listening == [true, false, true])   // the conversation goes on
    }

    /// How long the system's voices take to say these, measured. Whatever is no letter is read out in words.
    @Test(arguments: [
        ("It is noon.", 0.8), ("Жил-был домовой, который присматривал за всем на этом компьютере.", 4.3),
        ("今天天气很好，我们去公园吧。", 3.3), ("США, СССР, ФБР, ЦРУ, МГУ, HTTP, CPU, GPU.", 7.2),
        ("777777777777", 8.7), ("111111102, 222222204, 333333306, 777777777.", 18.0), ("777 777 777, 888 888 888, 999 999 999", 16.5),
        ("$1,777,777.77 + 77% = €3,777,777.77 / 77 km²", 15.6), ("https://www.example.com/a/b?c=d&e=f#77", 11.7),
        ("17:37, 07.12.1977, +7 777 777-77-77", 12.8),
    ])
    func heIsNeverCutOffInTheMiddle(sentence: String, seconds: Double) async {
        let rig = await answered()
        rig.reply(sentence)
        let once = rig.scheduled?.timeIntervalSince(rig.now) ?? 0
        #expect(once > seconds * 1.5)
        #expect(once < 60)
        // Every piece gives him more time for itself.
        let twice = await answered()
        twice.reply(sentence + "\n", end: false)
        twice.reply(sentence + "\n", end: false)
        #expect((twice.scheduled?.timeIntervalSince(twice.now) ?? 0) > seconds * 3)
    }

    @Test func handsFreeHearsAgainEvenIfTheSynthesiserNeverReportsTheEnd() async {
        let rig = VoiceRig()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("What time is it?"), .success("Are you there?")]
        rig.flow.toggleHandsFree()
        await rig.settle()
        await rig.utter()
        rig.reply("It is noon. ")
        #expect(rig.said == ["It is noon."])
        rig.advance(10)
        await rig.utter()
        #expect(rig.sent == ["What time is it?", "Are you there?"])
    }

    @Test func aReplyWithNothingToReadDoesNotOpenTheMicrophoneAgain() async {
        // The turn failed, or answered with nothing: there was no spoken reply to follow up on.
        let rig = VoiceRig()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("Is it sunny?")]
        rig.flow.talk()
        await rig.settle()
        await rig.utter()
        rig.reply()
        await rig.settle()
        #expect(rig.said.isEmpty)
        #expect(rig.listening == [true, false])
        #expect(rig.opens == 1)
    }

    @Test func heDoesNotListenAgainOnceTheChatIsTuckedAway() async {
        let rig = VoiceRig()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("Is it sunny?")]
        rig.flow.talk()
        await rig.settle()
        await rig.utter()
        rig.reply("Yes.")
        rig.chatOpen = false
        rig.flow.speechEnded()
        await rig.settle()
        #expect(rig.listening == [true, false])
    }

    @Test func talkingOverHimInterruptsHim() async {
        let rig = VoiceRig()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("Tell me a story"), .success("Stop")]
        rig.flow.talk()
        await rig.settle()
        await rig.utter()
        rig.reply("Once upon a time. There was", end: false)
        #expect(rig.said == ["Once upon a time."])

        let stopsBefore = rig.stops
        rig.flow.talk()
        #expect(rig.stops == stopsBefore + 1)
        rig.reply(" a little house spirit. The end.")   // the rest of that reply stays unspoken
        #expect(rig.said == ["Once upon a time."])
        #expect(rig.listening == [true, false, true])
    }

    @Test func whatIsLeftOfAnEarlierReplyIsNotReadIntoTheNext() async {
        let rig = VoiceRig()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("Tell me a story"), .success("What time is it?")]
        rig.flow.talk()
        await rig.settle()
        await rig.utter()
        rig.reply("Once upon a time. ", end: false)
        rig.flow.talk()                                             // talked over, with a new question
        await rig.settle()
        await rig.utter()
        #expect(rig.sent.count == 2)
        rig.reply("There was a house spirit. ", turn: 0)            // the chat was not done with the first one
        rig.reply("Half past nine.")
        #expect(rig.said == ["Once upon a time.", "Half past nine."])
    }
}
