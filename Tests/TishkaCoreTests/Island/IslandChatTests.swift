import Foundation
import Testing
@testable import TishkaCore

/// docs/DESIGN.md, "Reveal, tiles, chat": the chat's coming and going.
@Suite @MainActor
struct IslandChatTests {
    /// A field that only stays, with nothing in it, counts as closed.
    private static let openOrClosed: (IslandSnapshot) -> String = {
        var empty = ChatSnapshot()
        empty.typing = true
        empty.stopped = $0.chat?.stopped == true
        return $0.chat == nil || $0.chat == empty ? "closed" : "open"
    }

    /// A chat opened by a click on the bar, with one question asked and answered by second 2.
    private func answered() -> IslandRig {
        let rig = IslandRig()
        rig.watch = Self.openOrClosed
        rig.handle(.tapBar)
        rig.handle(.typing(true))
        rig.handle(.sendChat("  What's next?  "))
        rig.act { $0.chatHeard("What's next?") }   // the brain has taken it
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
        #expect(rig.take() == [.session(true)])

        rig.rest()
        #expect(rig.snapshot.chat != nil, "nothing folds a chat that is waiting to be typed in")
        rig.handle(.tapBar)
        #expect(rig.snapshot.chat == nil)
        #expect(rig.take() == [.cancelVoice, .session(false)])
    }

    @Test func aReplyFoldsHalfAMinuteAfterItEnded() {
        let rig = answered()
        var expected = ChatSnapshot()
        expected.heard = "What's next?"
        expected.reply = "Standup in 5 minutes."
        expected.typing = true
        #expect(rig.snapshot.chat == expected)
        #expect(rig.take() == [.session(true), .sendChat("What's next?")], "trimmed, sent once, and no chime for his own reply")

        rig.to(40)
        #expect(rig.diary == ["0.0 closed", "0.0 open", "32.0 closed"])
        #expect(rig.take() == [])
    }

    // MARK: - It stays

    /// Opened to write in, it is there for the next thing until the user closes it.
    @Test func whatWasOpenedToWriteInStaysAsAnEmptyField() {
        let rig = answered()
        rig.rest()
        var empty = ChatSnapshot()
        empty.typing = true
        #expect(rig.snapshot.chat == empty)
        rig.act { $0.chatNotice("I didn't catch that.") }
        rig.rest()
        #expect(rig.snapshot.chat == empty)
        rig.take()
        rig.handle(.closeChat)
        #expect(rig.snapshot.chat == nil && rig.take() == [.cancelVoice, .session(false)])
        rig.act { $0.chatHeard("What's next?"); $0.chatReplyBegan(); $0.chatReply(appending: "Standup."); $0.chatReplyEnded() }
        rig.rest()
        #expect(rig.snapshot.chat == nil, "a question by voice alone keeps nothing open")
    }

    /// An arrow on the screen: he makes way for it and is there again, without taking the keyboard from the app in front.
    @Test func itComesBackAfterAnArrowWithoutTheKeyboard() {
        let rig = answered()
        rig.act { $0.setPointing(true) }
        #expect(rig.snapshot.chat == nil)
        rig.to(60)
        rig.take()
        rig.act { $0.setPointing(false) }
        #expect(rig.snapshot.chat?.typing == false)
        rig.rest()
        #expect(rig.snapshot.chat == ChatSnapshot() && rig.take() == [], "one session, all along")
        rig.handle(.tapBar)
        #expect(rig.snapshot.chat?.typing == true && rig.take() == [])
    }

    @Test func anEmptyFieldKeepsNoLineBack() {
        let rig = IslandRig()
        rig.act { $0.openChat(typing: true) }
        rig.post(IslandEvent(text: "Drink some water"))
        #expect(rig.snapshot.line?.text == "Drink some water")
        rig.handle(.typing(true))
        rig.post(IslandEvent(text: "Battery low"))
        #expect(rig.snapshot.line == nil, "not into what the user is writing")
    }

    /// Esc twice stops his hands, and the first of the two must not close the chat on the way.
    @Test func escClosesItButNotOverHisWork() {
        let rig = IslandRig()
        rig.act { $0.openChat(typing: true); $0.setWork(WorkStatus(doing: "Opening Notes", task: "a note", step: 1)) }
        rig.handle(.escape)
        #expect(rig.snapshot.chat != nil)
        rig.act { $0.setWork(nil) }
        rig.handle(.escape)
        #expect(rig.snapshot.chat == nil)
    }

