import Foundation
import Testing
@testable import TishkaCore

/// When a hold cannot or should not become a dictation, and who gets the one microphone.
@MainActor @Suite struct DictationLimitsTests {
    private let mail = FrontApp(bundleID: "com.apple.mail", name: "Mail")

    @Test func withoutPermissionAHoldSaysWhatToAllowAndATapSaysNothing() async {
        let rig = VoiceRig.raw()
        rig.problems = [.accessibility, .accessibility]
        rig.flow.keyDown(app: mail, at: 100)
        rig.advance(0.2)
        rig.flow.keyUp(at: 100.2)
        #expect(rig.notices.isEmpty)

        rig.flow.keyDown(app: mail, at: 200)
        rig.advance(0.3)
        #expect(rig.notices == [VoiceProblem.accessibility.notice])
        #expect(rig.dictating.isEmpty)
        rig.flow.keyUp(at: 201)
        await rig.settle()
        #expect(rig.notices.count == 1)
        #expect(rig.opens == 0)
        #expect(rig.pasted.isEmpty)
        #expect(!rig.watching)
    }

    @Test func theSameReasonIsNotGivenTwiceInARow() async {
        // Without Accessibility, Fn held with the arrows looks just like a dictation: hearing of it once is enough.
        let rig = VoiceRig.raw()
        func heldInVain() {
            rig.flow.keyDown(app: mail, at: 100)
            rig.advance(0.3)
            rig.flow.keyUp(at: 101)
        }
        rig.problems = [.accessibility, .accessibility, .secureInput]
        heldInVain()
        heldInVain()
        #expect(rig.notices == [VoiceProblem.accessibility.notice])
        heldInVain()                            // another reason is news
        #expect(rig.notices == [VoiceProblem.accessibility.notice, VoiceProblem.secureInput.notice])

        rig.transcripts = [.success("it works")]
        await rig.dictate()                     // and after a dictation that worked, so is the old one
        rig.problems = [.secureInput]
        heldInVain()
        #expect(rig.notices.count == 3)
        #expect(rig.pasted == ["it works"])
    }

    @Test func aMicrophoneThatWillNotOpenIsToldOnlyForARealHold() async {
        let rig = VoiceRig.raw()
        rig.micProblem = .noMicrophone
        rig.flow.keyDown(app: mail, at: 100)
        rig.advance(0.15)
        await rig.settle()                      // it failed while this could still be a tap
        #expect(rig.notices.isEmpty)
        rig.advance(0.15)
        #expect(rig.notices == [VoiceProblem.noMicrophone.notice])
        #expect(rig.dictating.isEmpty)
        rig.flow.keyUp(at: 101)
        #expect(rig.opens == 1)
        #expect(rig.pasted.isEmpty)
    }

    @Test func switchedOffInSettingsTheKeyIsJustAKey() async {
        let rig = VoiceRig.raw()
        rig.store.update { $0.dictation = false }
        await rig.dictate()
        #expect(rig.opens == 0)
        #expect(rig.dictating.isEmpty)
        #expect(rig.pasted.isEmpty)
        #expect(!rig.watching)
    }

    // MARK: The microphone changes in the middle of it

