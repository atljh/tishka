import Foundation
import Testing
@testable import TishkaCore

/// A model that answers from a script and remembers what it was asked.
final class VoiceTestLLM: LLMClient, @unchecked Sendable {
    private let lock = NSLock()
    private var asked: [LLMRequest] = []
    private let answer: @Sendable (LLMRequest) async throws -> LLMReply

    init(_ answer: @escaping @Sendable (LLMRequest) async throws -> LLMReply) { self.answer = answer }

    /// Replies with `text`, finished normally.
    convenience init(saying text: String, stop: LLMReply.Stop = .end) {
        self.init { _ in LLMReply(turn: LLMAssistantTurn(text: text), stop: stop) }
    }

    /// Never answers, like a network that has stalled; gives up only when cancelled.
    static var stalled: VoiceTestLLM {
        VoiceTestLLM { _ in
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 1_000_000) }
            throw CancellationError()
        }
    }

    var requests: [LLMRequest] { lock.withLock { asked } }

    func capabilities() async -> LLMCapabilities { LLMCapabilities(provider: .claude, images: false, tools: false) }

    func complete(_ request: LLMRequest, onText: (@Sendable (String) -> Void)?) async throws -> LLMReply {
        lock.withLock { asked.append(request) }
        return try await answer(request)
    }
}

/// A recording on its way to text: says what the test tells it to.
@MainActor final class FakeTranscript: TranscriptSession {
    var frames = 0
    var cancelled = false
    var finished = false
    var result: Result<String, VoiceProblem>
    /// The recogniser is slow: `finish()` waits for `deliver()`.
    var slow = false
    private var waiting: CheckedContinuation<Void, Never>?

    init(_ result: Result<String, VoiceProblem>) { self.result = result }

    func feed(_ frame: [Float]) { frames += 1 }
    func cancel() {
        cancelled = true
        deliver()   // with whatever it had: the flow must not count on silence
    }
    func finish() async -> Result<String, VoiceProblem> {
        finished = true
        if slow { await withCheckedContinuation { waiting = $0 } }
        return result
    }
    func deliver() {
        slow = false
        waiting?.resume()
        waiting = nil
    }
}

/// `VoiceFlow` with the world replaced by notes of what it was asked to do.
@MainActor final class VoiceRig {
    let flow: VoiceFlow
    let store = SettingsStore(file: nil)
    var now = Date(timeIntervalSince1970: 1_000_000)
    let llm: VoiceTestLLM

    // What the island was told.
    var handsFree: [Bool] = []
    var dictating: [Bool] = []
    /// What was dictated so far, as the island was told; with a + when it goes on without the key.
    var words: [String] = []
    var escape = false
    var listening: [Bool] = []
    var levels: [Double] = []
    var heard: [String] = []
    var notices: [String] = []
    var statuses: [String] = []
    var reveals = 0
    var speaking: [Bool] = []
    var cancels = 0
    // The island and the chat, as the flow sees them.
    var chatOpen = true
    var confirmPending = false
    var chatBusy = false
    /// His hands are at work for the chat, and what they were told meanwhile.
    var working = false
    var interjected: [String] = []
    var begun: [String] = []
    /// What had been said each time he was to ask the model early.
    var early: [String] = []
    var sent: [String] = []
    private var replies: [(onText: @MainActor (String) -> Void, onEnd: @MainActor () -> Void)] = []
    // The Mac.
    var problems: [VoiceProblem?] = []          // popped by each preflight; empty: no problem
    /// What the user answers each time macOS asks for a permission, in order; then no.
    var grants: [Bool] = []
    var asked: [Permission] = []
    var slowAnswer = false
    private var answerWaiting: CheckedContinuation<Void, Never>?
    var micProblem: VoiceProblem?
    var slowMic = false
    private var micWaiting: CheckedContinuation<Void, Never>?
    var opens = 0, closes = 0
    var micIsOpen = false
    var sessions: [FakeTranscript] = []
    /// What the next recordings will turn out to say, in order; then "".
    var transcripts: [Result<String, VoiceProblem>] = []
    var slowTranscripts = false
    /// Call it to play a recogniser reporting the words so far.
    var partial: (@MainActor @Sendable (String) -> Void)?
    var said: [String] = []
    var stops = 0
    var pasted: [String] = []
    /// The app each text was meant for.
    var pastedInto: [String?] = []
    var pasteProblem: VoiceProblem?
    var watching = false
    var scheduled: Date?

