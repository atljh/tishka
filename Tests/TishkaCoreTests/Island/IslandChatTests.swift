import Foundation
import Testing
@testable import TishkaCore

/// docs/DESIGN.md, "Reveal, tiles, chat": the chat's coming and going.
@Suite @MainActor
struct IslandChatTests {
    private static let openOrClosed: (IslandSnapshot) -> String = { $0.chat == nil ? "closed" : "open" }

    /// A chat opened by a click on the bar, with one question asked and answered by second 2.
    private func answered() -> IslandRig {
        let rig = IslandRig()
        rig.watch = Self.openOrClosed
        rig.handle(.tapBar)
        rig.handle(.typing(true))
        rig.handle(.sendChat("  What's next?  "))
        rig.to(1)
        rig.act { $0.chatReplyBegan() }
        rig.act { $0.chatReply(appending: "Standup "); $0.chatReply(appending: "in 5 minutes.") }
        rig.to(2)
        rig.act { $0.chatReplyEnded() }
        return rig
    }

    @Test func aClickOnTheBarOpensTheChatToTypeAndAnotherTucksItAway() {
        let rig = IslandRig()
        rig.handle(.tapBar)
        var expected = ChatSnapshot()
        expected.typing = true
        #expect(rig.snapshot.chat == expected)
        #expect(rig.snapshot.isOpen)
        #expect(rig.take() == [])

        rig.rest()
        #expect(rig.snapshot.chat != nil, "nothing folds a chat that is waiting to be typed in")
        rig.handle(.tapBar)
        #expect(rig.snapshot.chat == nil)
        #expect(rig.take() == [.cancelVoice])
    }

    @Test func aReplyFoldsHalfAMinuteAfterItEnded() {
        let rig = answered()
        var expected = ChatSnapshot()
        expected.heard = "What's next?"
        expected.reply = "Standup in 5 minutes."
        expected.typing = true
        #expect(rig.snapshot.chat == expected)
        #expect(rig.take() == [.sendChat("What's next?")], "trimmed, sent once, and no chime for his own reply")

        rig.to(40)
        #expect(rig.diary == ["0.0 closed", "0.0 open", "32.0 closed"])
        #expect(rig.take() == [])
    }

    @Test func aNewQuestionClearsTheLastAnswer() {
        let rig = answered()
        rig.to(10)
        rig.handle(.sendChat("And after that?"))
        var expected = ChatSnapshot()
        expected.heard = "And after that?"
        expected.typing = true
        #expect(rig.snapshot.chat == expected)
    }

    @Test func anAnswerWithNothingInItFoldsLikeANotice() {
        let rig = IslandRig()
        rig.watch = Self.openOrClosed
        rig.act { $0.chatHeard("What's next?"); $0.chatReplyBegan() }
        rig.to(3)
        rig.act { $0.chatReplyEnded() }
        rig.rest()
        #expect(rig.diary == ["0.0 closed", "0.0 open", "7.0 closed"])
    }

    @Test func theMicButtonInAChatOpenedToTypeLeavesItOpen() {
        let rig = IslandRig()
        rig.handle(.tapBar)
        rig.handle(.talk)
        rig.act { $0.chatListening(true) }
        rig.to(3)
        rig.act { $0.chatListening(false) }
        rig.rest()
        #expect(rig.snapshot.chat?.typing == true, "there is a text field to come back to")
        #expect(rig.take() == [.talk])
    }

    @Test func aReplyStaysWhileThePointerIsOnTheIsland() {
        let rig = answered()
        rig.to(10)
        rig.handle(.hover(true))
        rig.to(50)
        rig.handle(.hover(false))
        rig.to(60)
        #expect(rig.diary == ["0.0 closed", "0.0 open", "50.4 closed"])
    }

    @Test func aReplyStaysWhileTheUserTypes() {
        let rig = answered()
        rig.to(10)
        rig.handle(.typing(true))
        rig.to(50)
        rig.handle(.typing(false))
        rig.to(60)
        #expect(rig.diary == ["0.0 closed", "0.0 open", "55.0 closed"], "an emptied field does not fold the chat under the user's fingers")
    }

    @Test func aNoticeFoldsAfterFourSeconds() {
        let rig = IslandRig()
        rig.watch = Self.openOrClosed
        rig.act { $0.chatNotice("I didn't catch that.") }
        #expect(rig.snapshot.chat?.notice == "I didn't catch that.")
        rig.rest()
        #expect(rig.diary == ["0.0 closed", "0.0 open", "4.0 closed"])
    }

    @Test func heMovesWhileHeTalksWithoutANoteForEveryWord() {
        let rig = IslandRig()
        rig.act { $0.chatReplyBegan() }
        for step in 1...25 {
            rig.to(Double(step) * 0.1)
            rig.act { $0.chatReply(appending: "word ") }
        }
        #expect(rig.island.stirredAt == IslandRig.start.addingTimeInterval(2), "once a second is enough to keep him going")
        #expect(rig.snapshot.mood == .working)
    }

