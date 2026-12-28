import Foundation
import Testing
@testable import TishkaCore

/// Hands that do what a script says and keep what they were asked.
@MainActor final class FakeHands: HandsPort {
    var isBusy = false
    /// The line `instant` answers with, by message; anything else is not an instant command.
    var commands: [String: String] = [:]
    /// What `run` returns, one per call; then "done" with no actions.
    var outcomes: [HandsOutcome] = []
    var picture: Data? = Data([0xFF, 0xD8, 0xFF, 0xE0])
    /// What happens in the middle of a task.
    var whileRunning: () -> Void = {}
    /// `run` and `instant` wait for `stop()`, as a task waiting on the user does.
    var waitsForStop = false
    /// Told to stop, they take their time: until `comeBack()`.
    var slowToStop = false
    var quotesScreen = false, isSeen = false
    private(set) var instants: [String] = []
    private(set) var tasks: [String] = []
    /// The user's words that came with each task, and those that came while one ran.
    private(set) var asked: [String] = [], heard: [String] = []
    /// What was said before each task, as far as it was passed on.
    private(set) var before: [String] = []
    private(set) var looks = 0
    private(set) var stops = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func instant(_ text: String) async -> HandsReply? {
        instants.append(text)
        guard let line = commands[text] else { return nil }
        await pause()
        return HandsReply(line, quotesScreen: quotesScreen, isSeen: isSeen)
    }

    /// What there is to open here.
    var apps: Set<String> = ["notes", "mail", "maps", "заметки", "почту", "карты"]
    func opens(_ text: String) async -> Bool {
        guard case .open(let app, _)? = InstantCommand.opening(text)?.first else { return false }
        return apps.contains(app.lowercased())
    }

    /// What he was to think about before it was all said.
    private(set) var early: [String] = []
    func early(_ text: String, before: String) async { early.append(text) }

    func hear(_ words: String) -> Bool {
        if isBusy { heard.append(words) }
        return isBusy
    }

    /// What he was asked to show, and not to do.
    private(set) var shown: [String] = []

    /// What stands beside the rings.
    var rings: [String] = []

    func show(task: String, asked: String, saying: @escaping @MainActor (String) -> Void) async -> HandsOutcome {
        shown.append(task)
        rings.forEach(saying)
        return await run(task: task, asked: asked, before: "")
    }

    func run(task: String, asked: String, before: String) async -> HandsOutcome {
        tasks.append(task)
        self.asked.append(asked)
        self.before.append(before)
        whileRunning()
        await pause()
        if stops > 0, waitsForStop { return HandsOutcome(state: .stopped, actions: ["Opening Mail"]) }
        return outcomes.isEmpty ? HandsOutcome(state: .done) : outcomes.removeFirst()
    }

    func screenshot() async throws -> Data {
        looks += 1
        guard let picture else { throw HandsError("I can't see your screen.") }
        return picture
    }

    func stop() {
        stops += 1
        if !slowToStop { comeBack() }
    }

    func comeBack() {
        waiting.forEach { $0.resume() }
        waiting = []
    }

    private func pause() async {
        guard waitsForStop, stops == 0 else { return }
        isBusy = true
        await withCheckedContinuation { waiting.append($0) }
        isBusy = false
    }
}

/// What a turn put on the island, in order.
@MainActor final class Screen {
    enum Event: Equatable {
        case heard(String), began, text(String), ended, notice(String)
    }

    /// The user has cut the last reply short.
    private(set) var stopped = false

    private(set) var events: [Event] = []
    var sessions: [SessionActivity] = []

    var surface: ChatSurface {
        ChatSurface(heard: { self.events.append(.heard($0)) }, began: { self.events.append(.began) },
                    append: { self.events.append(.text($0)) }, ended: { self.events.append(.ended); self.stopped = $0 },
                    notice: { self.events.append(.notice($0)) }, recent: { self.sessions })
    }

    /// The reply as the user reads it.
    var reply: String {
        events.reduce(into: "") { text, event in
            if case .text(let piece) = event { text += piece }
            if case .heard = event { text = "" }
        }
    }

    var notices: [String] { events.compactMap { if case .notice(let text) = $0 { return text } else { return nil } } }
}

/// A brain on fakes: nothing of the island, the network or the user's files.
@MainActor struct Chat {
    let brain: Brain
    let llm: ScriptedLLM
    let screen = Screen()
    let hands: FakeHands?
    let spoken = Heard()

    /// - Parameters:
    ///   - router: what stands between him and the model, if anything does.
    ///   - hands: false for a Mac without them (he only talks).
    init(_ llm: ScriptedLLM, through router: LLMClient? = nil, hands: Bool = true) throws {
        self.llm = llm
        self.hands = hands ? FakeHands() : nil
        brain = Brain(llm: router ?? llm, island: Island())
        brain.surface = screen.surface
        brain.hands = self.hands
        let folder = try scratchDirectory()
        brain.soulFile = folder.appendingPathComponent("soul.md")
        brain.meFile = folder.appendingPathComponent("me.md")
        // Thursday 24 December 2026, 13:04 UTC.
        brain.clock = { Date(timeIntervalSince1970: 1_798_117_440) }
    }

    /// Sends a message without waiting for the turn. The counter says how often `onEnd` ran.
    @discardableResult func begin(_ text: String) -> Counter {
        let ends = Counter(), spoken = spoken
        brain.send(text, onText: { spoken.take($0) }, onEnd: { ends.add() })
        return ends
    }

    /// Sends a message and waits for the turn to end. Returns how often `onEnd` ran.
    @discardableResult func say(_ text: String) async -> Int {
        let ends = begin(text)
        await until { ends.count > 0 }
        await settle()
        return ends.count
    }

    /// Waits for something that happens off the main actor. Gives up after a few seconds, so a
    /// broken turn fails its test and does not hang the run.
    func until(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<5000 where !condition() { try? await Task.sleep(nanoseconds: 1_000_000) }
    }

    /// Lets whatever is ready to run on the main actor run (a second `onEnd`, if there were one).
    func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }

    /// The "right now" note of a turn, as the brain writes it.
    func now(mood: AmbientMood = .idle) -> String {
        NowNote.text(at: brain.clock(), mood: mood, sessions: screen.sessions)
    }

    /// The user's turn as the model reads it.
    func turn(_ words: String, mood: AmbientMood = .idle) -> String { "<now>\n\(now(mood: mood))\n</now>\n\n\(words)" }

    /// The requests of the chat itself (not the claims check's).
    var asked: [LLMRequest] { llm.requests.filter { $0.jsonSchema == nil } }
    var checks: [LLMRequest] { llm.requests.filter { $0.jsonSchema != nil } }
}

@MainActor final class Counter {
    private(set) var count = 0
    func add() { count += 1 }
}
