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

    @Test func aHeadsetArrivingDoesNotCutADictationShort() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("one two three four"), .success("three four")]
        rig.flow.keyDown(app: mail, at: 100)
        rig.advance(Dictation.holdThreshold)
        await rig.untilMicOpens()
        rig.speech(1)
        rig.micIsOpen = false                   // the sound goes elsewhere: the shell has closed it
        rig.flow.micLost()
        await rig.settle()
        #expect(rig.micIsOpen)
        rig.speech(1)
        rig.flow.keyUp(at: 103)
        await rig.settle()
        #expect(rig.pasted == ["one two three four"])
        #expect(rig.sessions.count == 1)
        #expect(rig.sessions.first?.frames == 30)
        #expect(rig.dictating == [true, false])
        #expect(!rig.micIsOpen)
    }

    @Test func whenThereIsNoOtherMicrophoneWhatHeHeardSoFarIsTyped() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("as far as it goes")]
        rig.flow.keyDown(app: mail, at: 100)
        rig.advance(Dictation.holdThreshold)
        await rig.untilMicOpens()
        rig.speech(1)
        rig.micIsOpen = false
        rig.micProblem = .noMicrophone
        rig.flow.micLost()
        await rig.settle()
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
        rig.flow.talk()
        await rig.settle()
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
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("dropped"), .success("typed, not sent"), .success("What time is it?")]
        rig.flow.toggleHandsFree()
        await rig.settle()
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

        rig.quiet(0.5)
        await rig.utter()                       // and hands-free is listening again
        #expect(rig.sent == ["What time is it?"])
        #expect(rig.opens == 1)
        #expect(rig.closes == 0)
    }

    @Test func theTailOfADictationIsNotSentToTheChat() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("See you on Friday"), .success("What time is it?")]
        rig.flow.toggleHandsFree()
        await rig.settle()
        rig.quiet(0.5)
        rig.flow.keyDown(app: mail, at: 100)
        rig.advance(Dictation.holdThreshold)
        rig.speech(1.5)
        rig.quiet(0.2)                          // between two words…
        rig.flow.keyUp(at: 102)                 // …the key is let go of
        rig.quiet(0.2)
        rig.speech(0.5)                         // "morning at nine"
        rig.quiet(0.3)
        rig.speech(0.5)                         // "or so"
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.pasted == ["See you on Friday"])
        #expect(rig.sent.isEmpty)
        #expect(rig.sessions.count == 1)        // nobody even transcribed it

        await rig.utter()                       // what is said after a pause is for him
        #expect(rig.sent == ["What time is it?"])
    }

    @Test func aFanThatStartsDuringADictationDoesNotDeafenHandsFreeForGood() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("See you on Friday"), .success("What time is it?")]
        rig.flow.toggleHandsFree()
        await rig.settle()
        rig.quiet(2)                            // the room is known to be a quiet one
        rig.flow.keyDown(app: mail, at: 100)
        rig.advance(Dictation.holdThreshold)
        rig.speech(1)
        rig.frames(10, rms: 0.05)
        rig.flow.keyUp(at: 102)
        rig.frames(950, rms: 0.05)              // for a minute it passes for somebody who never pauses
        rig.frames(5, rms: 0.05)                // then for the room
        rig.frames(16, rms: 0.5)
        rig.frames(18, rms: 0.05)
        await rig.settle()
        #expect(rig.sent == ["What time is it?"])
    }

    @Test func dictatingOverHimInterruptsHim() async {
        let rig = VoiceRig.raw()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("Tell me a story"), .success("typed while he was talking")]
        rig.flow.talk()
        await rig.settle()
        await rig.utter()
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
}
