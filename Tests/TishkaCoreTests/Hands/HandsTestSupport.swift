import Foundation
import Testing
@testable import TishkaCore

// MARK: - A model that says what the test tells it to

final class HandsScriptedLLM: LLMClient, @unchecked Sendable {
    enum Step {
        case reply(LLMReply)
        case fail(any Error)
        /// Never answers: only a cancel ends it.
        case hang
    }

    private let lock = NSLock()
    private var script: [Step] = []
    private var seen: [LLMRequest] = []
    private var checks: [LLMRequest] = []
    private var caps = LLMCapabilities(provider: .claude, images: true, tools: true)
    private var check: Step = .reply(.says(#"{"consequential": false, "question": ""}"#))
    private var hook: (@Sendable (Int) async -> Void)?
    private var checking: (@Sendable () async -> Void)?

    func capabilities() async -> LLMCapabilities { lock.withLock { caps } }

    func complete(_ request: LLMRequest, onText: (@Sendable (String) -> Void)?) async throws -> LLMReply {
        let (step, wait): (Step, (@Sendable () async -> Void)?) = lock.withLock {
            if request.tier == .fast {
                checks.append(request)
                return (check, checking)
            }
            seen.append(request)
            let number = seen.count
            return (script.isEmpty ? .reply(.says("Done.")) : script.removeFirst(), hook.map { hook in { @Sendable in await hook(number) } })
        }
        await wait?()
        switch step {
        case .reply(let reply): return reply
        case .fail(let error): throw error
        case .hang:
            try await Task.sleep(for: .seconds(600))
            throw CancellationError()
        }
    }

    /// The step requests so far (strong tier), in order.
    var requests: [LLMRequest] { lock.withLock { seen } }
    /// The quick-check requests so far (fast tier).
    var quickChecks: [LLMRequest] { lock.withLock { checks } }
    func then(_ steps: Step...) { lock.withLock { script += steps } }
    func can(images: Bool = true, tools: Bool = true, problem: String? = nil) {
        lock.withLock { caps = LLMCapabilities(provider: .apple, images: images, tools: tools, problem: problem) }
    }
    /// What the quick check answers from now on.
    func quickCheck(_ step: Step) { lock.withLock { check = step } }
    /// Runs before step request `n` (1-based) is answered.
    func before(_ hook: @escaping @Sendable (Int) async -> Void) { lock.withLock { self.hook = hook } }
    /// Runs before the quick check is answered.
    func duringCheck(_ hook: @escaping @Sendable () async -> Void) { lock.withLock { checking = hook } }

    /// The text of step request `n` (1-based).
    func text(_ n: Int) -> String {
        guard case .user(let parts)? = requests[n - 1].messages.first else { return "" }
        return parts.compactMap { if case .text(let text) = $0 { return text }; return nil }.joined(separator: "\n\n")
    }
    /// How many pictures step request `n` carried.
    func images(_ n: Int) -> Int {
        guard case .user(let parts)? = requests[n - 1].messages.first else { return 0 }
        return parts.filter { if case .jpeg = $0 { return true }; return false }.count
    }
}

extension LLMReply {
    /// A reply that only talks: the task is over.
    static func says(_ text: String) -> LLMReply { LLMReply(turn: LLMAssistantTurn(text: text), stop: .end) }
    /// A reply that calls tools.
    static func calls(_ calls: [(String, JSONValue)], text: String = "", stop: Stop = .toolUse) -> LLMReply {
        let made = calls.enumerated().map { LLMToolCall(id: "call\($0.offset)", name: $0.element.0, arguments: $0.element.1) }
        return LLMReply(turn: LLMAssistantTurn(text: text, toolCalls: made), stop: stop)
    }
}

extension HandsScriptedLLM.Step {
    static func says(_ text: String) -> Self { .reply(.says(text)) }
    static func calls(_ calls: (String, JSONValue)..., text: String = "", stop: LLMReply.Stop = .toolUse) -> Self {
        .reply(.calls(calls, text: text, stop: stop))
    }
}

// MARK: - A clock the test moves

final class ManualClock: HandsClock, @unchecked Sendable {
    private let lock = NSLock()
    private var time = Date(timeIntervalSince1970: 1_800_000_000)
    private var sleepers: [UUID: (deadline: Date, wake: CheckedContinuation<Void, any Error>)] = [:]

    var now: Date { lock.withLock { time } }

    func sleep(until deadline: Date) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (wake: CheckedContinuation<Void, any Error>) in
                let already: Result<Void, any Error>? = lock.withLock {
                    if Task.isCancelled { return .failure(CancellationError()) }
                    if time >= deadline { return .success(()) }
                    sleepers[id] = (deadline, wake)
                    return nil
                }
                if let already { wake.resume(with: already) }
            }
        } onCancel: {
            lock.withLock { sleepers.removeValue(forKey: id) }?.wake.resume(throwing: CancellationError())
        }
    }

    func advance(by seconds: TimeInterval) {
        let due = lock.withLock {
            time += seconds
            let due = sleepers.filter { $0.value.deadline <= time }
            for id in due.keys { sleepers[id] = nil }
            return due
        }
        for sleeper in due.values { sleeper.wake.resume() }
    }

    /// When each sleeper wakes, as seconds from now, soonest first.
    var waits: [TimeInterval] { lock.withLock { sleepers.values.map { $0.deadline.timeIntervalSince(time) }.sorted() } }
}