    @Test func aNewQuestionClearsTheLastAnswerOnceTheBrainHasTakenIt() {
        let rig = answered()
        rig.to(10)
        rig.take()
        let shown = rig.snapshot.chat
        rig.handle(.sendChat("And after that?"))
        #expect(rig.take() == [.sendChat("And after that?")])
        #expect(rig.snapshot.chat == shown, "he may still refuse it: the echo is the brain's to give")

        rig.act { $0.chatHeard("And after that?") }
        var expected = ChatSnapshot()
        expected.heard = "And after that?"
        expected.typing = true
        #expect(rig.snapshot.chat == expected)
    }

    @Test func aMessageRefusedWhileAReplyStreamsLeavesItAlone() {
        let rig = IslandRig()
        rig.watch = Self.openOrClosed
        rig.handle(.tapBar)
        rig.act { $0.chatHeard("What's next?"); $0.chatReplyBegan(); $0.chatReply(appending: "Standup ") }
        rig.to(2)
        let shown = rig.snapshot
        rig.handle(.typing(true))
        rig.handle(.sendChat("And after that?"))
        rig.act { $0.chatNotice("Still thinking about the last one.") }
        #expect(rig.snapshot == shown, "the words of the reply stay where they are, and he goes on")

        rig.to(60)
        rig.act { $0.chatReply(appending: "in 5 minutes."); $0.chatReplyEnded() }
        #expect(rig.snapshot.chat?.heard == "What's next?")
        #expect(rig.snapshot.chat?.reply == "Standup in 5 minutes.")
        rig.rest()
        #expect(rig.diary == ["0.0 closed", "0.0 open", "90.0 closed"], "open while it streams, then its half minute")
    }

    /// The words show, because his hands may be at work for that very reply and then they are for them.
    @Test func whatIsSaidOverAReplyLeavesItAlone() {
        let rig = IslandRig()
        rig.act { $0.chatHeard("What's next?"); $0.chatReplyBegan(); $0.chatReply(appending: "Standup ") }
        rig.to(2)
        rig.act { $0.chatListening(true); $0.chatHeard("and"); $0.chatHeard("and after") }
        #expect(rig.snapshot.mood == .listening)
        rig.act { $0.chatListening(false); $0.chatNotice("I didn't catch that.") }
        rig.to(10)
        rig.act { $0.chatReply(appending: "in 5 minutes.") }
        var expected = ChatSnapshot()
        expected.heard = "and after"
        expected.reply = "Standup in 5 minutes."
        expected.replying = true
        #expect(rig.snapshot.chat == expected)
        #expect(rig.snapshot.mood == .working)

        rig.act { $0.chatReplyEnded(); $0.chatListening(true); $0.chatHeard("and after") }
        #expect(rig.snapshot.chat?.heard == "and after", "once it has ended, the words of the next question take its place")
        #expect(rig.snapshot.chat?.reply == "")
    }

