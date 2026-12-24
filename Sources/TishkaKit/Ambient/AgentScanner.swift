import Foundation
import TishkaCore

/// Notices coding agents that have no hooks into Tishka (Codex, Cursor's agent, OpenCode, Copilot's,
/// Gemini's and Antigravity's CLI) by their processes, and reports each as a session.
///
/// This is the one thing in the app that runs on a period, because nothing announces a process
/// starting to work. It runs only while "AI coding sessions" and the agent scan are both switched
/// on: every 10 s while no agent is alive, every 5 s while one is, counted from the end of the
/// pass before. A pass reads the process table on a background thread; the main thread is woken
/// only when a session changed.
@MainActor
public final class AgentScanner {
    private let settings: SettingsStore
    private let periods: (busy: Duration, rest: Duration)
    private let table: @Sendable () -> [AgentProcess]
    private let onEvent: @MainActor (IslandEvent) -> Void
    private var scan: Scan?
    private var loop: Task<Void, Never>?
    private var started = false

    /// - Parameter onEvent: what a session did, ready for `Island.post`. Called on the main actor.
    public convenience init(settings: SettingsStore, onEvent: @escaping @MainActor (IslandEvent) -> Void) {
        self.init(settings: settings, periods: Self.periods, table: { ProcessTable.agents() }, onEvent: onEvent)
    }

    /// Tests bring a process table of their own, and less patience.
    init(settings: SettingsStore, periods: (busy: Duration, rest: Duration), table: @escaping @Sendable () -> [AgentProcess],
         onEvent: @escaping @MainActor (IslandEvent) -> Void) {
        self.settings = settings; self.periods = periods; self.table = table; self.onEvent = onEvent
    }

    /// Scan while both switches are on, and follow them from here on. Switching either off ends
    /// every session the scan reported.
    public func start() {
        guard !started else { return }
        started = true
        settings.observe { [weak self] _, _ in self?.apply() }
        apply()
    }

    /// Scanning right now (both switches are on).
    var isScanning: Bool { loop != nil }

    private func apply() {
        let wanted = settings.value.sessions && settings.value.agentScan
        if wanted, loop == nil {
            let scan = Scan(table: table)   // a fresh one each time: a scan that was switched off never mixes with the next
            self.scan = scan
            loop = Task.detached(priority: .utility) { [weak self, periods] in
                while !Task.isCancelled {
                    let pass = await scan.pass()
                    if !pass.events.isEmpty { await self?.deliver(pass.events, from: scan) }
                    let period = pass.agentsAlive ? periods.busy : periods.rest
                    try? await Task.sleep(for: period, tolerance: period / 5)
                }
            }
        } else if !wanted, let running = loop, let scan {
            running.cancel()
            loop = nil
            self.scan = nil
            // Switched off: the tiles it made leave with it.
            Task { for event in await scan.forget() { onEvent(event) } }
        }
    }

    /// What a pass found. A pass that was still running when the scan was switched off has nothing to say.
    private func deliver(_ events: [IslandEvent], from scan: Scan) {
        guard scan === self.scan else { return }
        events.forEach(onEvent)
    }

    deinit { loop?.cancel() }

    nonisolated static let periods = (busy: Duration.seconds(5), rest: Duration.seconds(10))

    /// The scanning itself, off the main actor: reading the process table and following the sessions.
    actor Scan {
        private let table: @Sendable () -> [AgentProcess]
        private var tracker: AgentTracker
        private var slowest = Duration.milliseconds(50)

        /// - Parameter tiles: where the island keeps its sessions from one launch to the next.
        init(tiles: URL = Paths.state, table: @escaping @Sendable () -> [AgentProcess]) {
            self.table = table
            tracker = AgentTracker(home: NSHomeDirectory(), tiles: tiles)
        }

        func pass() -> (events: [IslandEvent], agentsAlive: Bool) {
            let clock = ContinuousClock()
            let began = clock.now
            let found = table()
            let events = tracker.ingest(found, at: Date()) { ProcessTable.app(hosting: $0) }
            let took = clock.now - began
            if took > slowest {   // the budget is well under 50 ms, but on a busy Mac: only the slowest yet is noted
                slowest = took
                Log.info("agent scan: a pass took \(took)")
            }
            return (events, !found.isEmpty)
        }

        func forget() -> [IslandEvent] { tracker.endAll() }
    }
}