// MARK: - A Mac that only writes down what was asked of it

@MainActor final class FakeDesktop: HandsDesktop {
    var granted = SetupState(accessibility: true, screen: true)
    var requested: [SetupState] = []
    /// 2 pt per px: a 1024 x 576 screenshot.
    var screenSize = CGSize(width: 2048, height: 1152)
    var front: HandsApp? = HandsApp(name: "TextEdit", bundleID: "com.apple.TextEdit", pid: 10)
    var active: HandsApp?
    var running: [HandsApp] = []
    /// What each app shows, by name.
    var lists: [String: HandsScreen] = [:]
    var reads: [String] = []
    /// What is under a click.
    var hit: (CGPoint) -> HandsTarget? = { _ in nil }
    /// What has the keyboard.
    var focus: HandsTarget?
    /// Whether an app moves the keyboard when it is asked to. It answers "done" either way.
    var movesFocus = true
    /// What element #n has become since the list was read; nil: it is gone.
    var became: [Int: HandsTarget?] = [:]
    /// Tishka's own window gives the keyboard back when it is asked to.
    var letsGo = true
    var freed = 0
    var inspected: [CGPoint?] = []
    var pointer = CGPoint(x: 7, y: 9)
    var pointed: [CGPoint] = []
    /// Runs while the drop is on its way there.
    var whilePointing: () -> Void = {}
    var shots: [CGRect?] = []
    var shotFails = false
    var inputs: [HandsInput] = []
    var refuse: (HandsInput) -> String? = { _ in nil }
    var opened: [OpenPlace] = []
    var opens: HandsApp?
    /// What `open` names comes to the front at once. A slow launch does not.
    var opensAtOnce = true
    var whileOpening: () -> Void = {}
    /// Paths that exist on no Mac, so that nothing here depends on the one the tests run on.
    var installed: [String: String] = ["Safari": "/Applications/Test Safari.app", "Notes": "/System/Applications/Test Notes.app"]
    var quitted: [String] = []
    var clip = HandsClipboard(text: "", change: 0)
    var began = 0, ended = 0
    var said: [String] = []
    var onStop: (@MainActor () -> Void)?
    /// Runs inside `perform`, before it returns: the place to stop a task mid-action.
    var during: (HandsInput) async throws -> Void = { _ in }