    @Test func aReplyIsNeverEndless() {
        let rig = IslandRig()
        rig.act { $0.chatReplyBegan() }
        rig.act { $0.chatReply(appending: String(repeating: "a", count: 100_000)) }
        rig.act { $0.chatReply(appending: "and more") }
        #expect(rig.snapshot.chat?.reply.count == Island.ChatBox.maxReply)
    }

    @Test func aVoiceQuestionThatNobodyAskedFoldsByItself() {
        let rig = IslandRig()
        rig.watch = Self.openOrClosed
        rig.act { $0.openChat(typing: false); $0.chatListening(true) }
        #expect(rig.snapshot.chat?.listening == true)
        #expect(rig.snapshot.chat?.typing == false)
        #expect(rig.snapshot.mood == .listening)
        rig.to(30)
        #expect(rig.snapshot.chat != nil, "open for as long as he listens")
        rig.act { $0.chatListening(false) }
        rig.to(40)
        #expect(rig.diary == ["0.0 closed", "0.0 open", "34.0 closed"])
    }

    @Test func aVoiceQuestionThatWasAskedStaysForItsAnswer() {
        let rig = IslandRig()
        rig.watch = Self.openOrClosed
        rig.act { $0.openChat(typing: false); $0.chatListening(true) }
        rig.to(3)
        rig.act { $0.chatListening(false) }
        rig.to(5)
        rig.act { $0.chatHeard("What's the weather?") }
        rig.to(20)
        rig.act { $0.chatReplyBegan(); $0.chatReply(appending: "Sunny."); $0.chatReplyEnded() }
        rig.to(60)
        #expect(rig.diary == ["0.0 closed", "0.0 open", "50.0 closed"])
    }

    @Test func tuckingTheChatAwayStopsTheVoiceAndTheRestOfTheReplyIsDropped() {
        let rig = IslandRig()
        rig.handle(.tapBar)
        rig.act { $0.chatReplyBegan(); $0.chatReply(appending: "A long answer") }
        rig.handle(.closeChat)
        #expect(rig.take() == [.cancelVoice])
        #expect(rig.snapshot.chat == nil)

        let stirred = rig.island.stirredAt
        rig.to(5)
        rig.act { $0.chatReply(appending: " that goes on"); $0.chatReplyEnded() }
        #expect(rig.snapshot.chat == nil, "a reply does not open the chat again halfway")
        #expect(rig.island.stirredAt == stirred, "and he does not go on talking to nobody")
        rig.act { $0.closeChat() }
        #expect(rig.take() == [], "closed by a feature, there is no voice to cancel")
    }

    @Test func whatIsTypedIsTrimmedCappedAndNeverEmpty() {
        let rig = IslandRig()
        rig.handle(.sendChat("   \n "))
        #expect(rig.take() == [])
        #expect(rig.snapshot.chat == nil)

        rig.handle(.sendChat(String(repeating: "я", count: 5000)))
        guard case .sendChat(let sent)? = rig.take().first else {
            Issue.record("nothing was sent")
            return
        }
        #expect(sent.count == 4000)
        #expect(rig.snapshot.chat?.heard?.count == 240)
    }

    @Test func theRestGoesStraightToTheFeatures() {
        let rig = IslandRig()
        rig.handle(.talk)
        rig.handle(.stopHandsFree)
        rig.handle(.menu)
        rig.handle(.stopWork)
        #expect(rig.take() == [.talk, .stopHandsFree, .showMenu, .stopHands])
    }

    @Test func theMicrophoneTheMirrorAndTheLevel() {
        let rig = IslandRig()
        rig.watch = { $0.mirror ? "mirror" : "-" }
        rig.act { $0.setHandsFree(true) }
        #expect(rig.snapshot.handsFree)
        #expect(rig.snapshot.mic)
        rig.act { $0.setHandsFree(false) }
        #expect(!rig.snapshot.mic)

        rig.act { $0.cameraCheck(for: .nan); $0.cameraCheck(for: -1); $0.cameraCheck(for: 0) }
        #expect(!rig.snapshot.mirror, "no camera for a time that is none")
        rig.act { $0.cameraCheck() }
        rig.to(10)
        rig.act { $0.cameraCheck() }
        rig.to(20)
        rig.act { $0.cameraCheck(for: 100_000) }
        rig.to(200)
        #expect(rig.diary == ["0.0 -", "0.0 mirror", "15.0 -", "20.0 mirror", "80.0 -"], "the camera always goes off again")

        let shown = rig.snapshot
        rig.island.setLevel(0.4)
        #expect(rig.island.level == 0.4)
        rig.island.setLevel(7)
        #expect(rig.island.level == 1)
        rig.island.setLevel(.nan)
        #expect(rig.island.level == 0)
        #expect(rig.snapshot == shown, "the level is not part of the snapshot")
    }
}
