import Foundation

/// What the ambient rules want shown. The shell turns each into one call on the island.
public enum AmbientOutput: Sendable, Equatable {
    /// A nudge: one short line beside the notch. It changes no mood and plays no chime.
    case say(String, icon: LineIcon?)
    case card(Card)
    case removeCard(String)
    case removeCards(Card.Kind)
    /// Show the camera for a few seconds before a call.
    case cameraCheck
}

/// What the Mac itself has to say, as rules: battery, memory and disk warnings, water and bedtime
/// nudges, meetings, the song playing and the focus timer.
///
/// It touches no system API. The shell feeds it what the probes read (`power`, `memory`, `disk`,
/// `meetings`, `player`, `absence`) and gives it a few closures (`ports`); it answers with
/// `AmbientOutput`s. Time works as in `Island`: every deadline is a `Date`, the engine asks for one
/// wake-up at the earliest of them, and `tick()` is safe to call at any moment (the shell calls it
/// on wake from sleep).
@MainActor
public final class AmbientEngine {
    /// What the rules need from the Mac. The shell fills these in; tests pass fakes.
    public struct Ports {
        public var emit: @MainActor (AmbientOutput) -> Void = { _ in }
        /// Call `tick()` at this moment (nil: nothing is pending). Replaces any earlier request.
        public var schedule: @MainActor (Date?) -> Void = { _ in }
        /// Seconds since the last key press or pointer move. Asked only when a rule needs it.
        public var idleSeconds: @MainActor () -> TimeInterval = { 0 }
        /// The Mac is running hot right now. Asked only when the mood is.
        public var hot: @MainActor () -> Bool = { false }
        /// Read the free space on the startup disk and answer with `disk(freeBytes:)`.
        public var readDisk: @MainActor () -> Void = {}
        /// Read the calendar and answer with `meetings(_:)`.
        public var readCalendar: @MainActor () -> Void = {}
        public init() {}
    }

    /// Set these before `start()`.
    public var ports = Ports()
    /// The user's switches. A feature that is switched off goes quiet, and its cards go, at once.
    public var settings: Settings {
        didSet { if settings != oldValue { settingsChanged(from: oldValue) } }
    }

    let now: @MainActor () -> Date
    let calendar: Calendar
    let memoryFile: URL?
    var started = false

    // Health
    var batteryStage: Int?
    var memoryTight = false
    var diskWarnedDay: String?
    var diskCheckAt: Date?

    // Water and bedtime
    var absences: Set<Absence> = []
    var waterCheckAt: Date?
    var lastBedNudge = Date.distantPast
    var bedCheckAt: Date?

    // Meetings
    var upcoming: [MeetingEvent] = []
    var shownMeetings: [String: Card] = [:]
    var reminded: [String: Date] = [:]
    var cameraChecked: [String: Date] = [:]
    var meetingsNext: Date?
    var calendarCheckAt: Date?

    // Music
    var players: [MusicPlayer: Track] = [:]
    var shownMusic: Card?
    var announcedSong = ""
    var musicQuietUntil = Date.distantPast

    // Focus
    /// Off, in a work block, or on the break between two.
    public internal(set) var focusPhase = FocusPhase.off
    var held: [String] = []

    /// - Parameters:
    ///   - now: the clock (tests pass their own).
    ///   - calendar: decides the local hour and day.
    ///   - memoryFile: where the day of the last disk warning is kept; nil keeps nothing.
    public init(settings: Settings, now: @escaping @MainActor () -> Date = { Date() },
                calendar: Calendar = .autoupdatingCurrent, memoryFile: URL? = nil) {
        self.settings = settings
        self.now = now
        self.calendar = calendar
        self.memoryFile = memoryFile
        diskWarnedDay = AmbientMemory.load(memoryFile).diskWarnedDay
    }

    /// Begin: the water window opens, and whatever is switched on is checked for the first time.
    public func start() {
        guard !started else { return }
        started = true
        let now = now()
        if settings.water { waterCheckAt = now + Self.waterEvery }
        if settings.bed { bedCheckAt = now }
        if settings.health { diskCheckAt = now }
        if settings.meetings { calendarCheckAt = now }
        tick()
    }

    /// Apply everything that depends on the clock, then ask for the next wake-up.
    public func tick() {
        guard started else { return }
        let now = now()
        // The clock may have been set back.
        diskCheckAt = diskCheckAt?.within(Self.diskEvery, of: now)
        calendarCheckAt = calendarCheckAt?.within(Self.calendarEvery, of: now)
        waterCheckAt = waterCheckAt?.within(Self.waterEvery, of: now)
        advanceFocus(now)
        checkBreaks(now)
        advanceMeetings(now)
        if let at = diskCheckAt, now >= at {
            diskCheckAt = now + Self.diskEvery
            ports.readDisk()
        }
        if let at = calendarCheckAt, now >= at {
            calendarCheckAt = now + Self.calendarEvery
            ports.readCalendar()
        }
        ports.schedule(nextDeadline)
    }

    /// The earliest moment anything here needs the clock again.
    var nextDeadline: Date? {
        [focusDeadline, waterCheckAt, bedCheckAt, meetingsNext, diskCheckAt, calendarCheckAt].compactMap { $0 }.min()
    }

    /// Something changed outside `tick()`: tell the shell if the next wake-up moved.
    func reschedule() {
        if started { ports.schedule(nextDeadline) }
    }

    /// The gate every nudge passes: during a focus block only urgent ones are said; the rest are
    /// held back and counted on the focus tile.
    func say(_ text: String, icon: LineIcon? = nil, urgent: Bool = false) {
        guard focusPhase.isWork, !urgent else { return ports.emit(.say(text, icon: icon)) }
        held.append(text)
        if held.count > Self.heldLimit { held.removeFirst() }
        ports.emit(.card(focusCard))
    }

    // MARK: Mood

    /// What the Mac is up to, in one word, read at the moment it is asked.
    public var mood: AmbientMood {
        Self.mood(away: isAway, lowBattery: batteryStage != nil, hot: settings.health && ports.hot(),
                  focus: focusPhase.isWork, music: track?.playing == true)
    }

    /// The most pressing first: you being away wins, music is the least of it.
    nonisolated public static func mood(away: Bool, lowBattery: Bool, hot: Bool, focus: Bool, music: Bool) -> AmbientMood {
        away ? .away : lowBattery ? .battery : hot ? .hot : focus ? .focus : music ? .music : .idle
    }

    // MARK: Settings

    private func settingsChanged(from old: Settings) {
        guard started else { return }
        let now = now()
        if settings.health != old.health {
            batteryStage = nil
            memoryTight = false
            diskCheckAt = settings.health ? now : nil
        }
        if !settings.music, old.music {
            players = [:]
            musicChanged()
        }
        if settings.meetings != old.meetings {
            calendarCheckAt = settings.meetings ? now : nil
            if !settings.meetings { forgetMeetings() }
        }
        // Switched on, a window starts from now: the nudge never fires the moment it is enabled.
        if settings.water != old.water {
            waterCheckAt = settings.water && absences.isEmpty ? now + Self.waterEvery : nil
        }
        if settings.bed != old.bed {
            lastBedNudge = now
            bedCheckAt = settings.bed && absences.isEmpty ? now + Self.bedEvery : nil
        }
        tick()
    }
}