    /// - Parameter modelTimesOut: the tidy-up's time limit is over the moment it starts.
    init(llm: VoiceTestLLM = VoiceTestLLM(saying: ""), modelTimesOut: Bool = false) {
        self.llm = llm
        flow = VoiceFlow(settings: { [store] in store.value }, llm: llm)
        // The closures keep the rig alive on purpose: what the flow started may still be
        // running when a test's body is over.
        var fx = VoiceEffects()
        fx.setHandsFree = { [self] in handsFree.append($0) }
        fx.setDictating = { [self] in dictating.append($0) }
        fx.dictated = { [self] in words.append($0 + ($1 ? "+" : "")) }
        fx.holdEscape = { [self] in escape = $0 }
        fx.setLevel = { [self] in levels.append($0) }
        fx.chatListening = { [self] in listening.append($0) }
        fx.chatHeard = { [self] in heard.append($0) }
        fx.chatNotice = { [self] in notices.append($0) }
        fx.status = { [self] in statuses.append($0) }
        fx.reveal = { [self] in reveals += 1 }
        fx.chatOpen = { [self] in chatOpen }
        fx.setSpeaking = { [self] in speaking.append($0) }
        fx.confirmPending = { [self] in confirmPending }
        fx.cancelConfirm = { [self] in
            cancels += 1
            confirmPending = false
        }
        fx.handsAtWork = { [self] in working }
        fx.chatBusy = { [self] in chatBusy }
        fx.ahead = { [self] in begun.append($0) }
        fx.early = { [self] in early.append($0) }
        fx.interject = { [self] in
            if working { interjected.append($0) }
            return working
        }
        fx.send = { [self] text, onText, onEnd in
            sent.append(text)
            chatBusy = true
            replies.append((onText, onEnd))
        }
        fx.problem = { [self] _ in problems.isEmpty ? nil : problems.removeFirst() }
        fx.allow = { [self] permission in
            asked.append(permission)
            if slowAnswer { await withCheckedContinuation { answerWaiting = $0 } }
            return grants.isEmpty ? false : grants.removeFirst()
        }
        fx.openMic = { [self] in
            opens += 1
            if slowMic { await withCheckedContinuation { micWaiting = $0 } }
            micIsOpen = micProblem == nil
            return micProblem
        }
        fx.closeMic = { [self] in
            closes += 1
            micIsOpen = false
        }
        fx.transcribe = { [self] onPartial in
            let session = FakeTranscript(transcripts.isEmpty ? .success("") : transcripts.removeFirst())
            session.slow = slowTranscripts
            sessions.append(session)
            partial = onPartial
            return session
        }
        fx.say = { [self] in said.append($0) }
        fx.stopSpeaking = { [self] in stops += 1 }
        fx.paste = { [self] text, app in
            if pasteProblem == nil { pasted.append(text) }
            pastedInto.append(app?.bundleID)
            return pasteProblem
        }
        fx.watchKeys = { [self] in watching = $0 }
        fx.now = { [self] in now }
        fx.schedule = { [self] in scheduled = $0 }
        fx.sleep = { _ in
            if !modelTimesOut { try? await Task.sleep(nanoseconds: 3_600_000_000_000) }   // only cancelling ends the wait
        }
        flow.effects = fx
    }

    /// A rig that types what was heard, untouched by any model.
    static func raw() -> VoiceRig {
        let rig = VoiceRig()
        rig.store.update { $0.dictationTidy = false }
        return rig
    }

    /// A rig with hands-free on and the microphone open.
    static func listening() async -> VoiceRig {
        let rig = raw()
        rig.flow.toggleHandsFree()
        await rig.settle()
        return rig
    }

    /// A rig that has been asked something with a click, and reads its replies out loud.
    static func asked(_ transcripts: String...) async -> VoiceRig {
        let rig = raw()
        rig.store.update { $0.speak = true }
        rig.transcripts = (transcripts.isEmpty ? ["Tell me a story"] : transcripts).map { .success($0) }
        await rig.talk()
        await rig.utter()
        return rig
    }

    // MARK: Driving it