    func permissions() -> SetupState { granted }
    func requestPermissions(_ state: SetupState) { requested.append(state) }
    func frontApp() -> HandsApp? { front }
    func activate(_ app: HandsApp) async -> Bool {
        guard running.isEmpty || running.contains(where: { $0.isSame(as: app) }) else { return false }
        active = app
        front = app
        return true
    }
    func elements(of app: HandsApp) async -> HandsScreen {
        reads.append(app.name)
        listed = lists[app.name] ?? HandsScreen()
        return listed
    }
    private var listed = HandsScreen()
    func inspect(at point: CGPoint?) async -> HandsTarget? {
        inspected.append(point)
        return point.map(hit) ?? focus
    }
    func inspect(element id: Int) async -> HandsTarget? {
        if let now = became[id] { return now }
        let element = listed.elements[id - 1]
        return HandsTarget(role: element.role, subrole: element.subrole, name: element.name)
    }
    func freeKeyboard() async -> Bool {
        freed += 1
        return letsGo
    }
    func screenshot(region: CGRect?, longEdge: Int) async throws -> HandsShot {
        if shotFails { throw HandsError("no picture") }
        shots.append(region)
        let size = region?.size ?? screenSize
        let scale = Double(longEdge) / Double(max(size.width, size.height))
        return HandsShot(jpeg: Data([0xFF, 0xD8, 0xFF, UInt8(shots.count)]),
                         size: CGSize(width: (Double(size.width) * scale).rounded(), height: (Double(size.height) * scale).rounded()))
    }
    func perform(_ input: HandsInput) async throws {
        if let reason = refuse(input) { throw HandsError(reason) }
        try await during(input)
        inputs.append(input)
        if case .focus(let id) = input, movesFocus { focus = await inspect(element: id) }
    }
    func open(_ place: OpenPlace) async throws -> HandsApp? {
        opened.append(place)
        if let opens, opensAtOnce { front = opens }
        whileOpening()
        return opens
    }
    func locateApp(_ name: String) async -> String? {
        AppMatch.pick(name.hasSuffix(".app") ? String(name.dropLast(4)) : name, among: installed.map { ($0.key, $0.value) })
    }
    func runningApps() -> [HandsApp] { running }
    func quit(_ app: HandsApp) -> Bool {
        quitted.append(app.name)
        running.removeAll { $0.isSame(as: app) }
        return true
    }
    func clipboard() -> HandsClipboard { clip }
    var clipboardChange: Int { clip.change }
    func point(at point: CGPoint) async {
        pointed.append(point)
        whilePointing()
    }
    func begin(onStop: @escaping @MainActor () -> Void) {
        began += 1
        self.onStop = onStop
    }
    func end() { ended += 1 }
    func say(_ text: String) { said.append(text) }
}

@MainActor final class FakeMac: MacSystem {
    var text: [String] = []
    var codes: [String] = []
    var copied: [String] = []
    var calls: [String] = []
    var disks = 0
    var listening: [[PortListener]] = []
    var stopped: [Int32] = []
    var fails = false
    var userName = "me"
    var ownPID: Int32 = 4242

    private func note(_ call: String) throws {
        if fails { throw CocoaError(.fileNoSuchFile) }
        calls.append(call)
    }
    func lockScreen() async throws { try note("lock") }
    func screenText() async throws -> [String] { try note("text"); return text }
    func screenCodes() async throws -> [String] { try note("codes"); return codes }
    func copy(_ text: String) { copied.append(text) }
    func sleepDisplay() async throws { try note("sleep") }
    func emptyTrash() async throws { try note("trash") }
    func ejectAll() async throws -> Int { try note("eject"); return disks }
    func setDarkMode(_ on: Bool?) async throws { try note("dark \(on.map(String.init) ?? "toggle")") }
    func setDesktopIcons(shown: Bool) async throws { try note("icons \(shown)") }
    /// Each call takes the next list; the last one repeats.
    func listeners(on port: Int) async throws -> [PortListener] {
        try note("port \(port)")
        return listening.count > 1 ? listening.removeFirst() : listening.first ?? []
    }
    func terminate(_ pid: Int32) { stopped.append(pid) }
}

// MARK: - Everything wired together

@MainActor final class Rig {
    let llm = HandsScriptedLLM()
    let desktop = FakeDesktop()
    let mac = FakeMac()
    let clock = ManualClock()
    var works: [WorkStatus?] = []
    var events: [IslandEvent] = []
    /// Answers given at once, in order, to the questions as they come. None left: the question waits.
    var answers: [Bool] = []
    /// Runs when a question arrives and no answer is queued. Unless a test says otherwise, the answer is no.
    var onQuestion: (ConfirmRequest) -> Void = { _ in }
    /// Runs inside every event, and inside every change of what he is doing.
    var during: () -> Void = {}
    /// The real island, for the tests that want one. Then the answers come from it.
    private(set) var island: Island?
    private(set) var engine: HandsEngine!

    init(home: String = "/Users/me") {
        onQuestion = { [unowned self] in engine.answer($0.id, approved: false) }
        engine = HandsEngine(llm: llm, desktop: desktop, mac: mac,
                             work: { [unowned self] in
                                 works.append($0)
                                 island?.setWork($0)
                                 during()
                             },
                             post: { [unowned self] in heard($0) },
                             clock: clock, home: home, pauses: .none)
    }

