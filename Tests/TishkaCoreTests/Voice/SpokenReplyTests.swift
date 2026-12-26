import Foundation
import Testing
@testable import TishkaCore

/// Replies read out loud, and the conversation that follows from them.
@MainActor @Suite struct SpokenReplyTests {
    @Test func aSpokenReplyIsReadSentenceBySentenceAndThenItIsTheUsersTurn() async {
        let rig = await VoiceRig.asked("Is it sunny?")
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
        await rig.talk()
        await rig.utter()
        rig.reply("Sure. It is sunny today.")
        rig.flow.speechEnded()
        await rig.settle()
        #expect(rig.said.isEmpty)
        #expect(rig.speaking.isEmpty)
        #expect(rig.listening == [true, false])
        #expect(rig.opens == 1)
    }

    @Test func theIslandHearsOnceThatHeBeganAndOnceThatHeIsDone() async {
        let rig = await VoiceRig.asked()
        rig.reply("Once upon a time. ", end: false)
        #expect(rig.speaking == [true])
        rig.flow.speechEnded()                      // the rest is still being written: he has not finished
        rig.advance(20)
        rig.reply("There was a house spirit. ", end: false)
        rig.reply("The end.")
        #expect(rig.speaking == [true])
        rig.flow.speechEnded()
        #expect(rig.speaking == [true, false])
        rig.flow.speechEnded()                      // said twice, or late
        rig.advance(600)
        #expect(rig.speaking == [true, false])
    }

    @Test func anUtteranceReadLateDoesNotHideThatHeIsStillTalking() async {
        let rig = await VoiceRig.listening()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("Tidy my desktop"), .success("and what time is it?")]
        rig.slowTranscripts = true
        for _ in 0..<2 {                            // one after the other, and the second takes long to read
            rig.speech(1)
            rig.quiet(1.1)
        }
        rig.sessions.first?.deliver()
        for _ in 0..<100 where rig.sent.isEmpty { await Task.yield() }
        rig.reply("Done. ")
        rig.sessions.last?.deliver()
        await rig.settle()
        #expect(rig.sent == ["Tidy my desktop", "and what time is it?"])
        #expect(rig.speaking == [true])
        rig.flow.speechEnded()
        #expect(rig.speaking == [true, false])
        rig.reply("It is noon. ")
        #expect(rig.speaking == [true, false, true])
    }

    /// He does not talk into what is being said by the time a sentence has become text.
    @Test(arguments: [false, true])
    func theAnswerToASentenceReadLateIsNotSpokenIntoTheNext(dictated: Bool) async {
        let rig = await VoiceRig.listening()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("What time is it?")]
        rig.slowTranscripts = true
        rig.speech(1)
        rig.quiet(1.1)
        if dictated { await rig.press() } else { rig.flow.talk() }
        rig.speech(0.5)
        rig.sessions.first?.deliver()
        for _ in 0..<100 where rig.sent.isEmpty { await Task.yield() }
        rig.reply("It is noon. ")
        #expect(rig.sent == ["What time is it?"])
        #expect(rig.said.isEmpty)
        #expect(rig.sessions.last?.cancelled == false)
        rig.flow.leave()
        await rig.settle()
    }

    @Test func aTelevisionDoesNotKeepTheConversationGoing() async {
        // Too soft to stand out from the room, but the recogniser reads it: he would ask and answer all night.
        let rig = await VoiceRig.asked("What is new?", "and now the weather", "and now the sport")
        rig.reply("Nothing much.")
        for _ in 0..<2 {
            rig.flow.speechEnded()
            await rig.settle()
            rig.frames(20, rms: 0.009)
            rig.partial?("and now the news")
            rig.quiet(2.1)
            await rig.settle()
            rig.reply("How interesting.")
        }
        #expect(rig.sent == ["What is new?", "and now the weather"])
        #expect(rig.listening == [true, false, true, false])
        #expect(!rig.micIsOpen)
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
        let rig = await VoiceRig.asked()
        rig.reply(sentence)
        let once = rig.scheduled?.timeIntervalSince(rig.now) ?? 0
        #expect(once > seconds * 1.5)
        #expect(once < 60)
        // Every piece gives him more time for itself.
        let twice = await VoiceRig.asked()
        twice.reply(sentence + "\n", end: false)
        twice.reply(sentence + "\n", end: false)
        #expect((twice.scheduled?.timeIntervalSince(twice.now) ?? 0) > seconds * 3)
    }

    @Test func handsFreeHearsAgainEvenIfTheSynthesiserNeverReportsTheEnd() async {
        let rig = await VoiceRig.listening()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("What time is it?"), .success("Are you there?")]
        await rig.utter()
        rig.reply("It is noon. ")
        #expect(rig.said == ["It is noon."])
        let bound = rig.scheduled?.timeIntervalSince(rig.now) ?? 0, stops = rig.stops
        rig.advance(bound - 0.1)
        #expect(rig.speaking == [true])
        rig.advance(0.2)
        #expect(rig.speaking == [true, false])
        #expect(rig.stops == stops + 1)             // should he be talking after all, he does not talk into the microphone
        await rig.utter()
        #expect(rig.sent == ["What time is it?", "Are you there?"])
    }

    @Test func aReplyWithNothingToReadDoesNotOpenTheMicrophoneAgain() async {
        // The turn failed, or answered with nothing: there was no spoken reply to follow up on.
        let rig = await VoiceRig.asked()
        rig.reply()
        await rig.settle()
        #expect(rig.said.isEmpty)
        #expect(rig.listening == [true, false])
        #expect(rig.opens == 1)
    }

    /// Notes is open, and everybody sees it: there is nothing to read out, and he listens again at once.
    @Test func whatIsDoneAndSeenIsNotReadOut() async {
        let rig = await VoiceRig.asked("Open Notes")
        rig.reply("")
        await rig.settle()
        #expect(rig.said.isEmpty && rig.speaking.isEmpty)
        #expect(rig.listening == [true, false, true] && rig.opens == 2)
    }

    @Test func heDoesNotListenAgainOnceTheChatIsTuckedAway() async {
        let rig = await VoiceRig.asked()
        rig.reply("Yes.")
        rig.chatOpen = false
        rig.flow.speechEnded()
        await rig.settle()
        #expect(rig.listening == [true, false])
    }

    @Test func talkingOverHimInterruptsHim() async {
        let rig = await VoiceRig.asked("Tell me a story", "Stop")
        rig.reply("Once upon a time. There was", end: false)
        #expect(rig.said == ["Once upon a time."])

        let stopsBefore = rig.stops
        rig.flow.talk()
        #expect(rig.stops == stopsBefore + 1)
        #expect(rig.speaking == [true, false])
        rig.reply(" a little house spirit. The end.")   // the rest of that reply stays unspoken
        rig.flow.speechEnded()
        #expect(rig.said == ["Once upon a time."])
        #expect(rig.speaking == [true, false])
        #expect(rig.listening == [true, false, true])
    }

    @Test func whatIsLeftOfAnEarlierReplyIsNotReadIntoTheNext() async {
        let rig = await VoiceRig.asked("Tell me a story", "What time is it?")
        rig.reply("Once upon a time. ", end: false)
        await rig.talk()                                            // talked over, with a new question
        rig.chatBusy = false                                        // a turn that was stopped gives way at once, and unwinds later
        await rig.utter()
        #expect(rig.sent.count == 2)
        rig.reply("There was a house spirit. ", turn: 0)            // the chat was not done with the first one
        rig.reply("Half past nine.")
        #expect(rig.said == ["Once upon a time.", "Half past nine."])
    }
}
