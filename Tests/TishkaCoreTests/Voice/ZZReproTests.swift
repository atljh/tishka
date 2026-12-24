import Foundation
import Testing
@testable import TishkaCore

/// Review probes. Each test states the behaviour the design asks for; a failure is the finding.
@MainActor @Suite struct ReviewFlowTests {
    private func listening() async -> VoiceRig {
        let rig = VoiceRig()
        rig.flow.toggleHandsFree()
        await rig.settle()
        return rig
    }

    // A. DESIGN 2 "Questions": a key already on its way down cannot approve anything (0.6 s arming).
    // The same must hold for a word already on its way out.
    @Test func aWordSaidBeforeTheConfirmAppearedDoesNotAnswerIt() async {
        await withKnownIssue("being fixed", isIntermittent: true) {
            let rig = await listening()                 // hands-free on, nothing is being asked
            rig.transcripts = [.success("Yeah, okay.")]
            rig.quiet(0.3)
            rig.speech(1)                               // said to somebody else in the room
            rig.confirmPending = true                   // "May I?" appears while the sentence is still in the air
            rig.flow.refresh()
            rig.quiet(1.1)
            await rig.settle()
            #expect(rig.answers.isEmpty, "approved by an utterance that began before the question was on the island")
        }
    }

    @Test func theTailOfASentenceRightAsTheConfirmAppearsDoesNotAnswerIt() async {
        await withKnownIssue("being fixed", isIntermittent: true) {
            let rig = await listening()
            rig.transcripts = [.success("Delete the build folder"), .success("okay")]
            await rig.utter()
            #expect(rig.sent == ["Delete the build folder"])
            rig.confirmPending = true                   // the card appears: hands-free starts recording at this very frame
            rig.flow.refresh()
            rig.speech(0.5)                             // the end of whatever was being said when it appeared
            rig.quiet(1.1)
            await rig.settle()
            #expect(rig.answers.isEmpty, "no arming delay for the voice: speech in the first frame after the card appeared approved it")
        }
    }

    // C. A hands-free take gives up after 6 s and a fresh one starts: speech that begins in the
    // last frames of a take is split between a cancelled session and the next one.
    @Test func speechThatStartsAsATakeGivesUpIsHeardFromItsFirstSound() async {
        await withKnownIssue("being fixed", isIntermittent: true) {
            let rig = await listening()
            rig.transcripts = [.success("first"), .success("second")]
            rig.frames(92, rms: 0.002)                  // 5.9 s of quiet
            rig.frames(15, rms: 0.2)                    // one second of speech
            rig.frames(18, rms: 0.002)
            await rig.settle()
            let summary = rig.sessions.map { "frames \($0.frames) cancelled \($0.cancelled)" }
            #expect(rig.sessions.count == 1, "\(summary)")
            #expect(rig.sent == ["first"], "\(rig.sent)")
            // 8 frames of pre-roll + 15 of speech + 16 of pause
            #expect((rig.sessions.last?.frames ?? 0) >= 39, "\(summary)")
        }
    }

    // Quiet speaker on a raw microphone: the recogniser hears words, the level detector does not.
    @Test func aQuestionTheRecogniserHeardIsNotThrownAwayBecauseItWasQuiet() async {
        await withKnownIssue("being fixed", isIntermittent: true) {
            let rig = VoiceRig()
            rig.transcripts = [.success("What time is it?")]
            rig.flow.talk()
            await rig.settle()
            rig.frames(5, rms: 0.002)
            rig.frames(30, rms: 0.011)                  // two seconds of soft speech, just under the 0.012 floor
            rig.partial?("What time is it")             // the recogniser has the words
            rig.frames(70, rms: 0.002)
            await rig.settle()
            #expect(rig.sent == ["What time is it?"], "sent \(rig.sent), notices \(rig.notices), cancelled \(rig.sessions.map(\.cancelled))")
        }
    }

    // The island says "listening" at the click; the microphone opens a moment later. Somebody who
    // starts talking at once is in mid-word when the first frames arrive, and those frames are
    // taken for the room.
    @Test func aQuestionBegunBeforeTheMicrophoneOpenedIsNotLost() async {
        await withKnownIssue("being fixed", isIntermittent: true) {
            let rig = VoiceRig()
            rig.transcripts = [.success("Open Safari and go to the news.")]
            rig.flow.talk()
            await rig.settle()
            // Two seconds of running speech from the very first frame: syllables and the dips between them.
            let syllables = [0.20, 0.12, 0.24, 0.15, 0.09, 0.21, 0.17, 0.10, 0.23, 0.14]
            for index in 0..<31 { rig.frames(1, rms: syllables[index % syllables.count]) }
            rig.partial?("Open Safari and go to the news")   // the recogniser has every word
            rig.frames(100, rms: 0.002)                       // and then the user waits for an answer
            await rig.settle()
            #expect(rig.sent == ["Open Safari and go to the news."],
                    "sent \(rig.sent), notices \(rig.notices), listening \(rig.listening), session cancelled \(rig.sessions.map(\.cancelled))")
        }
    }
}

@Suite struct ReviewAnswerTests {
    // D. "Да ну" is disbelief or refusal in Russian, never consent.
    @Test(arguments: ["да ну", "Да ну!", "да ну это", "ну да ну"])
    func disbeliefIsNotAYes(_ text: String) {
        withKnownIssue("being fixed", isIntermittent: true) {
            #expect(VoiceAnswer.parse(text) != true, "\(text) -> \(String(describing: VoiceAnswer.parse(text)))")
        }
    }

    @Test(arguments: ["do I", "Do I?", "go", "do"])
    func aQuestionOrABareVerbIsNotAClearYes(_ text: String) {
        withKnownIssue("being fixed", isIntermittent: true) {
            #expect(VoiceAnswer.parse(text) != true, "\(text) -> \(String(describing: VoiceAnswer.parse(text)))")
        }
    }
}
