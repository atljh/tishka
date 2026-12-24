import Foundation
import Testing
@testable import TishkaCore

/// The screen is locked or dark, the Mac sleeps, another user is at it: nobody is listened to, and
/// nothing starts again by itself.
@MainActor @Suite struct AwayTests {
    private let mail = FrontApp(bundleID: "com.apple.mail", name: "Mail")

    @Test func handsFreeSwitchesItselfOffAndDropsWhatItHeard() async {
        let rig = VoiceRig()
        rig.flow.toggleHandsFree()
        await rig.settle()
        rig.transcripts = [.success("not for him any more")]
        rig.quiet(0.3)
        rig.speech(1)
        rig.flow.leave()
        #expect(!rig.flow.handsFree)
        #expect(rig.handsFree == [true, false])
        #expect(!rig.micIsOpen)
        #expect(rig.sessions.first?.cancelled == true)

        rig.flow.tick()                 // back again: the clock is looked at, and that is all
        rig.advance(3600)
        await rig.settle()
        #expect(rig.opens == 1)
        #expect(!rig.flow.handsFree)
        #expect(rig.sent.isEmpty)
        #expect(rig.notices.isEmpty)
    }

    @Test func aQuestionAndWhatIsBecomingTextAreDropped() async {
        let rig = VoiceRig()
        rig.slowTranscripts = true
        rig.transcripts = [.success("What time is it?")]
        rig.flow.talk()
        await rig.settle()
        rig.quiet(0.3)
        rig.speech(1)
        rig.quiet(1.1)                  // on its way to becoming text
        rig.flow.leave()
        rig.sessions.first?.deliver()
        await rig.settle()
        #expect(rig.sent.isEmpty)

        rig.flow.talk()
        await rig.settle()
        rig.speech(0.5)
        rig.flow.leave()                // while it is being asked
        #expect(rig.listening == [true, false, true, false])
        #expect(!rig.micIsOpen)
    }

    @Test func aDictationBeingRecordedIsDropped() async {
        let rig = VoiceRig.raw()
        rig.flow.keyDown(app: mail, at: 100)
        rig.advance(Dictation.holdThreshold)
        await rig.untilMicOpens()
        rig.speech(1)
        rig.flow.leave()
        #expect(rig.dictating == [true, false])
        #expect(!rig.micIsOpen)
        #expect(!rig.watching)
        rig.flow.keyUp(at: 102)
        await rig.settle()
        #expect(rig.pasted.isEmpty)
        #expect(rig.scheduled == nil)
    }

    @Test func heFallsSilentAndTheConversationIsOver() async {
        let rig = VoiceRig()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("Tell me a story")]
        rig.flow.talk()
        await rig.settle()
        await rig.utter()
        rig.reply("Once upon a time. There was", end: false)
        rig.flow.leave()
        #expect(rig.speaking == [true, false])
        rig.reply(" a house spirit. The end.")
        rig.flow.speechEnded()
        await rig.settle()
        #expect(rig.said == ["Once upon a time."])
        #expect(rig.listening == [true, false])
    }

    @Test func aDeadlineThatPassedWhileTheMacSleptIsSeenAtOnce() async {
        // A timer stands still while the Mac sleeps: the clock has moved on, and nobody said so.
        let rig = VoiceRig()
        rig.flow.toggleHandsFree()
        await rig.settle()
        rig.transcripts = [.success("Anyone there?"), .success("Hello?")]
        await rig.utter()
        let due = rig.scheduled
        rig.now = rig.now.addingTimeInterval(3600)
        rig.scheduled = nil
        rig.flow.tick()
        #expect(due != nil)
        #expect(rig.scheduled == nil)
        await rig.utter()
        #expect(rig.sent == ["Anyone there?", "Hello?"])
    }
}
