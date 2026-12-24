import AppKit
import AVFoundation
import Foundation
import Testing
@testable import TishkaCore
@testable import TishkaKit

/// `Voice` with a real island and a real timer, but no microphone, recogniser, sound or keyboard:
/// those effects are swapped for notes before anything is started.
@MainActor @Suite struct VoiceShellTests {
    /// A chat that takes a message and is told by the test what to answer.
    private final class Chat: ChatPort {
        var sent: [String] = []
        var isBusy = false
        private var onText: (@MainActor (String) -> Void)?
        private var onEnd: (@MainActor () -> Void)?
        func send(_ text: String, onText: (@MainActor (String) -> Void)?, onEnd: (@MainActor () -> Void)?) {
            sent.append(text)
            isBusy = true
            self.onText = onText
            self.onEnd = onEnd
        }
        func cancel() {}
        func reply(_ text: String) { onText?(text) }
        func end() {
            isBusy = false
            onEnd?()
        }
    }

    private struct NoModel: LLMClient {
        func capabilities() async -> LLMCapabilities { LLMCapabilities(provider: .claude, images: false, tools: false) }
        func complete(_ request: LLMRequest, onText: (@Sendable (String) -> Void)?) async throws -> LLMReply {
            throw LLMError(kind: .noKey, provider: .claude, message: "no model in tests")
        }
    }

    private final class Words: TranscriptSession {
        let text: String
        init(_ text: String) { self.text = text }
        func feed(_ frame: [Float]) {}
        func finish() async -> Result<String, VoiceProblem> { .success(text) }
        func cancel() {}
    }

    private final class Clock { var now = Date(timeIntervalSince1970: 1_000_000) }

    private let clock = Clock()
    private let island: Island
    private let settings = SettingsStore(file: nil)
    private let chat = Chat()
    private let voice: Voice

    init() {
        // No key monitor in tests: the real keyboard is nobody's business here.
        settings.update { $0.dictation = false }
        island = Island(now: { [clock] in clock.now })
        voice = Voice(island: island, settings: settings, chat: chat, llm: NoModel())
        voice.flow.effects.problem = { _ in nil }
        voice.flow.effects.openMic = { nil }
        voice.flow.effects.closeMic = {}
        voice.flow.effects.say = { _ in }
    }

    /// Wait for something that takes a turn of the run loop or two; much longer on a loaded machine.
    private func until(_ happened: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<2000 where !happened() { try? await Task.sleep(nanoseconds: 10_000_000) }
        return happened()
    }

    /// Hands-free is on and "Delete the build folder" is with the chat; what is heard next is `answer`.
    private func working(thenHears answer: String) async {
        var heard = ["Delete the build folder", answer]
        voice.flow.effects.now = { [clock] in clock.now }
        voice.flow.effects.schedule = { _ in }          // this clock is moved by hand
        voice.flow.effects.transcribe = { _ in Words(heard.isEmpty ? "" : heard.removeFirst()) }
        voice.toggleHandsFree()
        await voice.flow.idle()
        await utter()
        #expect(chat.sent == ["Delete the build folder"])
    }

    private func frames(_ count: Int, rms: Double) {
        for _ in 0..<count {
            clock.now += Endpointer.frameMs / 1000
            voice.flow.frame([], rms: rms)
        }
    }

    private func utter() async {
        frames(8, rms: 0.002)
        frames(12, rms: 0.2)
        frames(18, rms: 0.002)
        await voice.flow.idle()
    }

    @Test func theTimerWakesTheFlowAtTheMomentItAskedFor() async {
        settings.update { $0.dictation = true }
        var opened = false
        voice.flow.effects.openMic = {
            opened = true
            return .noMicrophone
        }
        voice.flow.keyDown(app: nil, at: 1)             // nothing but the clock turns a hold into a dictation
        #expect(!opened)
        #expect(await until { opened })
        voice.flow.keyCancelled()
    }

    /// Allow takes a hand. A yes goes nowhere, not to the chat either, and the question stays.
    @Test(arguments: [("Нет.", [false]), ("Да.", [])] as [(String, [Bool])])
    func aQuestionFromHisHandsOpensHisEarsForANoAlone(said: String, reaches: [Bool]) async {
        var answers: [Bool] = []
        island.effects.answerConfirm = { _, approved in answers.append(approved) }
        await working(thenHears: said)
        #expect(voice.flow.recording == nil)            // he waits for the reply and listens to nobody
        island.post(IslandEvent(session: SessionID.hands, mood: .needsYou, text: "Delete it?",
                                confirm: ConfirmRequest(id: "1", deadline: clock.now + 60)))
        #expect(await until { voice.flow.recording != nil })   // told by the island, not by asking it
        #expect(voice.flow.effects.confirmAsked() == clock.now)
        frames(16, rms: 0.002)
        await utter()
        #expect(answers == reaches)
        #expect(chat.sent.count == 1)
        #expect((voice.flow.effects.confirmAsked() == nil) == !reaches.isEmpty)
        #expect(await until { (voice.flow.recording == nil) == !reaches.isEmpty }, "answered, or he listens on")
    }