    @Test func aHeadsetArrivingNeitherCutsADictationShortNorMakesTheMinuteLonger() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("one two three four"), .success("three four")]
        await rig.press(mail)
        rig.speech(40)
        await rig.loseMic()
        #expect(rig.micIsOpen)
        rig.speech(19.9)
        #expect(rig.dictating == [true])
        rig.speech(0.3)
        await rig.settle()
        #expect(rig.dictating == [true, false])
        #expect(rig.pasted == ["one two three four"])
        #expect(rig.sessions.count == 1)
        #expect(rig.sessions.first?.frames == 938)
        #expect(!rig.micIsOpen)
    }

    @Test func whenThereIsNoOtherMicrophoneWhatHeHeardSoFarIsTyped() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("as far as it goes")]
        await rig.press(mail)
        rig.speech(1)
        rig.micProblem = .noMicrophone
        await rig.loseMic()
        #expect(rig.pasted == ["as far as it goes"])
        #expect(rig.notices == [VoiceProblem.noMicrophone.notice])
        #expect(rig.dictating == [true, false])
        rig.flow.keyUp(at: 103)                 // the hold was over already
        await rig.settle()
        #expect(rig.pasted.count == 1)
        #expect(rig.scheduled == nil)
    }

    // MARK: One microphone: dictation over a question over hands-free

    @Test func dictationTakesTheMicrophoneFromAQuestion() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("the question"), .success("the dictation")]
        await rig.talk()
        rig.quiet(0.3)
        rig.speech(0.5)

        rig.flow.keyDown(app: mail, at: 100)
        #expect(rig.listening == [true])        // it may still be a tap: the question goes on
        rig.advance(0.15)
        #expect(rig.listening == [true, false])
        #expect(rig.sessions.first?.cancelled == true)
        rig.advance(0.15)
        rig.flow.talk()                         // the microphone button means nothing while the key is held
        #expect(rig.listening == [true, false])
        rig.speech(1)
        rig.flow.keyUp(at: 101.3)
        await rig.settle()

        #expect(rig.pasted == ["the dictation"])
        #expect(rig.sent.isEmpty)
        #expect(rig.opens == 1)
        #expect(!rig.micIsOpen)
    }

    @Test func dictationTakesTheMicrophoneFromHandsFreeAndGivesItBack() async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("dropped"), .success("typed, not sent"), .success("What time is it?")]
        rig.quiet(0.3)
        rig.speech(0.5)

        rig.flow.keyDown(app: mail, at: 100)
        rig.advance(0.15)
        #expect(rig.sessions.first?.cancelled == true)
        rig.advance(0.15)
        rig.speech(1)
        rig.flow.keyUp(at: 101.3)
        await rig.settle()
        #expect(rig.pasted == ["typed, not sent"])
        #expect(rig.sent.isEmpty)

        rig.quiet(1)
        await rig.utter()                       // and hands-free is listening again
        #expect(rig.sent == ["What time is it?"])
        #expect(rig.opens == 1)
        #expect(rig.closes == 0)
    }

    /// A pause for thought in the middle of a sentence is shorter than the one that ends it: up to 15 frames, 0.96 s.
    @Test(arguments: [4, 10, 15])
    func theTailOfADictationIsNotSentToTheChat(pause: Int) async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("See you on Friday"), .success("What time is it?")]
        rig.quiet(0.5)
        await rig.press(mail)
        rig.speech(1.5)
        rig.frames(pause / 2, rms: 0.002)       // between two words…
        rig.flow.keyUp(at: 102)                 // …the key is let go of
        rig.frames(pause - pause / 2, rms: 0.002)
        rig.speech(0.5)                         // "morning at nine"
        rig.frames(pause, rms: 0.002)
        rig.speech(0.5)                         // "or so"
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.pasted == ["See you on Friday"])
        #expect(rig.sent.isEmpty)
        #expect(rig.sessions.count == 1)        // nobody even transcribed it

        await rig.utter()                       // what is said after a pause is for him
        #expect(rig.sent == ["What time is it?"])
    }

    enum WhyOver { case refused, minute, deaf }

    @Test(arguments: [WhyOver.refused, .minute, .deaf], [false, true])
    func whileTheKeyIsDownNobodyElseListens(why: WhyOver, cancelled: Bool) async {
        let rig = await VoiceRig.listening()
        rig.quiet(0.5)
        if why == .refused { rig.problems = [.secureInput] }
        await rig.press(mail)
        if why == .minute { rig.speech(60.1) }
        if why == .deaf {                       // no microphone will open: hands-free is off, and is switched on again
            rig.micProblem = .noMicrophone
            await rig.loseMic()
            rig.micProblem = nil
            rig.flow.toggleHandsFree()
        }
        await rig.settle()
        let sessions = rig.sessions.count
        rig.transcripts = [.success("my password is swordfish")]
        rig.speech(1)                           // meant for the caret
        rig.quiet(1.1)
        rig.flow.talk()
        rig.speech(1)
        #expect(!rig.listening.contains(true))
        if cancelled { rig.flow.keyCancelled() } else { rig.flow.keyUp(at: 170) }
        rig.speech(0.5)                         // and so is this
        rig.quiet(0.9)
        rig.speech(0.5)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sessions.count == sessions)
        #expect(rig.sent.isEmpty)
        #expect(rig.dictating.count % 2 == 0)

        rig.transcripts = [.success("What time is it?")]
        await rig.utter()                       // after a pause he is being talked to again
        #expect(rig.sent == ["What time is it?"])
    }

    @Test func aRefusedHoldEndsAQuestionToo() async {
        let rig = VoiceRig.raw()
        await rig.talk()
        rig.quiet(0.3)
        rig.problems = [.secureInput]
        await rig.press(mail)
        #expect(rig.listening == [true, false])
        #expect(rig.sessions.first?.cancelled == true)
        #expect(!rig.micIsOpen)
        #expect(rig.notices == [VoiceProblem.secureInput.notice])
    }

    @Test(arguments: [false, true])
    func aReleaseSeenBeforeTheClockLooksDoesNotHandTheHoldToHandsFree(refused: Bool) async {
        // The app was busy for as long as the key was down.
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("my password is swordfish")]
        rig.quiet(0.5)
        rig.flow.keyDown(app: mail, at: 100)
        if refused {
            rig.problems = [.secureInput]
            rig.advance(Dictation.micDelay)
        }
        for _ in 0..<15 { rig.flow.frame([], rms: 0.2) }
        rig.flow.keyUp(at: 101)
        rig.speech(0.3)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sent.isEmpty)
        #expect(rig.sessions.filter { !$0.cancelled }.isEmpty)
        #expect(rig.dictating.isEmpty)
        #expect(rig.notices == (refused ? [VoiceProblem.secureInput.notice] : []))
    }

    @Test func aFanThatStartsDuringADictationDoesNotDeafenHandsFreeForGood() async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("See you on Friday"), .success("What time is it?")]
        rig.quiet(2)                            // the room is known to be a quiet one
        await rig.press(mail)
        rig.speech(1)
        rig.frames(10, rms: 0.05)
        rig.flow.keyUp(at: 102)
        rig.frames(50, rms: 0.05)               // for a moment it passes for somebody who does not pause
        rig.frames(16, rms: 0.5)
        rig.frames(18, rms: 0.05)
        await rig.settle()
        #expect(rig.sent == ["What time is it?"])
    }

    @Test func dictatingOverHimInterruptsHim() async {
        let rig = await VoiceRig.asked("Tell me a story", "typed while he was talking")
        rig.reply("Once upon a time. There was", end: false)
        #expect(rig.said == ["Once upon a time."])

        let stops = rig.stops
        rig.flow.keyDown(app: mail, at: 100)
        rig.advance(0.1)
        #expect(rig.stops == stops)             // it may still be a tap
        rig.advance(0.2)
        #expect(rig.stops == stops + 1)         // the microphone would write his voice down too
        await rig.untilMicOpens()
        rig.speech(1)
        rig.reply(" a house spirit. The end.")  // the rest of the reply stays unspoken
        rig.flow.keyUp(at: 101.3)
        await rig.settle()
        #expect(rig.said == ["Once upon a time."])
        #expect(rig.pasted == ["typed while he was talking"])
        #expect(rig.listening == [true, false]) // and he does not start listening for a follow-up
    }

    @Test(arguments: [false, true])
    func aTapOfTheKeyInterruptsNeitherAQuestionNorHandsFree(handsFree: Bool) async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("What time is it?")]
        if handsFree { rig.flow.toggleHandsFree() } else { rig.flow.talk() }
        await rig.settle()
        rig.quiet(0.3)
        rig.speech(0.5)
        rig.flow.keyDown(app: mail, at: 100)    // the input source switched in the middle of a sentence
        rig.advance(0.1)
        rig.flow.keyUp(at: 100.1)
        rig.speech(0.5)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sent == ["What time is it?"])
        #expect(rig.sessions.count == 1)
        #expect(rig.dictating.isEmpty)
        #expect(rig.pasted.isEmpty)
    }

    @Test func aTapThatHadTheMicrophoneCostsHandsFreeNothing() async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("What time is it?")]
        rig.quiet(2)
        rig.flow.keyDown(app: mail, at: 100)
        rig.advance(0.2)
        rig.flow.keyUp(at: 100.2)
        await rig.utter()
        #expect(rig.sent == ["What time is it?"])
    }

    /// While the microphone is being changed nobody can hear him talk, but the key says whom it is for.
    @Test(arguments: [false, true], [false, true])
    func whatIsSaidIntoAHoldWhileTheMicrophoneChangesIsForTheCaretToo(begun: Bool, opens: Bool) async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("Dear Anna"), .success("how are you")]
        if begun { await rig.press(mail) }
        rig.quiet(1.5)
        rig.slowMic = true
        rig.micIsOpen = false
        rig.flow.micLost()
        if !begun { rig.flow.keyDown(app: mail, at: 100) }
        rig.advance(1)
        if opens {                              // just in time for a pause between two words
            await rig.finishOpening()
            rig.quiet(0.9)
        }
        rig.flow.keyUp(at: 104)
        if !opens { await rig.finishOpening() }
        rig.speech(0.5)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sent.isEmpty)
    }

    /// While he waits for an answer nobody listens, and the pause goes on all the same.
    @Test(arguments: [true, false])
    func theEndOfAReplyDoesNotMakeAQuestionOfTheRestOfADictation(stillGoingOn: Bool) async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("What time is it?"), .success("See you on Friday"), .success("And in Tokyo?")]
        await rig.utter()
        await rig.press(mail)
        rig.speech(1)
        rig.flow.keyUp(at: 101.3)
        if stillGoingOn { rig.speech(0.2) } else { rig.quiet(1) }
        rig.reply("It is noon.")
        rig.speech(0.5)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.pasted == ["See you on Friday"])
        #expect(rig.sent == ["What time is it?"] + (stillGoingOn ? [] : ["And in Tokyo?"]))
    }
}
