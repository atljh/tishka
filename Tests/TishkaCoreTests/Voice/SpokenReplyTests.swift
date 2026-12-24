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

        rig.flow.speechEnded()
        await rig.settle()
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
        #expect(rig.listening == [true, false])
        #expect(rig.opens == 1)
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
