import AppKit
import CoreServices
import TishkaCore

/// Claude Code's sessions, from its own list: those in the background too, by the names it gave them, with no hooks
/// needed. And the way back to each of them.
///
/// The list is a command (`claude agents --json`, some 70 ms of CPU), so it is asked for only when there may be news.
/// Claude Code keeps a small file for each running session, and the system tells when one is written; what is in them
/// is its own business. In between a slow round catches what rings no bell.
@MainActor public final class ClaudeWatch {
    /// Counted from the end of the look before.
    static let afterBell: TimeInterval = 5, whileBusy: TimeInterval = 15, atRest: TimeInterval = 60, withoutClaude: TimeInterval = 300
    /// Bells closer together than this are answered with one look.
    static let atMostEvery: TimeInterval = 3

    private let settings: SettingsStore
    private let list: @Sendable () -> [ClaudeSession]?
    private let folder: URL
    private let onEvent: @MainActor (IslandEvent) -> Void
    private var tracker = ClaudeSessionTracker(home: NSHomeDirectory())
    private var sessions: [String: ClaudeSession] = [:]
    private var bell: FolderBell?
    private var next: Timer?
    private var on = false
    private var looking = false
    private var rang = false
    private var looked = Date.distantPast

    /// - Parameters:
    ///   - folder: where Claude Code keeps a file for each running session.
    ///   - onEvent: what a session did, ready for `Island.post`.
    public init(settings: SettingsStore, folder: URL = Paths.claudeFolder.appendingPathComponent("sessions"),
                list: @escaping @Sendable () -> [ClaudeSession]? = ClaudeCode.sessions, onEvent: @escaping @MainActor (IslandEvent) -> Void) {
        self.settings = settings; self.folder = folder; self.list = list; self.onEvent = onEvent
    }

    /// Follows the sessions while "AI coding sessions" is switched on, from here on.
    public func start() {
        settings.observe { [weak self] _, _ in self?.apply() }
        apply()
    }

    /// An event of a session's hooks, on its way to the island: he learns from it, and adds the session's name.
    public func heard(_ event: IslandEvent) -> IslandEvent { tracker.heard(event, at: Date()) }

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
            sessions = [:]
            tracker.endAll().forEach(onEvent)
        }
    }

    private func look() {
        guard on, !looking else { return }
        looking = true
        rang = false
        // Before the look, so that nothing falls between the two. The folder may appear only with the first session.
        if bell == nil { bell = FolderBell(folder) { [weak self] in self?.ring() } }
        let asked = Date()
        Task.detached(priority: .utility) { [list, weak self] in
            let found = list()
            await self?.take(found, asked: asked)
        }
    }

    private func take(_ found: [ClaudeSession]?, asked: Date) {
        looking = false
        guard on else { return }
        let afterBell = rang || asked.timeIntervalSince(looked) < Self.whileBusy - 1
        looked = Date()
        guard let found else { return look(in: Self.withoutClaude) }
        sessions = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        tracker.ingest(found, at: asked, app: ProcessTable.app(hosting:)).forEach(onEvent)
        look(in: rang ? Self.atMostEvery : afterBell ? Self.afterBell : found.contains { $0.phase == .working || $0.phase == .waiting } ? Self.whileBusy : Self.atRest)
    }

    private func ring() {
        rang = true
        look(in: max(0, Self.atMostEvery - Date().timeIntervalSince(looked)))
    }

    /// Unless one is due earlier.
    private func look(in seconds: TimeInterval) {
        let due = Date().addingTimeInterval(seconds)
        if let next, next.isValid, next.fireDate <= due { return }
        next?.invalidate()
        let timer = Timer(fire: due, interval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        timer.tolerance = seconds * 0.2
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
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self.ring).toOpaque(), retain: nil, release: nil, copyDescription: nil)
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