    @Test func aNoticeBeforeTheFirstWordOfAReplyMakesWayForIt() {
        let rig = IslandRig()
        rig.act { $0.chatHeard("What's next?"); $0.chatReplyBegan(); $0.chatNotice("Still thinking about the last one.") }
        rig.to(20)
        var expected = ChatSnapshot()
        expected.heard = "What's next?"
        expected.notice = "Still thinking about the last one."
        expected.replying = true
        #expect(rig.snapshot.chat == expected, "nothing is said yet that it would hide, and he is still thinking")
        rig.act { $0.chatReply(appending: "Standup.") }
        expected.notice = nil
        expected.reply = "Standup."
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
        #expect(rig.take() == [.session(true), .talk])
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

    @Test func theChatStaysUntilHalfAMinuteAfterHisLastWord() {
        let rig = answered()   // the text ended at 2
        rig.act { $0.setSpeaking(true) }
        #expect(rig.snapshot.speaking)
        rig.to(100)
        #expect(rig.snapshot.chat?.reply == "Standup in 5 minutes.", "he is still reading it aloud")
        rig.act { $0.setSpeaking(false) }
        #expect(!rig.snapshot.speaking)
        rig.to(110)
        rig.act { $0.setSpeaking(true) }   // there was more to say
        rig.to(115)
        rig.act { $0.setSpeaking(false); $0.setSpeaking(false) }
        rig.to(120)
        rig.act { $0.setSpeaking(false) }
        rig.rest()
        #expect(rig.diary == ["0.0 closed", "0.0 open", "145.0 closed"], "said twice, it counts once")
    }

    /// Once he has read a reply out the voice listens again by itself, and gives up after six seconds of silence.
    enum ListensAgain: CaseIterable { case no, onceHeIsSilent, justBefore }

    @Test(arguments: [false, true], ListensAgain.allCases)
    func hisLastWordCountsWhateverTheVoiceDoesNext(textField: Bool, again: ListensAgain) {
        let rig = IslandRig()
        rig.watch = Self.openOrClosed
        if textField { rig.handle(.tapBar) }
        rig.act { $0.chatHeard("What's next?"); $0.chatReplyBegan(); $0.chatReply(appending: "Standup in 5 minutes."); $0.setSpeaking(true) }
        rig.to(2)
        rig.act { $0.chatReplyEnded() }
        rig.to(20)
        if again == .justBefore { rig.act { $0.chatListening(true) } }
        rig.act { $0.setSpeaking(false) }
        if again == .onceHeIsSilent { rig.act { $0.chatListening(true) } }
        rig.to(26)
        if again != .no {
            #expect(rig.snapshot.chat?.listening == true)
            rig.act { $0.chatListening(false) }
        }
        rig.rest()
        #expect(rig.diary == ["0.0 closed", "0.0 open", "50.0 closed"])
    }

    @Test func aClickOnTheMicrophoneDoesNotKeepAReplyForEver() {
        let rig = answered()   // to fold at 32
        rig.to(10)
        rig.act { $0.chatListening(true) }
        rig.to(16)
        rig.act { $0.chatListening(false) }
        #expect(rig.snapshot.chat?.reply == "Standup in 5 minutes.", "nothing was said: it is still there to read")
        rig.to(30)
        rig.act { $0.chatListening(true) }
        rig.to(40)
        #expect(rig.snapshot.chat != nil, "open for as long as he listens")
        rig.act { $0.chatListening(false) }
        rig.rest()
        #expect(rig.diary == ["0.0 closed", "0.0 open", "44.0 closed"])
    }

    @Test func hisVoiceOnlyHoldsWhatWouldFold() {
        let rig = IslandRig()
        rig.watch = Self.openOrClosed
        rig.act { $0.setSpeaking(true); $0.setSpeaking(false) }
        #expect(rig.snapshot.chat == nil, "tucked away, the chat does not come back for it")

        rig.act { $0.chatReplyBegan(); $0.chatReply(appending: "Standup."); $0.chatReplyEnded(); $0.setSpeaking(true) }
        rig.to(10)
        rig.act { $0.chatNotice("I can't hear you.") }
        rig.to(20)
        #expect(rig.snapshot.chat?.notice == "I can't hear you.")
        rig.act { $0.setSpeaking(false) }
        #expect(rig.snapshot.chat == nil, "the notice has had its four seconds")

        rig.act { $0.chatReplyBegan(); $0.chatReply(appending: "Standup."); $0.chatReplyEnded(); $0.setSpeaking(true) }
        rig.handle(.tapBar)
        rig.act { $0.setSpeaking(false) }
        rig.rest()
        #expect(rig.snapshot.chat?.typing == true, "opened to type in, it waits for that")
    }

    @Test func typingTakesOverFromAVoiceQuestion() {
        let rig = IslandRig()
        rig.handle(.tapBar)
        rig.handle(.typing(true))
        rig.act { $0.chatListening(true) }
        rig.handle(.typing(false))
        #expect(rig.take() == [.session(true)], "emptying the field to talk instead is not typing")
        #expect(rig.snapshot.chat?.listening == true)
        rig.handle(.typing(true))
        #expect(rig.take() == [.cancelVoice])
        #expect(rig.snapshot.chat?.listening == false)
        rig.handle(.typing(false))
        rig.handle(.typing(true))
        #expect(rig.take() == [], "once, however slow the voice is to let go")
        rig.act { $0.chatListening(false) }
        rig.handle(.typing(false))
        rig.rest()
        #expect(rig.snapshot.chat?.typing == true, "the text field stays")
        #expect(rig.take() == [])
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

    @Test func tuckingTheChatAwayStopsTheVoiceAndTheReplyDoesNotOpenItAgain() {
        let rig = IslandRig()
        rig.handle(.tapBar)
        rig.act { $0.chatReplyBegan(); $0.chatReply(appending: "A long answer") }
        rig.handle(.closeChat)
        #expect(rig.take() == [.session(true), .cancelVoice, .session(false)])
        #expect(rig.snapshot.chat == nil)

        let stirred = rig.island.stirredAt
        rig.to(5)
        rig.act { $0.chatReply(appending: " that goes on"); $0.chatReplyEnded() }
        #expect(rig.snapshot.chat == nil, "a reply does not open the chat again halfway")
        #expect(rig.island.stirredAt == stirred, "and he does not go on talking to nobody")
    }

    @Test func whatIsTypedIsTrimmedCappedAndNeverEmpty() {
        let rig = IslandRig()
        rig.handle(.sendChat("   \n "))
        #expect(rig.take() == [])
        #expect(rig.snapshot.chat == nil)

        let long = String(repeating: "я", count: 5000)
        rig.handle(.sendChat(long))
        guard case .sendChat(let sent)? = rig.take().first else {
            Issue.record("nothing was sent")
            return
        }
        #expect(sent.count == 4000)
        rig.act { $0.chatHeard(long) }
        #expect(rig.snapshot.chat?.heard?.count == 240)
    }

    @Test func theRestGoesStraightToTheFeatures() {
        let rig = IslandRig()
        rig.handle(.talk)
        rig.handle(.stopHandsFree)
        rig.handle(.menu)
        rig.handle(.stopWork)
        #expect(rig.take() == [.talk, .stopHandsFree, .showMenu, .stopHands])
        rig.handle(.stopReply)
        #expect(rig.take() == [.cancelVoice, .stopReply], "a stop is also the end of reading aloud")

        rig.to(5)
        rig.handle(.menu)
        #expect(rig.island.stirredAt == IslandRig.start, "a look at the menu does not stir him")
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

    /// An answer that is tucked away goes on out of sight, and is there when the chat is opened again. The text field learns that
    /// he is still at it, so it keeps the next words instead of sending them to be refused.
    @Test func anAnswerTuckedAwayIsThereWhenTheChatIsOpenedAgain() {
        let rig = IslandRig()
        rig.handle(.tapBar)
        rig.act { $0.chatHeard("What's next?"); $0.chatReplyBegan(); $0.chatReply(appending: "Standup ") }
        rig.handle(.closeChat)
        rig.to(5)
        rig.act { $0.chatReply(appending: "in ") }
        #expect(rig.snapshot.chat == nil)
        #expect(rig.snapshot.mood == .working, "he is still at it")

        rig.handle(.tapBar)
        var expected = ChatSnapshot()
        expected.heard = "What's next?"
        expected.reply = "Standup in "
        expected.replying = true
        expected.typing = true
        #expect(rig.snapshot.chat == expected)
        rig.act { $0.chatReply(appending: "5 minutes."); $0.chatReplyEnded() }
        #expect(rig.snapshot.chat?.reply == "Standup in 5 minutes.")
        #expect(rig.snapshot.chat?.replying == false)
    }

    @Test func anAnswerThatEndedOutOfSightWaitsToBeRead() {
        let rig = IslandRig()
        rig.handle(.tapBar)
        rig.act { $0.chatHeard("What's next?"); $0.chatReplyBegan() }
        rig.handle(.closeChat)
        rig.act { $0.chatReply(appending: "Standup."); $0.chatReplyEnded() }
        #expect(rig.snapshot.chat == nil)
        #expect(rig.snapshot.line?.text == "The answer is ready")
        rig.to(600)
        rig.handle(.tapBar)
        #expect(rig.snapshot.chat?.heard == "What's next?")
        #expect(rig.snapshot.chat?.reply == "Standup.")
        #expect(rig.snapshot.chat?.replying == false)

        rig.handle(.tapBar)   // read, and closed
        rig.handle(.tapBar)
        var empty = ChatSnapshot()
        empty.typing = true
        #expect(rig.snapshot.chat == empty)
    }

    /// Nothing came of it: there is nothing to say, and nothing to come back to.
    @Test func aTurnThatEndedOutOfSightWithoutAWordLeavesNothing() {
        let rig = IslandRig()
        rig.handle(.tapBar)
        rig.act { $0.chatHeard("What's next?"); $0.chatReplyBegan() }
        rig.handle(.closeChat)
        rig.act { $0.chatReplyEnded() }
        rig.to(2)
        #expect(rig.snapshot.line == nil)
        #expect(rig.snapshot.mood == .idle)
        rig.handle(.tapBar)
        #expect(rig.snapshot.chat?.heard == nil)
    }
}