    /// The microphone button, and the microphone is open.
    func talk() async {
        flow.talk()
        await settle()
    }

    /// The dictation key goes down and stays down: it is a dictation.
    func press(_ app: FrontApp? = nil) async {
        flow.keyDown(app: app, at: 100)
        advance(Dictation.holdThreshold)
        await untilMicOpens()
    }

    /// The dictation key is tapped twice: it goes on without the key.
    func pressTwice(_ app: FrontApp? = nil) async {
        for time in [100, 100.2] {
            flow.keyDown(app: app, at: time)
            advance(0.1)
            flow.keyUp(at: time + 0.1)
            advance(0.1)
        }
        await untilMicOpens()
    }

    /// The sound goes elsewhere, and the shell has closed the microphone.
    func loseMic() async {
        micIsOpen = false
        flow.micLost()
        await settle()
    }

    /// Tishka's hands ask "May I?".
    func ask() {
        confirmPending = true
        flow.refresh()
    }
    /// Their question is gone: answered by hand, or given up.
    func answered() {
        confirmPending = false
        flow.refresh()
    }

    /// Let everything the flow started run its course.
    func settle() async { await flow.idle() }

    /// The microphone finishes opening (after `slowMic`).
    func finishOpening() async {
        slowMic = false
        micWaiting?.resume()
        micWaiting = nil
        await settle()
    }

    /// macOS shows its question (with `slowAnswer`), and nobody has answered it yet.
    func untilAsked() async {
        for _ in 0..<10_000 where answerWaiting == nil { await Task.yield() }
    }

    /// The user answers it.
    func answerPrompt() async {
        slowAnswer = false
        answerWaiting?.resume()
        answerWaiting = nil
        await settle()
    }

    /// Frames of 64 ms at one loudness, each arriving when it is over.
    func frames(_ count: Int, rms: Double) {
        for _ in 0..<count {
            advance(Endpointer.frameMs / 1000)
            flow.frame([Float](repeating: Float(rms), count: Endpointer.frameSize), rms: rms)
        }
    }
    /// Somebody talks for about this long, with the dips that every voice has.
    func speech(_ seconds: Double) {
        for index in 0..<Int(seconds * 1000 / Endpointer.frameMs) { frames(1, rms: index % 10 == 9 ? 0.004 : 0.2) }
    }
    /// The room, for about this long.
    func quiet(_ seconds: Double) { frames(Int((seconds * 1000 / Endpointer.frameMs).rounded(.up)), rms: 0.002) }

    /// Move the clock, firing the flow's timer whenever it falls due on the way.
    func advance(_ seconds: TimeInterval) {
        let end = now.addingTimeInterval(seconds)
        while let due = scheduled, due <= end {
            now = max(now, due)
            scheduled = nil
            flow.tick()
        }
        now = end
    }

    /// The chat's reply to the latest turn (or to an earlier one, counted from 0): these pieces, then the end.
    func reply(_ pieces: String..., turn: Int? = nil, end: Bool = true) {
        guard let reply = turn.map({ replies[$0] }) ?? replies.last else { return }
        for piece in pieces { reply.onText(piece) }
        if end {
            chatBusy = false
            reply.onEnd()
        }
    }

    /// Somebody says something and stops: the room, speech, then more than a second of pause.
    func utter(_ seconds: Double = 1) async {
        quiet(0.3)
        speech(seconds)
        quiet(1.1)
        await settle()
    }

    /// Let the microphone finish opening without waiting for anything else in flight.
    func untilMicOpens() async {
        for _ in 0..<1000 where flow.mic == .opening { await Task.yield() }
    }

    /// Press the dictation key, hold it for `seconds` while saying something, let go.
    func hold(_ seconds: TimeInterval = 1, into app: FrontApp? = FrontApp(bundleID: "com.apple.TextEdit", name: "TextEdit")) async {
        await press(app)
        quiet(0.3)
        speech(seconds)
        flow.keyUp(at: 100 + Dictation.holdThreshold + seconds)
    }

    /// `hold`, and then everything it set off: the text is typed, or not.
    func dictate(_ seconds: TimeInterval = 1, into app: FrontApp? = FrontApp(bundleID: "com.apple.TextEdit", name: "TextEdit")) async {
        await hold(seconds, into: app)
        await settle()
    }
}