    @Test func theIslandAndTheFaceKnowWhenHeReadsAloud() async {
        settings.update { $0.speak = true }
        await working(thenHears: "")
        chat.reply("It is noon. ")
        #expect(voice.speaking)
        #expect(island.snapshot.speaking)
        chat.end()
        #expect(voice.speaking)
        voice.flow.speechEnded()
        #expect(!voice.speaking)
        #expect(!island.snapshot.speaking)
    }

    @Test func switchingSpokenRepliesOffStopsHim() async {
        voice.start()
        voice.start()                                   // once is enough: a second call changes nothing
        settings.update { $0.speak = true }
        await working(thenHears: "")
        chat.reply("Once upon a time. ")
        #expect(voice.speaking)
        settings.update { $0.speak = false }
        #expect(!voice.speaking)
    }

    @Test func whenNobodyIsAtTheMacNobodyIsListenedTo() async {
        await working(thenHears: "")
        #expect(voice.handsFree)
        #expect(island.snapshot.handsFree)
        voice.away(true)
        #expect(!voice.handsFree)
        #expect(!island.snapshot.handsFree)
        #expect(!island.snapshot.mic)
        voice.away(false)
        await voice.flow.idle()
        #expect(!voice.handsFree)                       // nothing starts again by itself
    }

    @Test func onWakingTheClockIsLookedAtAtOnce() async {
        await working(thenHears: "")
        var scheduled: [Date?] = []
        voice.flow.effects.schedule = { scheduled.append($0) }
        clock.now += 3600                               // asleep during the minute a reply gets
        voice.away(false)
        #expect(scheduled == [])                        // nothing is pending any more…
        #expect(voice.flow.recording != nil)            // …and he listens again
    }
}

/// The key monitor's reading of events. The events are made here and handed over: none is posted,
/// and nothing is watched.
@MainActor @Suite struct KeyMonitorTests {
    private final class Log { var events: [String] = [] }
    private let log = Log()
    private let monitor = KeyMonitor()

    init() {
        monitor.onDown = { [log] in log.events.append("down \($0)") }
        monitor.onUp = { [log] in log.events.append("up \($0)") }
        monitor.onCancel = { [log] in log.events.append("cancel") }
        monitor.onTyped = { [log] in log.events.append("typed") }
        monitor.key = .fn
    }

