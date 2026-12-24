import AppKit
import EventKit
import TishkaCore

/// What the Mac itself has to say: battery, memory and disk warnings, water and bedtime nudges,
/// meetings, the song playing, and the focus timer.
///
/// The rules live in `AmbientEngine`. This class feeds it from the system and hands what it
/// answers to the island. Everything is an event or one timer set to the next moment that matters;
/// nothing is polled. A feature that is switched off has no probe running and no card showing.
@MainActor
public final class Ambient {
    /// The timed events between two moments. nil: the calendar cannot be read.
    typealias CalendarSource = @Sendable (_ from: Date, _ to: Date) async -> [MeetingEvent]?

    private let island: Island
    private let settings: SettingsStore
    private let engine: AmbientEngine
    private let readEvents: CalendarSource
    private let health = HealthWatch()
    private let presence = PresenceWatch()
    private let players = MusicWatch()
    private var timer: DispatchSourceTimer?
    private var observers: [NSObjectProtocol] = []
    private var started = false
    private var readingCalendar = false, calendarChangedSince = false
    private var calendarSettling: Task<Void, Never>?

    /// Nothing is read until `start()`.
    public convenience init(island: Island, settings: SettingsStore) {
        let calendar = CalendarProbe()
        self.init(island: island, settings: settings, memoryFile: AmbientMemory.file) { await calendar.events(from: $0, to: $1) }
    }

    /// - Parameters:
    ///   - memoryFile: where the day of the last disk warning is kept.
    ///   - calendar: where meetings come from (tests pass their own; the real one reads the user's calendar).
    init(island: Island, settings: SettingsStore, memoryFile: URL?, calendar: @escaping CalendarSource) {
        self.island = island
        self.settings = settings
        engine = AmbientEngine(settings: settings.value, memoryFile: memoryFile)
        readEvents = calendar
        settings.observe { [weak self] _, new in self?.apply(new) }
    }

