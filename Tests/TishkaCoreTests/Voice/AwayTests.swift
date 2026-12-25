import Foundation
import Testing
@testable import TishkaCore

/// The screen is locked or dark, the Mac sleeps, another user is at it: nobody is listened to, and
/// nothing starts again by itself.
@MainActor @Suite struct AwayTests {
    /// `reading`: a question that has been asked and is on its way to becoming text.
    enum Busy { case handsFree, question, reading, dictation }

    @Test(arguments: [Busy.handsFree, .question, .reading, .dictation])
    func whatIsBeingSaidIsDroppedAndNothingStartsAgain(with busy: Busy) async {
        let rig = VoiceRig.raw()
        rig.slowTranscripts = true
        rig.transcripts = [.success("not for him any more")]
        switch busy {
        case .handsFree:
            rig.flow.toggleHandsFree()
            await rig.settle()
        case .question, .reading: await rig.talk()
        case .dictation: await rig.press()
        }
        rig.quiet(0.3)
        rig.speech(1)
        if busy == .reading { rig.quiet(1.1) }
        rig.flow.leave()
        #expect(rig.handsFree + rig.listening + rig.dictating == [true, false])
        #expect(rig.sessions.first?.cancelled == true)
        #expect(!rig.micIsOpen)
        #expect(!rig.watching)

        rig.flow.keyUp(at: 102)
        rig.flow.tick()                 // back again: the clock is looked at, and that is all
        rig.advance(3600)
        await rig.settle()
        #expect(rig.opens == 1)
        #expect(rig.scheduled == nil)
        #expect(rig.sent + rig.pasted + rig.notices == [])
    }

    @Test func heFallsSilentAndTheConversationIsOver() async {
        let rig = await VoiceRig.asked()
        rig.reply("Once upon a time. There was", end: false)
        rig.flow.leave()
        #expect(rig.speaking == [true, false])
        rig.reply(" a house spirit. The end.")
        rig.flow.speechEnded()
        await rig.settle()
        #expect(rig.said == ["Once upon a time."])
        #expect(rig.listening == [true, false])
    }
}
