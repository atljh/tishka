import AppKit
import CoreServices
import TishkaCore

/// Claude Code's sessions, from its own list: those in the background too, by the names it gave them, with no hooks
/// needed. And the way back to each of them.
///
/// The list is a command (`claude agents --json`, some 70 ms of CPU), so it is asked for only when there may be news:
/// Claude Code keeps a small file for each running session, and the system tells when one is written. What is in them
/// is its own business. When exactly: `ClaudeRounds`.
@MainActor public final class ClaudeWatch {
    private let settings: SettingsStore
    private let list: @Sendable () -> [ClaudeSession]?
    private let folder: URL
    private let onEvent: @MainActor (IslandEvent) -> Void
    private var tracker: ClaudeSessionTracker
    private var rounds = ClaudeRounds()
    private var sessions: [String: ClaudeSession] = [:]
    private var bell: FolderBell?
    private var next: Timer?
    private var on = false
    private var looking = false

    /// - Parameters:
    ///   - folder: where Claude Code keeps a file for each running session.
    ///   - tiles: where the island keeps its sessions from one launch to the next.
    ///   - onEvent: what a session did, ready for `Island.post`.
    public init(settings: SettingsStore, folder: URL = Paths.claudeFolder.appendingPathComponent("sessions"), tiles: URL = Paths.state,
                list: @escaping @Sendable () -> [ClaudeSession]? = ClaudeCode.sessions, onEvent: @escaping @MainActor (IslandEvent) -> Void) {
        self.settings = settings; self.folder = folder; self.list = list; self.onEvent = onEvent
        tracker = ClaudeSessionTracker(home: NSHomeDirectory(), tiles: tiles)
    }

    /// Follows the sessions while "AI coding sessions" is switched on, from here on.
    public func start() {
        settings.observe { [weak self] _, _ in self?.apply() }
        apply()
    }

    /// An event of a session's hooks, on its way to the island: he learns from it, and adds the session's name.
    /// Not while he is switched off: the island lets those go by, so what they said is not known there.
    public func heard(_ event: IslandEvent) -> IslandEvent { on ? tracker.heard(event, at: Date()) : event }

    /// Opens a session where it can be answered: one in the background in a new tab of the terminal, any other by
    /// bringing its window forward.
    /// - Returns: false when it is not in the list, or has no window here.
    public func open(_ id: String) async -> Bool {
        guard let session = sessions[id] else { return false }
        if let job = session.job {
            guard let claude = ClaudeCode.executable else { return false }
            return await TerminalTab.run([claude.path, "attach", job], called: "claude-\(job)")
        }
        return AppFocus.activate(bundleID: session.pid.flatMap(ProcessTable.app(hosting:)), term: nil)
    }

    // MARK: Looking

    private func apply() {
        guard on != settings.value.sessions else { return }
        on = settings.value.sessions
        if on { look() } else {
            next?.invalidate()
            next = nil
            bell = nil
            rounds = ClaudeRounds()
            sessions = [:]
            tracker.endAll().forEach(onEvent)
        }
    }

    private func look() {
        guard on, !looking else { return }
        looking = true
        rounds.begins()
        // Before the look, so that nothing falls between the two. The folder may appear only with the first session.
        if bell == nil { bell = FolderBell(folder) { [weak self] in self?.ring() } }
        let asked = Date()
        // Not a task: the command may take seconds, and the few threads tasks run on must not wait for it.
        DispatchQueue.global(qos: .utility).async { [list, weak self] in
            let found = list()
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.take(found, asked: asked) } }
        }
    }

    private func take(_ found: [ClaudeSession]?, asked: Date) {
        looking = false
        guard on else { return }
        guard let found else { return look(at: rounds.fails(at: Date())) }
        sessions = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let news = tracker.ingest(found, at: asked, app: ProcessTable.app(hosting:))
        news.forEach(onEvent)
        look(at: rounds.ends(news: !news.isEmpty, busy: found.contains { $0.phase == .working || $0.phase == .waiting },
                             unsure: tracker.unsure, at: Date()))
    }

    private func ring() {
        let due = rounds.rings(at: Date())
        if !looking { look(at: due) }   // else the end of this look says when
    }

    /// Unless one is due earlier.
    private func look(at due: Date) {
        if let next, next.isValid, next.fireDate <= due { return }
        next?.invalidate()
        let timer = Timer(fire: due, interval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        timer.tolerance = max(0, due.timeIntervalSinceNow * 0.2)
        RunLoop.main.add(timer, forMode: .common)
        next = timer
    }
}

/// Rings when something in a folder is written. The system does the watching: nothing here runs until then.
@MainActor final class FolderBell {
    private final class Ring {
        let ring: @MainActor () -> Void
        init(_ ring: @escaping @MainActor () -> Void) { self.ring = ring }
    }
    private let ring: Ring
    private nonisolated(unsafe) let stream: FSEventStreamRef

    /// nil when there is no such folder.
    init?(_ folder: URL, latency: TimeInterval = 1, ring: @escaping @MainActor () -> Void) {
        let path = folder.resolvingSymlinksInPath().path
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        self.ring = Ring(ring)
        // The stream holds it too: a bell may be let go of on another thread, in the middle of a ring.
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self.ring).toOpaque(),
                                           retain: { $0.map { UnsafeRawPointer(Unmanaged<Ring>.fromOpaque($0).retain().toOpaque()) } },
                                           release: { $0.map { Unmanaged<Ring>.fromOpaque($0).release() } }, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let ring = Unmanaged<Ring>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { ring.ring() }   // on the main queue, see below
        }
        guard let stream = FSEventStreamCreate(nil, callback, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                               latency, FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone)) else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    deinit {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