    /// Begin watching. Until then nothing is read and nothing is shown.
    public func start() {
        guard !started else { return }
        started = true
        engine.ports.emit = { [weak self] in self?.show($0) }
        engine.ports.schedule = { [weak self] in self?.wake(at: $0) }
        engine.ports.idleSeconds = { IdleProbe.seconds }
        engine.ports.hot = { HeatProbe.isHot }
        engine.ports.readDisk = { [weak self] in self?.readDisk() }
        engine.ports.readCalendar = { [weak self] in self?.readCalendar() }

        observers = [
            NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.engine.tick() }
            },
            NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.calendarChanged() }
            },
        ]
        presence.start { [weak self] reason, on in
            guard let self else { return }
            self.engine.absence(reason, on)
            guard reason == .systemAsleep, !on else { return }
            // Awake again. The timer follows the wall clock through sleep by itself; it is set
            // again all the same, after whatever came due in the meantime.
            self.health.refresh()
            self.engine.tick()
        }

        engine.settings = settings.value   // the switches as they are now, before any probe runs
        engine.start()
        startProbes(for: settings.value)
    }

    /// Stop watching: nothing more is read, and no timer stays set. The app never stops; tests do.
    func stop() {
        guard started else { return }
        started = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        presence.stop()
        health.stop()
        players.stop()
        wake(at: nil)
        calendarSettling?.cancel()
        calendarSettling = nil
    }

    // MARK: What the menu, the brain and the island ask

    /// What the Mac is up to, in one word: for the brain's note and the mascot.
    public var mood: AmbientMood { engine.mood }

    /// The song to show: the one playing, else a paused one. nil with "What's playing" off.
    public var track: Track? { engine.track }

    /// When the running focus block ends. nil outside one, the break included: see `focusPhase`.
    public var focusEndsAt: Date? { engine.focusEndsAt }

    /// Off, working, or on the break between two blocks (the next one starts by itself, so the
    /// menu offers "Stop" during the break too).
    public var focusPhase: FocusPhase { engine.focusPhase }

    /// Start a focus session (25 minutes of work, 5 of rest, repeating), or stop it.
    public func focus(_ on: Bool) { engine.focus(on) }

    /// Whether meetings can be read. `.needsBundle`: this binary is not the packaged app, so
    /// macOS will not let it ask.
    public var calendarAccess: CalendarAccess { CalendarProbe.access }

    /// Read the calendar again now. For when access may just have been given: nothing announces that.
    public func refreshMeetings() { readCalendar() }

    /// Whether players can be commanded and asked what they hold. false: this binary is not the
    /// packaged app (no `NSAppleEventsUsageDescription`), so songs show only as players announce them.
    public var canControlMusic: Bool { PlayerLink.allowed }

    /// Play, pause or skip in the player that holds the song. Returns what it holds afterwards.
    /// nil: nothing was sent, because no player has a song, or because `canControlMusic` is false.
    /// Works with "What's playing" off too: the players are then asked on the spot. The first
    /// command to a player is when macOS asks the user whether Tishka may control it.
    public func music(_ command: MusicCommand) async -> Track? {
        guard PlayerLink.allowed else { return nil }
        let watching = settings.value.music
        var before = watching ? track : nil
        if before == nil {
            var held: [MusicPlayer: Track] = [:]
            for player in MusicPlayer.allCases {
                guard let process = PlayerLink.process(of: player) else { continue }
                if let answer = await PlayerLink.read(player, in: process, asking: true) { held[player] = answer }
            }
            before = MusicPlayer.current(held)
        }
        guard let before, let player = MusicPlayer.allCases.first(where: { $0.name == before.player }),
              let process = PlayerLink.process(of: player) else { return nil }

        engine.musicCommandSent()
        await PlayerLink.send(command, to: player, in: process)
        try? await Task.sleep(for: .milliseconds(400))   // players take a moment to report the new state
        guard let after = await PlayerLink.read(player, in: process, asking: true) else { return before }
        guard watching else { return after }
        engine.player(player, after)
        return track
    }

    // MARK: Settings

    private func apply(_ new: Settings) {
        guard started else { return }
        engine.settings = new
        startProbes(for: new)
    }

    /// One probe per switch: running while it is on, gone the moment it is off.
    private func startProbes(for settings: Settings) {
        if settings.health {
            health.start(power: { [weak self] in self?.engine.power($0) },
                         memory: { [weak self] in self?.engine.memory($0, freePercent: $1) })
        } else {
            health.stop()
        }
        if settings.music {
            players.start { [weak self] in self?.engine.player($0, $1) }
        } else {
            players.stop()
        }
    }

    // MARK: To the island

    private func show(_ output: AmbientOutput) {
        switch output {
        case .say(let text, let icon): island.post(IslandEvent(session: SessionID.ambient, text: text, icon: icon))
        case .card(let card): island.setCard(card)
        case .removeCard(let id): island.removeCard(id)
        case .removeCards(let kind): island.removeCards(kind)
        case .cameraCheck: island.cameraCheck()
        }
    }

    // MARK: Time

    /// When the engine is next due. nil: nothing is pending, and no timer is set.
    private(set) var nextWake: Date?

    private func wake(at date: Date?) {
        nextWake = started ? date : nil
        guard let date = nextWake else {
            timer?.cancel()
            timer = nil
            return
        }
        let timer = self.timer ?? {
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.engine.tick() } }
            timer.resume()
            self.timer = timer
            return timer
        }()
        // A wall-clock deadline: a Mac that slept through it fires on waking. The few milliseconds
        // keep it from firing a hair before the moment, which would only set it again.
        timer.schedule(wallDeadline: .now() + max(0, date.timeIntervalSinceNow) + 0.01, leeway: .milliseconds(500))
    }

    // MARK: Disk and calendar, read off the main thread

    private func readDisk() {
        Task { [weak self] in
            let free = await Task.detached(priority: .utility) { DiskProbe.freeBytes() }.value
            guard let self, self.started else { return }
            self.engine.disk(freeBytes: free)
        }
    }

    /// Never two reads at once: a change that arrives during one is read right after it.
    private func readCalendar() {
        guard started, settings.value.meetings else { return }
        guard !readingCalendar else { return calendarChangedSince = true }
        readingCalendar = true
        let now = Date()
        Task { [weak self, readEvents] in
            let events = await readEvents(now - AmbientEngine.meetingLinger, now + AmbientEngine.calendarHorizon)
            guard let self else { return }
            self.readingCalendar = false
            guard self.started else { return }
            self.engine.meetings(events ?? [])   // one he may no longer read has none to show
            if self.calendarChangedSince {
                self.calendarChangedSince = false
                self.readCalendar()
            }
        }
    }

    /// The calendar announces a sync as a burst of changes: read once, two seconds after the first.
    private func calendarChanged() {
        guard calendarSettling == nil, settings.value.meetings else { return }
        calendarSettling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            self.calendarSettling = nil
            self.readCalendar()
        }
    }
}
