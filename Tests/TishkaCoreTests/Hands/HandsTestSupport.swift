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
    private var check: Step = .reply(.says(#"{"consequential": false}"#))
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
    func can(_ provider: LLMProviderID = .apple, images: Bool = true, tools: Bool = true, problem: String? = nil) {
        lock.withLock { caps = LLMCapabilities(provider: provider, images: images, tools: tools, problem: problem) }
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

    /// Set back by hand. Whoever sleeps goes on for as long as they were to, as with the system's clock.
    func setBack(by seconds: TimeInterval) {
        lock.withLock {
            time -= seconds
            for id in sleepers.keys { sleepers[id]?.deadline -= seconds }
        }
    }

    /// When each sleeper wakes, as seconds from now, soonest first.
    var waits: [TimeInterval] { lock.withLock { sleepers.values.map { $0.deadline.timeIntervalSince(time) }.sorted() } }
}

/// A short wait is over at once, and the clock shows that it went by. What waits for longer, like the limit of a task, waits for good.
final class LeapingClock: HandsClock, @unchecked Sendable {
    private let lock = NSLock()
    private var time = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { time } }
    func sleep(until deadline: Date) async throws {
        try Task.checkCancellation()
        if deadline.timeIntervalSince(now) > 60 { try await Task.sleep(for: .seconds(86_400)) }
        lock.withLock { time = max(time, deadline) }
        await Task.yield()
    }
    /// How long all of it has taken so far, in milliseconds.
    var passed: Int { Int((now.timeIntervalSince1970 - 1_800_000_000) * 1000 + 0.5) }
}

// MARK: - A Mac that only writes down what was asked of it

@MainActor final class FakeDesktop: HandsDesktop {
    var granted = SetupState(accessibility: true, screen: true)
    var requested: [SetupState] = []
    /// 2 pt per px: 1000 x 576 px of a screenshot.
    var screenSize = CGSize(width: 2000, height: 1152)
    private static let textEdit = HandsApp(name: "TextEdit", bundleID: "com.apple.TextEdit", pid: 10)
    var front: HandsApp? = textEdit { didSet { if let front { seen.append(front) } } }
    private var seen = [textEdit]
    /// The user at the mouse and the keyboard.
    var user = HandsUser() { didSet { if user.acts > oldValue.acts { onAct?() } } }
    var active: HandsApp?
    /// How many times an app that runs does not come forward when it is told to.
    var slowToCome = 0
    /// Empty: every app that has been in front, unless he quit it.
    var running: [HandsApp] = []
    /// What each app shows, by name.
    var lists: [String: HandsScreen] = [:]
    var reads: [String] = []
    /// What is under a click.
    var hit: (CGPoint) -> HandsTarget? = { _ in nil }
    /// What has the keyboard.
    var focus: HandsTarget?
    /// The element of the list that has it.
    var focused: Int?
    /// Whether an app moves the keyboard when it is asked to. It answers "done" either way.
    var movesFocus = true
    /// The window's default button, and a menu that is open.
    var button: HandsTarget?, menu: HandsTarget?
    /// Runs while he looks at something, which takes as long as the app needs to answer.
    var whileInspecting: () -> Void = {}
    /// What element #n has become since the list was read; nil: it is gone.
    var became: [Int: HandsTarget?] = [:]
    /// Tishka's own window gives the keyboard back when it is asked to.
    var letsGo = true
    var freed = 0
    var inspected: [CGPoint?] = []
    var pointed: [CGPoint] = []
    /// Where the pointer itself went before he looked, and what that sets off.
    var hovered: [CGPoint] = []
    var whileHovering: () -> Void = {}
    var inPage = false
    /// Runs while the drop is on its way there.
    var whilePointing: () -> Void = {}
    var shots: [CGRect?] = []
    /// What the screenshots show; without one they are only told apart by their number.
    var picture: Data?
    var shotFails = false
    var inputs: [HandsAction] = []
    /// The app each of them was meant for.
    var meant: [String?] = []
    var refuse: (HandsAction) -> String? = { _ in nil }
    var opened: [OpenPlace] = []
    var opens: HandsApp?
    /// What `open` names comes to the front at once. A slow launch does not.
    var opensAtOnce = true
    var whileOpening: () -> Void = {}
    /// Paths that exist on no Mac, so that nothing here depends on the one the tests run on.
    var installed: [String: String] = ["Safari": "/Applications/Test Safari.app", "Notes": "/System/Applications/Test Notes.app"]
    var quitted: [String] = []
    /// What is asked to quit asks back whether to save.
    var asksFirst = false
    var clip = HandsClipboard()
    /// How often its text was read, which the system tells the user about.
    var clipReads = 0
    /// What opens a path. Unless a test says otherwise a name without an ending is a folder, and everything else opens as usual.
    var opener: (String) -> HandsOpener? = { path in
        URL(fileURLWithPath: path).pathExtension.isEmpty ? HandsOpener(name: "Finder", usual: true, folder: true) : HandsOpener(name: "Preview", usual: true)
    }
    var began = 0, ended = 0
    var said: [String] = []
    var onStop: (@MainActor () -> Void)?, onAct: (@MainActor () -> Void)?
    /// Runs inside `perform`, before it returns: the place to stop a task mid-action.
    var during: (HandsAction) async throws -> Void = { _ in }

    func permissions() -> SetupState { granted }
    func requestPermissions(_ state: SetupState) { requested.append(state) }
    func frontApp() -> HandsApp? { front }
    func activate(_ app: HandsApp) async -> Bool {
        guard running.isEmpty && !quitted.contains(app.name) || running.contains(where: { $0.isSame(as: app) }) else { return false }
        if front?.isSame(as: app) != true, slowToCome > 0 {
            slowToCome -= 1
            return false
        }
        active = app
        front = app
        return true
    }
    /// The next look takes until `letGo()`; how many are being taken, and the most there were at once.
    var holdsLook = false
    private(set) var looking = 0, together = 0
    private var held: CheckedContinuation<Void, Never>?
    func letGo() {
        held?.resume()
        held = nil
    }

    func elements(of app: HandsApp, _ look: HandsLook) async -> HandsScreen {
        looking += 1
        together = max(together, looking)
        defer { looking -= 1 }
        if holdsLook {
            holdsLook = false
            await withCheckedContinuation { held = $0 }
        }
        if look == .again {
            compared.append(app.name)
            whileReading()
            return lists[app.name] ?? HandsScreen()
        }
        listed = lists[app.name] ?? HandsScreen()
        switch look {
        case .windows, .again: reads.append(app.name)
        case .toShow: reads.append("\(app.name) and its menus")
        case .called(let name):
            reads.append("\(app.name): \(name.said)")
            keep { name.distance(to: $0.caption) != nil }
            // Up to the first window with something to press in it, as the real one goes.
            if let last = listed.elements.first(where: { $0.role != "AXStaticText" })?.window { keep { $0.window <= last } }
        case .button(let kind):
            reads.append("\(app.name): \(kind)")
            keep { $0.subrole == kind }
        case .tabs: break
        }
        whileReading()
        return listed
    }
    /// Runs when he has read a list.
    var whileReading: () -> Void = {}
    /// The apps he only looked at to compare.
    var compared: [String] = []
    private func keep(_ these: (HandsElement) -> Bool) {
        listed.elements = listed.elements.filter(these).enumerated().map { index, element in
            var element = element
            element.id = index + 1
            return element
        }
    }
    /// The list he goes by: the one he read last.
    private(set) var listed = HandsScreen()
    func inspect(at point: CGPoint?) async -> HandsTarget? {
        inspected.append(point)
        whileInspecting()
        return point.map(hit) ?? focus
    }
    func hasKeyboard(element id: Int) async -> Bool { focused == id }
    /// nil: nobody can tell.
    var allSelected: Bool?
    func isAllSelected() async -> Bool? { allSelected }
    /// Elements that know no press, and whether something else lies over them.
    var covered: [Int: Bool] = [:]
    func clickSpot(of element: Int) async throws -> CGPoint? {
        guard let covered = covered[element] else { return nil }
        if covered { throw HandsError("something else lies there") }
        return await frame(of: element).map { CGPoint(x: $0.midX, y: $0.midY) }
    }
    func defaultButton() async -> HandsTarget? {
        whileAsked()
        return button
    }
    /// Runs while he asks what Return would press.
    var whileAsked: () -> Void = {}
    func openMenu() async -> HandsTarget? { menu }
    func inspect(element id: Int) async -> HandsTarget? {
        if let now = became[id] { return now }
        let element = listed.elements[id - 1]
        nameless -= 1
        return HandsTarget(role: element.role, subrole: element.subrole, name: nameless < 0 ? element.name : nil, value: element.value)
    }
    /// How many times more an element is read without its name.
    var nameless = 0
    func freeKeyboard() async -> Bool {
        freed += 1
        return letsGo
    }
    func screenshot(region: CGRect?, side: Int) async throws -> HandsShot {
        if shotFails { throw HandsError("no picture") }
        shots.append(region)
        let size = region?.size ?? screenSize
        let scale = Double(side) / Double(max(size.width, size.height))
        return HandsShot(jpeg: picture ?? Data([0xFF, 0xD8, 0xFF, UInt8(shots.count)]),
                         size: CGSize(width: (Double(size.width) * scale).rounded(), height: (Double(size.height) * scale).rounded()))
    }
    /// What the board on the screen looks like.
    var board: () -> [UInt8]? = { nil }
    func pixels(of area: CGRect, side: Int) async -> [UInt8]? { board() }
    /// Where the cursor stands in the field that has the keyboard.
    var cursor = TextPlace.end
    func focus(element id: Int, at place: TextPlace) async throws {
        guard movesFocus else { return }
        cursor = place
        focus = await inspect(element: id)
        focused = id
    }
    /// Where element #n is by now, when that is not where the list says; nil: it is gone.
    var moved: [Int: CGRect?] = [:]
    /// Runs while he asks where an element is.
    var whileFraming: () -> Void = {}
    func frame(of element: Int) async -> CGRect? {
        defer { whileFraming() }
        return moved[element] ?? (listed.elements.indices.contains(element - 1) ? listed.elements[element - 1].frame : nil)
    }
    /// The rings so far; how each went: nil while it is up; and whether the one that is up outlives the task.
    var rings: [CGRect] = [], left: [Bool?] = [], stays = false
    /// Where the arrows among them began.
    var arrows: [CGRect] = []
    /// Runs while the drop is on its way to the ring.
    var whileCircling: () -> Void = {}
    func circle(_ ring: HandsRing, _ text: String, stays: Bool) async {
        rings.append(ring.frame)
        if let from = ring.from { arrows.append(from) }
        left.append(nil)
        self.stays = stays
        said.append(text)
        whileCircling()
    }
    func uncircle(pressed: Bool) {
        if left.last == .some(nil) { left[left.count - 1] = pressed }
        stays = false
    }
    func perform(_ action: HandsAction, in app: HandsApp?) async throws {
        if let reason = refuse(action) { throw HandsError(reason) }
        try await during(action)
        inputs.append(action)
        meant.append(app?.name)
        // What he types stands in the field afterwards, and can be read there.
        if let text = action.text, let value = focus?.value {
            focus?.value = switch cursor { case .end: value + text; case .start: text + value; case .replace: text }
            cursor = .end
        }
    }
    func open(_ place: OpenPlace) async throws -> HandsApp? {
        if let why = refuse(.open("")) { throw HandsError(why) }
        opened.append(place)
        if let opens, opensAtOnce { front = opens }
        whileOpening()
        return opens
    }
    func locateApp(_ name: String) async -> String? {
        AppMatch.pick(name.hasSuffix(".app") ? String(name.dropLast(4)) : name, among: installed.map { ($0.key, $0.value) })
    }
    /// The page in front of a browser.
    var web: () -> HandsPage? = { nil }
    func page(of app: HandsApp) async -> HandsPage? { web() }
    func isBrowser(_ app: HandsApp) async -> Bool { ["Safari", "Google Chrome"].contains(app.name) }
    func runningApps() -> [HandsApp] { running.isEmpty ? seen.filter { !quitted.contains($0.name) } : running }
    func quit(_ app: HandsApp) -> Bool {
        if asksFirst { return true }
        quitted.append(app.name)
        running.removeAll { $0.isSame(as: app) }
        if front?.isSame(as: app) == true { front = running.first }
        return true
    }
    func opener(of path: String) async -> HandsOpener? { opener(path) }
    func clipboard(reading: Bool) async -> HandsClipboard {
        if reading { clipReads += 1 }
        return HandsClipboard(change: clip.change, isText: clip.isText, text: reading ? clip.text : nil)
    }
    func hover(at point: CGPoint) -> Bool {
        defer { hovered.append(point) }
        whileHovering()
        return hovered.last != point
    }
    func isPointer(at point: CGPoint) -> Bool { hovered.last == point }
    func isInPage(at point: CGPoint) async -> Bool { inPage }
    func point(at point: CGPoint) {
        pointed.append(point)
        whilePointing()
    }
    func begin(onStop: @escaping @MainActor () -> Void, onAct: @escaping @MainActor () -> Void) {
        began += 1
        (user.acts, user.clicks, user.letters) = (0, 0, 0)   // it counts anew
        (self.onStop, self.onAct) = (onStop, onAct)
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
    var volume: Int? = 40
    func showDesktop() { calls.append("desktop") }
    /// How often there is no window yet.
    var windowless = 0
    /// Runs each time a window is to be put somewhere.
    var whilePlacing: (WindowPlace) -> Void = { _ in }
    func placeWindow(_ place: WindowPlace) async -> Bool {
        whilePlacing(place)
        windowless -= 1
        if windowless < 0 { calls.append("window \(place)") }
        return windowless < 0
    }
    /// Which window is in front.
    var window = 1
    func frontWindow() async -> Int { window }
    func setSound(_ sound: MacCommand.Sound) async throws -> Int? { try note("sound \(sound)"); return volume }
    /// Each call takes the next list; the last one repeats.
    func listeners(on port: Int) async throws -> [PortListener] {
        try note("port \(port)")
        return listening.count > 1 ? listening.removeFirst() : listening.first ?? []
    }
    func terminate(_ pid: Int32) { stopped.append(pid) }
}

// MARK: - Everything wired together

extension HandsPauses {
    static let none: HandsPauses = { var p = HandsPauses(); p.settle = 0; p.hover = 0; p.click = 0; p.afterOpen = 0; p.afterStop = 0; return p }()
}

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

    /// - Parameters:
    ///   - model: a real one, in place of the scripted `llm`.
    ///   - time: a clock that goes by itself, in place of `clock`.
    ///   - pauses: none, unless the test is about them.
    init(home: String = "/Users/me", model: (any LLMClient)? = nil, clock time: (any HandsClock)? = nil, pauses: HandsPauses = .none) {
        onQuestion = { [unowned self] in engine.answer($0.id, approved: false) }
        engine = HandsEngine(llm: model ?? llm, desktop: desktop, mac: mac,
                             work: { [unowned self] in
                                 works.append($0)
                                 island?.setWork($0)
                                 during()
                             },
                             post: { [unowned self] in heard($0) },
                             clock: time ?? clock, home: home, pauses: pauses)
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

    /// He waits for the screen to settle, as a model has asked him to, and looks at it again in a moment.
    var isWaiting: Bool { clock.waits.contains { abs($0 - HandsLimits.comingPoll) < 0.001 } }

    /// Waits for something another task does. Fails the test when it never happens.
    func eventually(_ what: Comment, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async {
        for _ in 0..<4000 where !condition() {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(condition(), what, sourceLocation: sourceLocation)
    }
}

extension HandsEngine {
    /// A task in the user's own words.
    func run(task: String) async -> HandsOutcome { await run(task: task, asked: task) }
}

func button(_ id: Int, _ name: String, window: Int = 0, role: String = "AXButton") -> HandsElement {
    HandsElement(id: id, window: window, role: role, name: name, frame: CGRect(x: 100 * id, y: 40, width: 60, height: 20))
}

/// - Parameter value: what stands in it; nil when the app does not say.
func field(_ id: Int, _ name: String, window: Int = 0, value: String? = nil) -> HandsElement {
    HandsElement(id: id, window: window, role: "AXTextField", name: name, value: value, frame: CGRect(x: 0, y: 30 * id, width: 90, height: 20))
}

/// Five plain links, which need no question and no check: enough of a list that a step needs no screenshot.
let fiveLinks = (1...5).map { button($0, "Item \($0)", role: "AXLink") }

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
    static func typeInto(_ element: Int, _ text: String, _ place: String = "end") -> (String, JSONValue) {
        ("type_into", ["element": JSONValue(element), "place": .string(place), "text": .string(text), "say": ""])
    }
    static func ask(_ question: String) -> (String, JSONValue) { ("ask_user", ["question": .string(question)]) }
    static func done(_ result: String) -> (String, JSONValue) { ("done", ["result": .string(result)]) }
    static func open(_ target: String) -> (String, JSONValue) { ("open", ["target": .string(target), "say": ""]) }
    static func quit(_ app: String) -> (String, JSONValue) { ("quit_app", ["app": .string(app), "say": ""]) }
    static func wait(_ seconds: Double) -> (String, JSONValue) { ("wait", ["seconds": JSONValue(seconds), "say": ""]) }
    static let screenshot: (String, JSONValue) = ("screenshot", ["say": ""])
    static func show(_ element: Int, _ text: String = "Press this", last: Bool = false) -> (String, JSONValue) {
        ("show_element", ["element": JSONValue(element), "text": .string(text), "last": .bool(last)])
    }
    static func showArea(_ left: Int, _ top: Int, _ right: Int, _ bottom: Int, _ text: String = "Press this", last: Bool = false) -> (String, JSONValue) {
        ("show_area", ["left": JSONValue(left), "top": JSONValue(top), "right": JSONValue(right), "bottom": JSONValue(bottom),
                       "text": .string(text), "last": .bool(last)])
    }
}
