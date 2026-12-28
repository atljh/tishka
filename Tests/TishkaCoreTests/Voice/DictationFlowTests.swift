import Foundation
import Testing
@testable import TishkaCore

/// Hold the key, talk, let go.
@MainActor @Suite struct DictationFlowTests {
    private let mail = FrontApp(bundleID: "com.apple.mail", name: "Mail")

    @Test func holdTalkLetGoAndItIsTyped() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success(" hello world \n")]
        rig.flow.keyDown(app: mail, at: 100)
        #expect(rig.watching)                   // a second key would make it a shortcut
        #expect(rig.opens == 0)                 // not yet: it may be a tap
        rig.advance(0.15)
        await rig.untilMicOpens()
        #expect(rig.opens == 1)
        #expect(rig.dictating.isEmpty)
        rig.advance(0.15)
        #expect(rig.dictating == [true])
        #expect(rig.reveals == 1)
        rig.quiet(0.3)
        rig.speech(1)
        #expect(rig.levels.last == 1)
        rig.partial?("Open Notes and write no")
        #expect(rig.words == ["Open Notes and write no"])
        #expect(rig.begun.isEmpty && rig.heard.isEmpty)   // it is for Mail: nobody looks at it for something to open
        rig.flow.keyUp(at: 101.6)
        #expect(rig.dictating == [true, false]) // "Dictating" ends with the key, not with the typing
        await rig.settle()
        #expect(rig.pasted == ["hello world"])
        #expect(rig.pastedInto == ["com.apple.mail"])
        #expect(!rig.micIsOpen)
        #expect(rig.llm.requests.isEmpty)
        #expect(rig.statuses.isEmpty)
        #expect(rig.notices.isEmpty)
        #expect(rig.listening.isEmpty)
    }

    @Test func aTapShowsNothingAndTypesNothing() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("should never appear")]
        rig.flow.keyDown(app: mail, at: 100)
        rig.advance(0.2)                        // long enough to open the microphone, too short to mean it
        await rig.untilMicOpens()
        rig.speech(0.1)
        rig.flow.keyUp(at: 100.2)
        await rig.settle()
        #expect(rig.dictating.isEmpty)
        #expect(rig.reveals == 0)
        #expect(rig.pasted.isEmpty)
        #expect(rig.notices.isEmpty)
        #expect(rig.sessions.filter { !$0.cancelled }.isEmpty)
        #expect(!rig.micIsOpen)
        #expect(!rig.watching)
        #expect(rig.scheduled == nil)
    }

    @Test func aQuickTapDoesNotEvenOpenTheMicrophone() async {
        let rig = VoiceRig.raw()
        rig.flow.keyDown(app: mail, at: 100)
        rig.advance(0.1)
        rig.flow.keyUp(at: 100.1)
        rig.advance(1)
        await rig.settle()
        #expect(rig.opens == 0)
        #expect(rig.dictating.isEmpty)
    }

    @Test func aTapShorterThanTheMicrophonesStartUpLeavesNothingRecording() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("the next one")]
        rig.slowMic = true                      // a Bluetooth microphone taking its time
        rig.flow.keyDown(app: mail, at: 100)
        rig.advance(0.25)
        rig.flow.keyUp(at: 100.25)              // let go while it is still opening
        await rig.finishOpening()
        #expect(rig.opens == 1)
        #expect(rig.closes == 1)                // honoured the moment it opened
        #expect(!rig.micIsOpen)
        rig.speech(1)
        #expect(rig.sessions.isEmpty)
        #expect(rig.dictating.isEmpty)

        await rig.dictate(into: mail)           // and the next dictation is none the worse for it
        #expect(rig.pasted == ["the next one"])
        #expect(rig.dictating == [true, false])
    }

    @Test func aHoldReleasedBeforeASlowMicrophoneOpensTypesNothing() async {
        let rig = VoiceRig.raw()
        rig.slowMic = true
        rig.flow.keyDown(app: mail, at: 100)
        rig.advance(1)
        #expect(rig.dictating == [true])
        rig.flow.keyUp(at: 101)                 // a real hold, but nothing was ever recorded
        #expect(rig.dictating == [true, false])
        await rig.finishOpening()
        #expect(!rig.micIsOpen)
        #expect(rig.pasted.isEmpty)
        #expect(rig.notices.isEmpty)
    }

    @Test func theHoldIsMeasuredByTheKeyEventsNotByWhenTheyArrive() async {
        // The app was busy: the release of a 0.2 s tap is delivered a second late.
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("should never appear")]
        rig.flow.keyDown(app: mail, at: 100)
        rig.advance(1)
        await rig.untilMicOpens()
        rig.speech(0.5)
        rig.flow.keyUp(at: 100.2)
        await rig.settle()
        #expect(rig.pasted.isEmpty)
        #expect(rig.dictating == [true, false])
    }

    @Test func anotherKeyMakesItAShortcut() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("should never appear")]
        await rig.press(mail)
        rig.speech(0.5)
        rig.flow.keyCancelled()
        #expect(rig.dictating == [true, false])
        rig.flow.keyUp(at: 101)
        await rig.settle()
        #expect(rig.pasted.isEmpty)
        #expect(rig.sessions.first?.cancelled == true)
        #expect(!rig.micIsOpen)
        #expect(!rig.watching)
    }

    @Test func afterTenMinutesItEndsByItselfAndTheLateReleaseDoesNothing() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("a very long thought")]
        await rig.press(mail)
        rig.speech(599.9)
        #expect(rig.dictating == [true])
        rig.speech(0.2)                         // frame 9375: ten minutes
        #expect(rig.dictating == [true, false])
        #expect(rig.sessions.first?.frames == 9375)
        await rig.settle()
        #expect(rig.pasted == ["a very long thought"])
        #expect(!rig.micIsOpen)

        rig.speech(5)                           // still holding, still talking: nobody listens
        rig.flow.keyUp(at: 706)
        await rig.settle()
        #expect(rig.pasted.count == 1)
        #expect(rig.dictating.count == 2)
        #expect(rig.sessions.count == 1)
    }

    @Test func aPauseDoesNotEndADictation() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("first, and after a long think, second")]
        await rig.press(mail)
        rig.speech(1)
        rig.quiet(8)                            // far past both of the endpointer's limits
        rig.speech(1)
        #expect(rig.dictating == [true])
        rig.flow.keyUp(at: 111)
        await rig.settle()
        #expect(rig.pasted == ["first, and after a long think, second"])
    }

    @Test func itIsTidiedForTheAppInFront() async {
        let rig = VoiceRig(llm: VoiceTestLLM(saying: "Hello, world."))
        rig.transcripts = [.success("um hello world")]
        await rig.dictate(into: mail)
        #expect(rig.pasted == ["Hello, world."])
        #expect(rig.statuses == ["Writing…"])
        let request = rig.llm.requests.first
        #expect(rig.llm.requests.count == 1)
        #expect(request?.system.contains("It goes into Mail, written as an email") == true)
        #expect(request?.messages == [.user("<dictation>\num hello world\n</dictation>")])
    }

    /// bash and sh run the first of two pasted lines at once.
    @Test(arguments: [("com.apple.Terminal", "1. one 2. two"), ("co.zeit.hyper", "1. one 2. two"), ("dev.warp.Warp-Preview", "1. one 2. two"),
                      ("com.apple.mail", "1. one\n2. two")], [false, true])
    func nothingDictatedIntoATerminalRunsByItself(into: (app: String, typed: String), tidied: Bool) async {
        let rig = VoiceRig(llm: VoiceTestLLM(saying: "1. one\n2. two\n"))
        rig.store.update { $0.dictationTidy = tidied }
        rig.transcripts = [.success("1. one\n2. two\n")]
        await rig.dictate(into: FrontApp(bundleID: into.app))
        #expect(rig.pasted == [into.typed])
    }

    @Test func inABrowserThePageSaysWhatIsBeingWritten() async {
        let rig = VoiceRig(llm: VoiceTestLLM(saying: "Hello, world."))
        rig.transcripts = [.success("um hello world")]
        rig.flow.keyDown(app: FrontApp(bundleID: "com.apple.Safari", name: "Safari"), at: 100)
        rig.flow.keyDown(at: 100, windowTitle: "Inbox (3) - Gmail")
        rig.flow.keyDown(at: 99, windowTitle: "general | Acme | Slack")    // read for a hold that is over: ignored
        rig.advance(0.3)
        await rig.untilMicOpens()
        rig.speech(1)
        rig.flow.keyUp(at: 101.3)
        await rig.settle()
        #expect(rig.llm.requests.first?.system.contains("It goes into Safari, written as an email") == true)
    }

    @Test func aModelThatTakesTooLongGetsWhatWasHeardTyped() async {
        let rig = VoiceRig(llm: .stalled, modelTimesOut: true)
        rig.transcripts = [.success("um hello world")]
        await rig.dictate()
        #expect(rig.pasted == ["um hello world"])
        #expect(rig.notices.isEmpty)
    }

    @Test func aModelThatFailsGetsWhatWasHeardTyped() async {
        let rig = VoiceRig(llm: VoiceTestLLM { _ in throw LLMError(kind: .noKey, provider: .claude, message: "no key") })
        rig.transcripts = [.success("um hello world")]
        await rig.dictate()
        #expect(rig.pasted == ["um hello world"])
    }

    @Test func aPasswordFieldIsRefused() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("my secret")]
        rig.pasteProblem = .secureInput
        await rig.dictate()
        #expect(rig.pasted.isEmpty)
        #expect(rig.notices == [VoiceProblem.secureInput.notice])
        #expect(!rig.watching)                  // nothing was typed: there is nothing to join the next one to
    }

    @Test func inAnotherAppByThenTheTextWaitsOnTheClipboardAndALineSaysSo() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("Dear Anna"), .success("and Boris")]
        rig.pasteProblem = .anotherApp          // the shell has put it there
        await rig.dictate(into: mail)
        #expect(rig.statuses == [VoiceProblem.anotherApp.notice])
        #expect(rig.notices.isEmpty)            // no chat opens over what the user is doing by now
        #expect(!rig.watching)

        rig.pasteProblem = nil
        await rig.dictate(into: mail)
        #expect(rig.pasted == ["and Boris"])    // nothing was typed there: nothing to join it to
    }

    @Test func holdingTheKeyInSilenceDoesNothingButUnclearSpeechSaysSo() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success(""), .success("[BLANK_AUDIO]")]
        await rig.press(mail)
        rig.quiet(2)
        rig.flow.keyUp(at: 102.3)
        await rig.settle()
        #expect(rig.pasted.isEmpty)
        #expect(rig.notices.isEmpty)

        await rig.dictate()
        #expect(rig.pasted.isEmpty)
        #expect(rig.notices == ["I didn't catch that."])
        #expect(rig.llm.requests.isEmpty)
    }

    @Test func dictatedThanksAreTyped() async {
        // The reference typed nothing for "Thank you": its list of noise was written for another recogniser.
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("Thank you.")]
        await rig.dictate()
        #expect(rig.pasted == ["Thank you."])
    }

    @Test func consecutiveDictationsAreSpacedApart() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("First thing."), .success("And another."), .success("Fresh start."),
                           .success("Elsewhere."), .success("Much later.")]
        await rig.dictate(into: mail)
        #expect(rig.watching)                   // a key typed in between would end the run
        await rig.dictate(into: mail)
        #expect(rig.pasted == ["First thing.", " And another."])

        rig.flow.typed()                        // the user typed or clicked somewhere: no telling where the caret is
        #expect(!rig.watching)
        await rig.dictate(into: mail)
        #expect(rig.pasted.last == "Fresh start.")

        await rig.dictate(into: FrontApp(bundleID: "com.apple.Notes", name: "Notes"))
        #expect(rig.pasted.last == "Elsewhere.")

        rig.advance(61)
        await rig.dictate(into: FrontApp(bundleID: "com.apple.Notes", name: "Notes"))
        #expect(rig.pasted.last == "Much later.")
    }

    @Test func dictationsAreTypedInTheOrderTheyWereSpoken() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("one"), .success("two")]
        rig.slowTranscripts = true              // the first takes its time
        await rig.hold(into: mail)
        rig.slowTranscripts = false
        await rig.hold(into: mail)
        for _ in 0..<100 { await Task.yield() }
        #expect(rig.pasted.isEmpty)
        rig.sessions.first?.deliver()
        await rig.settle()
        #expect(rig.pasted == ["one", " two"])
    }
}
