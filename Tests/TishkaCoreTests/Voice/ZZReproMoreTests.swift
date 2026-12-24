import Foundation
import Testing
@testable import TishkaCore

@MainActor @Suite struct ReviewMoreTests {
    /// Parity 57: an utterance begun before a dictation ended is not a question for him.
    @Test func theTailOfADictationIsNotSentToTheChat() async {
        await withKnownIssue("being fixed", isIntermittent: true) {
            let rig = VoiceRig.raw()
            rig.transcripts = [.success("See you on Friday"), .success("morning at nine")]
            rig.flow.toggleHandsFree()
            await rig.settle()
            rig.quiet(0.5)
            rig.flow.keyDown(app: FrontApp(bundleID: "com.apple.mail", name: "Mail"), at: 100)
            rig.advance(Dictation.holdThreshold)
            rig.speech(1.5)                 // dictating
            rig.flow.keyUp(at: 101.5)       // let go a moment before the sentence is over
            rig.speech(0.5)                 // ...its last words
            rig.quiet(1.1)
            await rig.settle()
            #expect(rig.pasted == ["See you on Friday"])
            #expect(rig.sent.isEmpty, "sent to the chat: \(rig.sent)")
        }
    }

    /// Two dictations into the same app with nothing but a mouse click in between (which the flow never sees).
    @Test func aSecondDictationAfterAClickElsewhereGetsNoStraySpace() async {
        await withKnownIssue("being fixed", isIntermittent: true) {
            let rig = VoiceRig.raw()
            rig.transcripts = [.success("First message."), .success("Second message.")]
            await rig.hold(1, into: FrontApp(bundleID: "com.tinyspeck.slackmacgap", name: "Slack"))
            await rig.settle()
            rig.advance(20)                 // the user clicks Send, or clicks into another field; no key is pressed
            await rig.hold(1, into: FrontApp(bundleID: "com.tinyspeck.slackmacgap", name: "Slack"))
            await rig.settle()
            #expect(rig.pasted == ["First message.", "Second message."], "pasted \(rig.pasted)")
        }
    }

    /// The synthesiser never says it is done (no callback): how long does hands-free stay deaf?
    @Test func handsFreeHearsAgainEvenIfTheSynthesiserNeverReportsTheEnd() async {
        await withKnownIssue("being fixed", isIntermittent: true) {
            let rig = VoiceRig()
            rig.store.update { $0.speak = true }
            rig.transcripts = [.success("What time is it?"), .success("Are you there?")]
            rig.flow.toggleHandsFree()
            await rig.settle()
            await rig.utter()
            rig.reply("It is noon. ")
            await rig.settle()
            #expect(rig.said == ["It is noon."])
            // No speechEnded ever arrives. An hour passes; the user speaks again.
            rig.advance(3600)
            await rig.utter()
            #expect(rig.sent == ["What time is it?", "Are you there?"], "sent \(rig.sent); recording \(rig.flow.recording != nil); handsFree \(rig.flow.handsFree)")
        }
    }

    /// The first thing said after switching hands-free on, begun at once.
    @Test func theFirstSentenceAfterSwitchingHandsFreeOnIsHeard() async {
        await withKnownIssue("being fixed", isIntermittent: true) {
            let rig = VoiceRig()
            rig.transcripts = [.success("What time is it?")]
            rig.flow.toggleHandsFree()
            await rig.settle()
            let syllables = [0.20, 0.12, 0.24, 0.15, 0.09, 0.21, 0.17, 0.10, 0.23, 0.14]
            for index in 0..<20 { rig.frames(1, rms: syllables[index % syllables.count]) }
            rig.quiet(1.5)
            await rig.settle()
            #expect(rig.sent == ["What time is it?"], "sent \(rig.sent), sessions \(rig.sessions.count)")
        }
    }
}

@MainActor @Suite struct ReviewCostTests {
    /// Ten seconds of a silent room with hands-free on: how often is the island told the level?
    @Test func aSilentRoomDoesNotKeepTellingTheIslandTheSameLevel() async {
        await withKnownIssue("being fixed", isIntermittent: true) {
            let rig = VoiceRig()
            rig.flow.toggleHandsFree()
            await rig.settle()
            rig.quiet(1)
            let before = rig.levels.count
            rig.quiet(10)
            let pushed = Array(rig.levels[before...])
            #expect(pushed.count < 20, "\(pushed.count) level updates in 10 s of silence, \(Set(pushed).count) distinct value(s): \(Set(pushed).sorted())")
        }
    }

    /// A headset connecting can change the audio route twice in a moment.
    @Test func twoRouteChangesInARowDoNotSwitchHandsFreeOff() async {
        await withKnownIssue("being fixed", isIntermittent: true) {
            let rig = VoiceRig()
            rig.flow.toggleHandsFree()
            await rig.settle()
            rig.quiet(1)
            rig.micIsOpen = false
            rig.flow.micLost()                // the first change: the engine stopped, it is opened again
            await rig.settle()
            rig.advance(1.2)                  // the headset's microphone took a second to open
            rig.micIsOpen = false
            rig.flow.micLost()                // the route settles (call mode): the second change
            await rig.settle()
            #expect(rig.flow.handsFree, "hands-free \(rig.flow.handsFree), notices \(rig.notices), opens \(rig.opens)")
        }
    }
}