    /// An event made here says it comes from this process, as Tishka's own do. The user's come from the system.
    private func fromTheUser(_ event: NSEvent?) throws -> NSEvent {
        let made = try #require(event?.cgEvent)
        made.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
        return try #require(NSEvent(cgEvent: made))
    }
    private func modifier(_ code: UInt16, _ flags: UInt, at time: TimeInterval) throws -> NSEvent {
        try fromTheUser(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: flags), timestamp: time,
                                         windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
    }
    private func key(_ code: UInt16) throws -> NSEvent {
        try fromTheUser(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil,
                                         characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: code))
    }
    private func click(_ type: NSEvent.EventType = .leftMouseDown) -> NSEvent? {
        NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil,
                           eventNumber: 0, clickCount: 1, pressure: 1)
    }
    /// A button of the keyboard that is no key: `state` 10 is down, 11 is up.
    private func media(state: Int, subtype: Int16 = 8) throws -> NSEvent {
        try #require(NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil,
                                        subtype: subtype, data1: state << 8, data2: -1))
    }

    @Test func theKeyGoesDownAndUpAtItsOwnTimes() throws {
        monitor.handle(try modifier(63, 0x80_0000, at: 10))
        monitor.handle(try modifier(63, 0, at: 11.5))
        #expect(log.events == ["down 10.0", "up 11.5"])
    }

    @Test func theRightOptionIsNotTheLeft() throws {
        monitor.key = .rightOption
        monitor.handle(try modifier(58, 0x8_0020, at: 1))
        monitor.handle(try modifier(61, 0x8_0040, at: 2))
        monitor.handle(try modifier(61, 0, at: 3))
        #expect(log.events == ["down 2.0", "up 3.0"])
    }

    @Test func anotherKeyEndsAHoldButNotHisOwnNorTheGlobesEcho() throws {
        monitor.handle(try modifier(63, 0x80_0000, at: 1))
        let paste = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true))
        paste.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
        paste.setIntegerValueField(.eventSourceUserData, value: Paster.tag)
        monitor.handle(try #require(NSEvent(cgEvent: paste)))
        monitor.handle(try key(179))                    // what a tap of the Globe key sends after itself
        #expect(log.events == ["down 1.0"])
        monitor.handle(try key(123))
        #expect(log.events == ["down 1.0", "cancel"])
        monitor.handle(try key(0))
        #expect(log.events.last == "typed")
    }

    @Test func aMediaKeyEndsAHoldAndIsNothingByItself() throws {
        monitor.handle(try media(state: 10))
        monitor.handle(try modifier(63, 0x80_0000, at: 1))
        monitor.handle(try media(state: 11))            // let go of
        monitor.handle(try media(state: 10, subtype: 7))   // something else the system says
        #expect(log.events == ["down 1.0"])
        monitor.handle(try media(state: 10))
        #expect(log.events == ["down 1.0", "cancel"])
    }

    @Test func aClickMovesTheCaretButDoesNotEndAHold() throws {
        monitor.handle(try #require(click()))           // his own hands clicked
        #expect(log.events.isEmpty)
        monitor.handle(try fromTheUser(click()))
        #expect(log.events == ["typed"])
        monitor.handle(try modifier(63, 0x80_0000, at: 1))
        monitor.handle(try fromTheUser(click()))
        monitor.handle(try fromTheUser(click(.leftMouseUp)))
        monitor.handle(try modifier(63, 0, at: 2))
        #expect(log.events == ["typed", "down 1.0", "typed", "up 2.0"])
    }

    @Test func aKeyHeldAsTheScreenLockedIsForgotten() throws {
        monitor.handle(try modifier(63, 0x80_0000, at: 1))
        monitor.forget()                                // its release goes to the login window
        monitor.handle(try modifier(63, 0x80_0000, at: 100))
        #expect(log.events == ["down 1.0", "down 100.0"])
    }
}

/// The queue of sentences, on a synthesiser that makes no sound.
@MainActor @Suite struct SpeakerTests {
    private final class Mute: AVSpeechSynthesizer {
        var given: [AVSpeechUtterance] = []
        var stops = 0
        override func speak(_ utterance: AVSpeechUtterance) { given.append(utterance) }
        override func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool {
            stops += 1
            return true
        }
    }
    private final class Ends { var count = 0 }

    private let mute = Mute()
    private let ends = Ends()
    private let speaker = Speaker()

    init() {
        speaker.synthesizer = mute
        speaker.onEnd = { [ends] in ends.count += 1 }
    }

    private func say(_ sentence: String) { speaker.say(sentence, chosen: "", fallback: "en-US") }
    /// The callbacks hop to the main actor; so does this, after them.
    private func settle() async { await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } } }

    @Test func theEndIsReportedOnceAfterTheLastSentence() async {
        say("Hello.")
        say("How are you?")
        #expect(mute.given.map(\.speechString) == ["Hello.", "How are you?"])
        #expect(mute.delegate === speaker)
        speaker.speechSynthesizer(mute, didFinish: mute.given[0])
        await settle()
        #expect(ends.count == 0)
        speaker.speechSynthesizer(mute, didCancel: mute.given[1])   // however it ended
        await settle()
        #expect(ends.count == 1)
    }

    @Test func afterAStopNothingIsReported() async {
        say("Once upon a time.")
        speaker.stop()
        #expect(mute.stops == 1)
        speaker.speechSynthesizer(mute, didCancel: mute.given[0])   // the system's own word for the stop
        await settle()
        #expect(ends.count == 0)

        say("Half past nine.")                          // and the next one is not ended by a straggler
        speaker.speechSynthesizer(mute, didFinish: mute.given[0])
        await settle()
        #expect(ends.count == 0)
        speaker.speechSynthesizer(mute, didFinish: mute.given[1])
        await settle()
        #expect(ends.count == 1)
    }

    @Test func aShortSentenceIsSaidInTheLanguageOfItsReply() {
        say("Готово, файл сохранён на рабочем столе.")
        say("OK.")
        #expect(mute.given.map { $0.voice?.language.prefix(2) } == ["ru", "ru"])
    }
}