    /// Wires him to a real island, the way the app does.
    func onIsland() -> Island {
        let island = Island(now: { [clock] in clock.now })
        island.effects.answerConfirm = { [unowned self] in engine.answer($0, approved: $1) }
        island.effects.stopHands = { [unowned self] in engine.stop() }
        self.island = island
        return island
    }

    private func heard(_ event: IslandEvent) {
        events.append(event)
        island?.post(event)
        during()
        guard let confirm = event.confirm, island == nil else { return }
        if answers.isEmpty { onQuestion(confirm) } else { engine.answer(confirm.id, approved: answers.removeFirst()) }
    }

    /// The answer to an instant command, as he reads it.
    func tell(_ text: String) async -> String? { await engine.instant(text)?.text }

    /// Every question asked so far.
    var questions: [String] { events.filter { $0.confirm != nil }.compactMap(\.text) }
    /// The status lines so far.
    var statuses: [String] { events.filter { $0.mood == .working }.compactMap(\.text) }
    var last: IslandEvent? { events.last }

    /// A list of one front window with these elements.
    func show(_ elements: [HandsElement], app: String = "TextEdit", windows: [HandsWindow]? = nil) {
        desktop.lists[app] = HandsScreen(elements: elements, windows: windows ?? [HandsWindow(app: app, title: "", front: true)])
    }

    /// Waits for something another task does. Fails the test when it never happens.
    func eventually(_ what: Comment, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async {
        for _ in 0..<4000 where !condition() {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(condition(), what, sourceLocation: sourceLocation)
    }
}

func button(_ id: Int, _ name: String, window: Int = 0, role: String = "AXButton") -> HandsElement {
    HandsElement(id: id, window: window, role: role, name: name, frame: CGRect(x: 100 * id, y: 40, width: 60, height: 20))
}

func field(_ id: Int, _ name: String, window: Int = 0) -> HandsElement {
    HandsElement(id: id, window: window, role: "AXTextField", name: name, frame: CGRect(x: 0, y: 30 * id, width: 90, height: 20))
}

/// Five plain buttons: enough of a list that a step needs no screenshot.
let fiveButtons = (1...5).map { button($0, "Item \($0)") }

let mail = HandsApp(name: "Mail", bundleID: "com.apple.mail", pid: 30)
let terminal = HandsTarget(role: "AXTextArea", name: "shell", app: "Terminal", appID: "com.apple.Terminal")

/// Tool calls as a model writes them, every argument present.
enum Tool {
    static func click(_ x: Int, _ y: Int, button: String = "left", count: Int = 1, modifiers: String = "") -> (String, JSONValue) {
        ("click", ["x": JSONValue(x), "y": JSONValue(y), "button": .string(button), "count": JSONValue(count), "modifiers": .string(modifiers), "say": ""])
    }
    static func drag(_ fromX: Int, _ fromY: Int, _ toX: Int, _ toY: Int) -> (String, JSONValue) {
        ("drag", ["from_x": JSONValue(fromX), "from_y": JSONValue(fromY), "to_x": JSONValue(toX), "to_y": JSONValue(toY), "modifiers": "", "say": ""])
    }
    static func key(_ keys: String, times: Int = 1) -> (String, JSONValue) { ("key", ["keys": .string(keys), "repeat": JSONValue(times), "say": ""]) }
    static func type(_ text: String) -> (String, JSONValue) { ("type", ["text": .string(text), "say": ""]) }
    static func press(_ element: Int) -> (String, JSONValue) { ("press_element", ["element": JSONValue(element), "say": ""]) }
    static func typeInto(_ element: Int, _ text: String) -> (String, JSONValue) {
        ("type_into", ["element": JSONValue(element), "text": .string(text), "say": ""])
    }
    static func ask(_ question: String) -> (String, JSONValue) { ("ask_user", ["question": .string(question)]) }
    static func open(_ target: String) -> (String, JSONValue) { ("open", ["target": .string(target), "say": ""]) }
    static func quit(_ app: String) -> (String, JSONValue) { ("quit_app", ["app": .string(app), "say": ""]) }
    static func wait(_ seconds: Double) -> (String, JSONValue) { ("wait", ["seconds": JSONValue(seconds), "say": ""]) }
    static let screenshot: (String, JSONValue) = ("screenshot", ["say": ""])
}
