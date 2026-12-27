import Foundation

/// One process of a coding agent, as a scan found it.
public struct AgentProcess: Sendable, Equatable {
    public var pid: Int32
    /// "Codex", "Cursor"…
    public var agent: String
    /// Its working directory. Used to tell sessions apart and to name the project; never shown, never stored.
    public var cwd: String
    /// CPU time used so far, user and system, in seconds: its own, and that of every program it
    /// started, finished or still running.
    public var cpuTime: TimeInterval

    public init(pid: Int32, agent: String, cwd: String, cpuTime: TimeInterval) {
        self.pid = pid; self.agent = agent; self.cwd = cwd; self.cpuTime = cpuTime
    }
}

/// Turns scans of the process list into session events: one session per agent and folder,
/// working while its processes use the CPU, at rest once they have been quiet for a while.
public struct AgentTracker {
    /// Percent of one core, summed over the session's processes: above it, the agent is working.
    public static let busyPercent = 2.0
    /// A working session is at rest only after this many quiet scans in a row: an agent waiting
    /// on the network for a moment has not finished.
    public static let quietScans = 3
    /// A session that keeps working says so again this often, so its tile stays alive.
    public static let stillBusy: TimeInterval = 180

    private struct Session {
        var agent: String
        var project: String
        var app: String?
        var working: Bool
        var quiet = 0
        var sentAt: Date
    }

    private let home: String
    private var sessions: [String: Session] = [:]
    private var samples: [Int32: (cpuTime: TimeInterval, at: Date)] = [:]
    /// Those the island remembers from before he was closed, until the first scan has shown who is still there.
    private var remembered: [String]

    /// - Parameters:
    ///   - home: the user's home directory; an agent started there is shown as "~".
    ///   - tiles: where the island keeps its sessions from one launch to the next.
    public init(home: String, tiles: URL? = nil) {
        self.home = home
        remembered = tiles.map { Island.StateFile.load($0, now: Date()).sessions.map(\.id).filter(SessionID.isAgent) } ?? []
    }

    /// - Parameters:
    ///   - processes: every agent process alive right now.
    ///   - app: the bundle id of the app a process runs in (its terminal), asked once per new session.
    /// - Returns: what changed since the last scan, in a stable order.
    public mutating func ingest(_ processes: [AgentProcess], at now: Date, app: (Int32) -> String? = { _ in nil }) -> [IslandEvent] {
        // CPU per session since the last scan. A process seen for the first time has no rate yet.
        var loads: [String: (process: AgentProcess, percent: Double, measured: Bool)] = [:]
        var seen: [Int32: (cpuTime: TimeInterval, at: Date)] = [:]
        for process in processes where process.cwd != "/" && !process.cwd.isEmpty {
            let id = SessionID.agent(process.agent, key: Self.key(process.cwd))
            var load = loads[id] ?? (process, 0, false)
            if let last = samples[process.pid], now > last.at {
                load.percent += max(0, process.cpuTime - last.cpuTime) / now.timeIntervalSince(last.at) * 100
                load.measured = true
            }
            loads[id] = load
            seen[process.pid] = (process.cpuTime, now)
        }
        samples = seen

        var events: [IslandEvent] = []
        for (id, load) in loads.sorted(by: { $0.key < $1.key }) where load.measured {
            let busy = load.percent > Self.busyPercent
            guard var session = sessions[id] else {
                // Reported at its second sighting, when there is a rate to judge it by: a command
                // that only prints its version and exits never becomes a tile.
                let session = Session(agent: load.process.agent, project: Self.project(load.process.cwd, home: home),
                                      app: app(load.process.pid), working: busy, sentAt: now)
                sessions[id] = session
                events.append(busy ? Self.working(id, session, newTurn: true) : Self.resting(id, session))
                continue
            }
            if busy {
                session.quiet = 0
                if !session.working || now.timeIntervalSince(session.sentAt) > Self.stillBusy {
                    events.append(Self.working(id, session, newTurn: !session.working))
                    session.working = true
                    session.sentAt = now
                }
            } else if session.working {
                session.quiet += 1
                if session.quiet >= Self.quietScans {
                    session.working = false
                    session.sentAt = now
                    events.append(Self.resting(id, session))
                }
            }
            sessions[id] = session
        }
        for (id, session) in sessions.sorted(by: { $0.key < $1.key }) where loads[id] == nil {
            sessions[id] = nil
            events += Self.ended(id, session)
        }
        events += remembered.filter { loads[$0] == nil }.map { IslandEvent(session: $0, sessionEnded: true) }
        remembered = []
        return events
    }

    /// The scan was switched off: every session it reported leaves.
    public mutating func endAll() -> [IslandEvent] {
        defer { sessions = [:]; samples = [:] }
        return sessions.sorted(by: { $0.key < $1.key }).map { IslandEvent(session: $0.key, sessionEnded: true) }
    }

    // MARK: Events

    private static func working(_ id: String, _ session: Session, newTurn: Bool) -> IslandEvent {
        IslandEvent(session: id, mood: .working, agent: session.agent, project: session.project, app: session.app, newTurn: newTurn)
    }

    /// Quiet, with nothing to report: CPU going quiet is too weak a sign to call it finished and chime.
    private static func resting(_ id: String, _ session: Session) -> IslandEvent {
        IslandEvent(session: id, agent: session.agent, project: session.project, app: session.app, interrupted: true)
    }

    /// The process is gone. One that was still working finished by exiting, which is worth telling.
    private static func ended(_ id: String, _ session: Session) -> [IslandEvent] {
        let done = IslandEvent(session: id, mood: .done, agent: session.agent, project: session.project, app: session.app)
        return (session.working ? [done] : []) + [IslandEvent(session: id, sessionEnded: true)]
    }

    // MARK: Names

    /// A short stable hash of the working directory (FNV-1a): the same folder gives the same
    /// session across launches, and the path itself stays out of ids and off disk.
    static func key(_ cwd: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in cwd.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        let short = String(UInt32(truncatingIfNeeded: hash ^ (hash >> 32)), radix: 16)
        return String(repeating: "0", count: 8 - short.count) + short
    }

    /// The folder's name, "~" for the home folder. A worktree that Claude Code made goes by its repository's name.
    static func project(_ cwd: String, home: String) -> String {
        // Windows writes a folder either way, and Foundation there not as Claude Code does.
        if cwd.contains("\\") { return project(cwd.replacingOccurrences(of: "\\", with: "/"), home: home.replacingOccurrences(of: "\\", with: "/")) }
        func trimmed(_ path: Substring) -> Substring { path.hasSuffix("/") && path.count > 1 ? path.dropLast() : path }
        let folder = trimmed(cwd.range(of: "/.claude/worktrees/").map { cwd[..<$0.lowerBound] } ?? cwd[...])
        if folder == trimmed(home[...]) { return "~" }
        let name = HookText.basename(String(folder))
        return AmbientText.clean(name.isEmpty ? String(folder) : name)
    }
}
