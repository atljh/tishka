import Foundation
import Testing
@testable import TishkaCore

/// An island on a clock the test moves, with everything it asks of the world written down.
///
/// Time passes only the way the shell lets it pass: by calling `tick()` at the moment the island
/// last asked for, and at no other. On the way the rig checks the promise behind that: a tick the
/// island did not ask for finds nothing to do, so nothing was due earlier than it said.
@MainActor
final class IslandRig {
    /// On a full minute, which is as exact as the state file keeps the time of a session's last word.
    nonisolated static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }
    private let clock: Clock

    let island: Island
    /// What the island asked for since `take()` was last called, in order (the schedule apart).
    private(set) var asked: [Island.Effect] = []
    /// When the island last said it needs `tick()`.
    private(set) var next: Date?
    /// How often the island had to be called for time alone.
    private(set) var ticks = 0

    /// Something of the snapshot to keep a diary of: each change is written down with the second it happened.
    var watch: ((IslandSnapshot) -> String)? { didSet { diary = []; watched = nil; note() } }
    private(set) var diary: [String] = []
    private var watched: String?

    var now: Date { clock.now }
    /// Seconds since the test began.
    var second: TimeInterval { now.timeIntervalSince(Self.start) }
    var snapshot: IslandSnapshot { island.snapshot }

    /// - Parameter after: start the clock this many seconds late (a second launch).
    init(stateFile: URL? = nil, after: TimeInterval = 0, sounds: Bool = true) {
        if stateFile != nil { IslandTestHome.use() }
        let clock = Clock(Self.start.addingTimeInterval(after))
        self.clock = clock
        island = Island(now: { clock.now }, stateFile: stateFile)
        island.sounds = sounds
        var effects = IslandEffects()
        effects.focusSession = { [unowned self] in self.asked.append(.focusSession($0, app: $1)) }
        effects.focusApp = { [unowned self] in self.asked.append(.focusApp($0)) }
        effects.openURL = { [unowned self] in self.asked.append(.openURL($0)) }
        effects.openPermissions = { [unowned self] in self.asked.append(.openPermissions($0)) }
        effects.answerConfirm = { [unowned self] in self.asked.append(.answerConfirm($0, $1)) }
        effects.stopHands = { [unowned self] in self.asked.append(.stopHands) }
        effects.sendChat = { [unowned self] in self.asked.append(.sendChat($0)) }
        effects.stopReply = { [unowned self] in self.asked.append(.stopReply) }
        effects.talk = { [unowned self] in self.asked.append(.talk) }
        effects.cancelVoice = { [unowned self] in self.asked.append(.cancelVoice) }
        effects.stopHandsFree = { [unowned self] in self.asked.append(.stopHandsFree) }
        effects.toggleMusic = { [unowned self] in self.asked.append(.toggleMusic) }
        effects.chime = { [unowned self] in self.asked.append(.chime($0)) }
        effects.holdConfirmKeys = { [unowned self] in self.asked.append(.holdConfirmKeys($0)) }
        effects.session = { [unowned self] in self.asked.append(.session($0)) }
        effects.switchVoice = { [unowned self] in self.asked.append(.switchVoice) }
        effects.showMenu = { [unowned self] in self.asked.append(.showMenu) }
        effects.schedule = { [unowned self] in self.next = $0 }
        island.effects = effects
    }

    // MARK: What happens

    func post(_ event: IslandEvent) { island.post(event); note() }
    func handle(_ action: IslandAction) { island.handle(action); note() }
    /// The pointer comes, and the sessions that want nothing are unfolded.
    func unfold() { handle(.hover(true)); handle(.openTile(SessionID.others)) }
    /// Anything else done to the island.
    func act(_ body: (Island) -> Void) { body(island); note() }

    /// What the island asked for since the last call.
    @discardableResult func take() -> [Island.Effect] {
        defer { asked = [] }
        return asked
    }

    // MARK: Time

    /// Let time pass until `seconds` after the start of the test.
    func to(_ seconds: TimeInterval, _ location: SourceLocation = #_sourceLocation) {
        run(until: Self.start.addingTimeInterval(seconds), location)
    }

    /// Let `seconds` pass.
    func pass(_ seconds: TimeInterval, _ location: SourceLocation = #_sourceLocation) {
        run(until: now.addingTimeInterval(seconds), location)
    }

    /// `seconds` pass and the timer is not back yet: whatever comes next comes before the tick that was due.
    func late(_ seconds: TimeInterval) { clock.now += seconds }

    /// The Mac sleeps for `seconds`: nobody calls, whatever falls due, until it wakes and the shell does.
    func sleep(_ seconds: TimeInterval, _ location: SourceLocation = #_sourceLocation) {
        clock.now += seconds
        island.tick()
        note()
        idle(at: now, location)
    }

    /// The clock is set back by `seconds`, and the timer the shell keeps goes off as it would have.
    func setBack(_ seconds: TimeInterval) {
        clock.now -= seconds
        island.tick()
        note()
    }

    /// Let time pass until the island asks for nothing more. Then nothing may be left that only
    /// a later call would bring out: years on, a tick still finds nothing to do.
    func rest(_ location: SourceLocation = #_sourceLocation) {
        run(until: .distantFuture, location)
        #expect(next == nil, "the island never comes to rest", sourceLocation: location)
        idle(at: now.addingTimeInterval(10 * 365 * 86400), location)
    }

    private func run(until end: Date, _ location: SourceLocation) {
        var steps = 0
        while let due = next, due <= end {
            guard due > now, steps < 2000 else {
                Issue.record(due > now ? "the island keeps asking for ticks" : "the island asked to be called at once",
                             sourceLocation: location)
                return
            }
            // Just before the moment it named, nothing is due yet.
            let before = max(due.addingTimeInterval(-0.001), now.addingTimeInterval(due.timeIntervalSince(now) / 2))
            if before > now, before < due { idle(at: before, location) }
            clock.now = due
            let returned = island.tick()
            #expect(returned == next, "tick() returns what it scheduled", sourceLocation: location)
            ticks += 1
            steps += 1
            note()
            idle(at: due, location)   // and once is enough: the same tick again finds nothing left to do
        }
        if end != .distantFuture, end > now { idle(at: end, location) }
    }

    /// A call the island did not ask for: allowed at any time, and it changes nothing.
    private func idle(at time: Date, _ location: SourceLocation) {
        let (shown, done, due) = (island.snapshot, asked, next)
        clock.now = time
        let returned = island.tick()
        #expect(island.snapshot == shown, "something was due before the island said so", sourceLocation: location)
        #expect(asked == done, "something was due before the island said so", sourceLocation: location)
        #expect(next == due, "a tick nobody asked for moved the schedule", sourceLocation: location)
        #expect(returned == due, "tick() returns what it scheduled", sourceLocation: location)
    }

    private func note() {
        guard let watch else { return }
        let value = watch(island.snapshot)
        guard value != watched else { return }
        watched = value
        diary.append("\(String(format: "%.1f", second)) \(value)")
    }
}

