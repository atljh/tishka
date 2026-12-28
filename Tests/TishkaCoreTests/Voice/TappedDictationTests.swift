import Foundation
import Testing
@testable import TishkaCore

/// Tap the key twice, talk, press it once more; the words as they are read; and Esc.
@MainActor @Suite struct TappedDictationTests {
    private let mail = FrontApp(bundleID: "com.apple.mail", name: "Mail")

    /// The key is pressed for a tenth of a second, a while after it was tapped twice.
    private func press(_ rig: VoiceRig, at time: TimeInterval = 200) {
        rig.flow.keyDown(app: nil, at: time)
        rig.flow.keyUp(at: time + 0.1)
    }

    @Test func twoTapsStartItAndAPressTypesIt() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("hello world")]
        await rig.pressTwice(mail)
        #expect(rig.dictating == [true])
        #expect(rig.words == ["+"])             // the island says how it ends
        rig.speech(1)
        rig.quiet(8)
        rig.partial?("hello wor")
        #expect(rig.words.last == "hello wor+")
        rig.speech(1)
        #expect(rig.dictating == [true])
        press(rig)
        #expect(rig.dictating == [true, false])
        await rig.settle()
        #expect(rig.pasted == ["hello world"])
        #expect(rig.pastedInto == ["com.apple.mail"])
        #expect(!rig.micIsOpen)
        #expect(!rig.escape)
        #expect(rig.scheduled == nil)

        rig.flow.keyDown(app: mail, at: 200.2)  // the press that ended it was not the first of two
        rig.flow.keyUp(at: 200.3)
        await rig.settle()
        #expect(rig.dictating == [true, false])
    }

    @Test(arguments: [(0.36, 0.1), (0.1, 0.5)])
    func tapsTooFarApartAreTapsAndATapThenAHoldIsAHold(gap: TimeInterval, held: TimeInterval) async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("held")]
        rig.flow.keyDown(app: mail, at: 100)
        rig.flow.keyUp(at: 100.1)
        rig.flow.keyDown(app: mail, at: 100.1 + gap)
        rig.advance(held)
        await rig.untilMicOpens()
        rig.speech(0.5)
        rig.flow.keyUp(at: 100.1 + gap + held)
        await rig.settle()
        #expect(rig.dictating.last != true)
        #expect(rig.pasted == (held > Dictation.holdThreshold ? ["held"] : []))
        #expect(!rig.micIsOpen)
    }

    @Test func aShortcutWithTheKeyNeitherStartsNorEndsIt() async {
        let rig = VoiceRig.raw()
        for time in [100, 100.2] {              // fn and an arrow, twice
            rig.flow.keyDown(app: mail, at: time)
            rig.flow.keyCancelled()
        }
        #expect(rig.dictating.isEmpty)
        await rig.pressTwice(mail)
        rig.speech(1)
        rig.flow.keyDown(app: mail, at: 150)
        rig.flow.keyCancelled()
        rig.flow.typed()
        #expect(rig.dictating == [true])
        #expect(rig.micIsOpen)
    }

    @Test func refusedItIsOverAtOnce() async {
        let rig = VoiceRig.raw()
        rig.problems = [.secureInput]
        await rig.pressTwice(mail)
        #expect(rig.notices == [VoiceProblem.secureInput.notice])
        #expect(rig.dictating.isEmpty && rig.words.isEmpty)
        #expect(rig.flow.hold == nil)
        #expect(!rig.micIsOpen && !rig.escape)
    }

    enum End: CaseIterable { case wordless, limit, deaf }

    /// Nobody will let go of a key: it has to end altogether, and the rest of the sentence is not for the chat.
    @Test(arguments: End.allCases) func byItselfItEndsForGoodAndIsTyped(_ end: End) async {
        let rig = await VoiceRig.listening()
        rig.quiet(0.5)
        rig.transcripts = [.success("so far"), .success("What time is it?")]
        await rig.pressTwice(mail)
        rig.speech(1)
        rig.partial?("so far")
        switch end {
        case .wordless:                         // a fan, a television in another room: loud, and not a word
            rig.speech(59)
            #expect(rig.dictating == [true])
            rig.partial?("so far")              // the same words are not new ones
            rig.speech(1.2)
        case .limit:
            for index in 0..<20 {
                rig.partial?("so far \(index)")
                rig.speech(30)
            }
        case .deaf:
            rig.micProblem = .noMicrophone
            await rig.loseMic()
        }
        #expect(rig.dictating == [true, false])
        #expect(rig.flow.hold == nil)
        rig.speech(0.5)
        await rig.settle()
        #expect(rig.pasted == ["so far"])
        #expect(rig.sent.isEmpty)
        #expect(!rig.escape)
        guard end != .deaf else { return #expect(!rig.micIsOpen) }
        rig.quiet(1.1)
        await rig.utter()                       // hands-free listens again
        #expect(rig.sent == ["What time is it?"])
    }

    @Test func aHoldMayBeSilentForAsLongAsTheKeyIsDown() async {
        let rig = VoiceRig.raw()
        await rig.press(mail)
        rig.quiet(90)
        #expect(rig.dictating == [true])
    }

    @Test func theScreenGoingDarkTypesWhatWasSaid() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("two minutes of it")]
        await rig.pressTwice(mail)
        rig.speech(1)
        rig.flow.leave()
        await rig.settle()
        #expect(rig.pasted == ["two minutes of it"])
        #expect(!rig.micIsOpen && !rig.escape)
        #expect(rig.scheduled == nil)
    }

    @Test func anotherKeyInTheSettingsDropsIt() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("should never appear")]
        await rig.pressTwice(mail)
        rig.speech(1)
        rig.flow.keyChanged()
        await rig.settle()
        #expect(rig.dictating == [true, false])
        #expect(rig.pasted.isEmpty)
        #expect(!rig.micIsOpen && !rig.escape)
    }

    @Test func aNoInItIsNotAnAnswerToHisHands() async {
        let rig = VoiceRig.raw()
        await rig.pressTwice(mail)
        rig.speech(1)
        rig.ask()
        rig.partial?("no")
        #expect(rig.cancels == 0)
        #expect(rig.words.last == "no+")
    }

    // MARK: Esc

    @Test(arguments: [false, true]) func escDropsWhatIsBeingSaid(tapped: Bool) async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("should never appear")]
        #expect(!rig.escape)
        if tapped { await rig.pressTwice(mail) } else { await rig.press(mail) }
        #expect(rig.escape)
        rig.speech(1)
        rig.flow.cancelDictation()
        #expect(rig.dictating == [true, false])
        #expect(rig.sessions.first?.cancelled == true)
        if !tapped { rig.flow.keyUp(at: 102) }
        await rig.settle()
        #expect(rig.pasted.isEmpty && rig.notices.isEmpty)
        #expect(!rig.micIsOpen && !rig.escape)
    }

    @Test func escDropsWhatIsStillBecomingText() async {
        let rig = VoiceRig.raw()
        rig.slowTranscripts = true
        rig.transcripts = [.success("should never appear")]
        await rig.hold(1, into: mail)
        #expect(rig.escape)
        rig.flow.cancelDictation()
        #expect(!rig.escape)
        await rig.settle()
        #expect(rig.pasted.isEmpty && rig.notices.isEmpty)
    }

    @Test(.timeLimit(.minutes(1))) func escDropsWhatIsBeingTidiedAndTheNextOneDoesNotWaitForIt() async {
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let rig = VoiceRig(llm: VoiceTestLLM { _ in
            for await _ in gate {}
            return LLMReply(turn: LLMAssistantTurn(text: "tidied"), stop: .end)
        })
        rig.transcripts = [.success("dropped"), .success("kept")]
        await rig.hold(1, into: mail)
        while rig.statuses.isEmpty { await Task.yield() }
        #expect(rig.escape)
        rig.flow.cancelDictation()
        #expect(!rig.escape)
        rig.store.update { $0.dictationTidy = false }
        await rig.hold(1, into: mail)
        while rig.pasted.isEmpty { await Task.yield() }
        open.finish()
        await rig.settle()
        #expect(rig.pasted == ["kept"])
    }

    // MARK: The text

    @Test func aLongTextGetsMoreTimeToBeTidied() {
        let request = Dictation.request(heard: String(repeating: "слово ", count: 1500), app: nil)
        #expect(request.maxTokens == 9000)
        #expect(request.timeout == 45)
    }

    @Test func theIslandShowsTheEndOfItUntilItIsOver() {
        let rig = IslandRig()
        rig.act { $0.dictated("too early", stays: false) }
        #expect(rig.snapshot.dictation == nil)
        rig.act { $0.setDictating(true); $0.dictated(" ", stays: false) }
        #expect(!rig.snapshot.isOpen)           // nothing to read, and the key is down
        rig.act { $0.dictated("", stays: true) }
        #expect(rig.snapshot.dictation == DictationSnapshot(text: "", stays: true))
        rig.act { $0.dictated("hello", stays: true) }
        #expect(rig.snapshot.dictation?.text == "hello" && rig.snapshot.isOpen)
        rig.act { $0.setDictating(false) }
        #expect(rig.snapshot.dictation == nil)
    }

    @Test func theBeginningOfALongTextMovesOnlyNowAndThen() {
        let words = (0..<400).map { "word\($0)" }
        #expect(Island.Text.tail(words.prefix(20).joined(separator: " ")) == words.prefix(20).joined(separator: " "))
        var starts: Set<String> = []
        for count in 1...400 {
            let whole = words.prefix(count).joined(separator: " "), tail = Island.Text.tail(whole)
            #expect(tail.count <= 602 && whole.hasSuffix(tail.drop { $0 == "…" }))
            starts.insert(String(tail.prefix(12)))
        }
        #expect(starts.count < 12 + 5)          // five words fit into twelve letters only one by one
    }
}
