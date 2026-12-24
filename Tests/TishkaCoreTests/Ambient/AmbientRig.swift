import Foundation
import Testing
@testable import TishkaCore

/// Tishka's own folder for this test run: a fresh temporary directory, never the user's `~/.tishka`.
/// Nothing here should ever write there; if a failure path logs, this is where the line goes.
enum AmbientTestHome {
    static let path: String = {
        let fresh = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-ambient-tests-\(UUID().uuidString)").path
        setenv("TISHKA_HOME", fresh, 0)   // an earlier suite's choice stands
        return Paths.home.path
    }()
}

/// The state file of an island that was closed at `IslandRig.start` with these at work, each called like its project.
/// - Parameter done: these had finished by then, and nobody has seen it.
@MainActor func stateFile(atWork sessions: KeyValuePairs<String, String>, done: [String] = []) -> URL {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-tiles-\(UUID().uuidString)/state.json")
    let rig = IslandRig(stateFile: file)
    for (id, agent) in sessions { rig.post(IslandEvent(session: id, mood: .working, agent: agent, project: id)) }
    for id in done { rig.post(IslandEvent(session: id, mood: .done)) }
    rig.pass(5)
    Island.StateFile.queue.sync {}
    return file
}

/// The engine on a fake Mac: a clock the test moves, an idle time it sets, and a record of
/// everything the engine asked to show.
@MainActor
final class AmbientRig {
    final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    nonisolated static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    /// A day at the given wall-clock time (UTC, which is the rig's local time).
    nonisolated static func at(_ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: hour, minute: minute))!
    }

    /// Everything off unless the test switches it on: one rule at a time.
    nonisolated static func quiet(_ change: (inout Settings) -> Void = { _ in }) -> Settings {
        var settings = Settings()
        settings.meetings = false; settings.cameraCheck = false; settings.music = false
        settings.water = false; settings.bed = false; settings.health = false
        change(&settings)
        return settings
    }

    /// A line in whichever language the tests happen to run in (another suite may switch it).
    nonisolated static func isLine(_ text: String?, _ en: String, _ ru: String) -> Bool { text == en || text == ru }

    private let clock: Clock
    var now: Date {
        get { clock.now }
        set { clock.now = newValue }
    }
    var idle: TimeInterval = 0
    var hot = false
    var outputs: [AmbientOutput] = []
    var wakeAt: Date?
    /// How often the engine has been woken by its timer.
    private(set) var wakes = 0
    var diskReads = 0
    var calendarReads = 0
    let engine: AmbientEngine

    init(_ settings: Settings = AmbientRig.quiet(), at start: Date = AmbientRig.at(12), memoryFile: URL? = nil, start begin: Bool = true) {
        _ = AmbientTestHome.path
        let clock = Clock(start)
        self.clock = clock
        engine = AmbientEngine(settings: settings, now: { clock.now }, calendar: Self.utc, memoryFile: memoryFile)
        engine.ports.emit = { [unowned self] in outputs.append($0) }
        engine.ports.schedule = { [unowned self] in wakeAt = $0 }
        engine.ports.idleSeconds = { [unowned self] in idle }
        engine.ports.hot = { [unowned self] in hot }
        engine.ports.readDisk = { [unowned self] in diskReads += 1 }
        engine.ports.readCalendar = { [unowned self] in calendarReads += 1 }
        if begin { engine.start() }
    }

    /// Move the clock, waking the engine at every moment it asked for on the way, as the shell's one timer would.
    func advance(_ seconds: TimeInterval) {
        let end = now + seconds, limit = wakes + 100_000
        while let at = wakeAt, at <= end {
            now = max(now, at)
            wakeAt = nil
            engine.tick()
            wakes += 1
            if wakes > limit {
                Issue.record("the engine keeps asking to be woken without the clock moving")
                break
            }
        }
        now = end
    }

    func minutes(_ count: Double) { advance(count * 60) }

    /// The outputs since the last call.
    @discardableResult func take() -> [AmbientOutput] {
        defer { outputs = [] }
        return outputs
    }

    /// The lines said since the last `take()`, with their icons.
    var said: [(text: String, icon: LineIcon?)] {
        outputs.compactMap { if case .say(let text, let icon) = $0 { (text, icon) } else { nil } }
    }

    var cards: [Card] {
        outputs.compactMap { if case .card(let card) = $0 { card } else { nil } }
    }
}