/// `Log` writes under `$TISHKA_HOME`. Tests that can make the island log send that to a
/// temporary directory first, so nothing ever lands in the real `~/.tishka`.
enum IslandTestHome {
    private static let home = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-island-tests-\(UUID().uuidString)")
    private static let installed: Void = {
        setenv("TISHKA_HOME", home.path, 0)   // not over a home another suite has already set up
        atexit {
            Log.flush()
            try? FileManager.default.removeItem(at: IslandTestHome.home)
        }
    }()

    static func use() { installed }

    /// A fresh directory for one test's files.
    static func scratch() throws -> URL {
        use()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-island-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

extension IslandEvent {
    /// A coding session's event, as the hooks send it. Its project is named like the session.
    static func session(_ id: String, _ mood: Mood? = nil, _ text: String? = nil, title: String? = nil,
                        newTurn: Bool = false, turnEnded: Bool = false, keepsWaiting: Bool = false,
                        badge: BadgeChange? = nil) -> IslandEvent {
        IslandEvent(session: id, mood: mood, text: text, project: id, title: title, newTurn: newTurn, turnEnded: turnEnded,
                    keepsWaiting: keepsWaiting, badge: badge)
    }

    /// Something from Tishka's own hands.
    static func hands(_ mood: Mood? = nil, _ text: String? = nil, meta: String? = nil, app: String? = nil, turnEnded: Bool = false,
                      confirm: ConfirmRequest? = nil, setup: SetupState? = nil) -> IslandEvent {
        IslandEvent(session: SessionID.hands, mood: mood, text: text, meta: meta, project: app, turnEnded: turnEnded,
                    confirm: confirm, setup: setup)
    }

    /// A nudge from the Mac itself.
    static func nudge(_ text: String, icon: LineIcon? = nil, mood: Mood? = nil) -> IslandEvent {
        IslandEvent(session: SessionID.ambient, mood: mood, text: text, icon: icon)
    }
}
