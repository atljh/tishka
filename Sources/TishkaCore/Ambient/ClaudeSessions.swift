import Foundation

/// A session as Claude Code itself lists it: `claude agents --json`, its supported way to see them from outside.
public struct ClaudeSession: Sendable, Equatable {
    public enum Phase: Sendable, Equatable { case working, waiting, done, failed, stopped, idle }

    /// The id its hooks carry too.
    public var id: String
    /// What `claude attach` takes. A session without one is not in the background: it has a window of its own.
    public var job: String?
    /// What Claude Code calls it.
    public var name: String?
    public var cwd: String
    public var pid: Int32?
    public var phase: Phase
    /// With `.waiting`: what for, when it says.
    public var question: String?

    public init(id: String, job: String? = nil, name: String? = nil, cwd: String, pid: Int32? = nil, phase: Phase, question: String? = nil) {
        self.id = id; self.job = job; self.name = name; self.cwd = cwd; self.pid = pid; self.phase = phase; self.question = question
    }

    /// What the command printed. nil when that is not a list. A later Claude Code may say more: fields and
    /// values not known here, and entries that make no sense, are passed over.
    public static func list(_ printed: Data) -> [ClaudeSession]? {
        guard case .array(let entries)? = try? JSONValue.parse(printed) else { return nil }
        return entries.compactMap { entry in
            guard let id = HookMapper.session(entry["sessionId"]), let cwd = entry["cwd"]?.string else { return nil }
            let job = entry["id"]?.string.flatMap { isJob($0) ? $0 : nil }
            // Until it has a name, a background session goes by its short id.
            let name = entry["name"]?.string.map { HookText.short($0) }.flatMap { $0.isEmpty || $0 == job ? nil : $0 }
            let phase = phase(status: entry["status"]?.string, state: entry["state"]?.string)
            return ClaudeSession(id: id, job: job, name: name, cwd: cwd, pid: entry["pid"]?.int.flatMap(Int32.init(exactly:)), phase: phase,
                                 question: phase == .waiting ? question(entry["waitingFor"]?.string) : nil)
        }
    }

    /// It becomes part of a command line: only what a short id is made of will do.
    static func isJob(_ text: String) -> Bool {
        (1...64).contains(text.utf8.count) && text.utf8.first != UInt8(ascii: "-") && text.utf8.allSatisfy {
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0 | 0x20) || $0 == UInt8(ascii: "-")
        }
    }

    /// What it does right now (`status`) goes before where its work stands (`state`): a session that is answering
    /// may still be marked "blocked" from before.
    static func phase(status: String?, state: String?) -> Phase {
        switch (status, state) {
        case ("waiting", _): .waiting
        case ("busy", _), (_, "working"): .working
        case (_, "blocked"): .waiting
        case (_, "done"): .done
        case (_, "failed"): .failed
        case (_, "stopped"): .stopped
        default: .idle
        }
    }

    private static func question(_ waitingFor: String?) -> String? {
        switch waitingFor {
        case "permission prompt", "sandbox request", "worker request": tr("needs your OK", "нужно разрешение")
        case "input needed": tr("has a question for you", "есть вопрос к вам")
        default: nil
        }
    }
}

/// Turns Claude Code's list of its sessions into events for the island.
///
/// Hooks are quicker and know more, so they go first. For a session whose hooks speak, the list only adds what they
/// cannot tell, or missed: its name, that it waits for an answer after all, that the user broke it off, that it is gone.
public struct ClaudeSessionTracker {
    /// The list is a look at a moment that has passed: for this long after a hook spoke, the hook is right.
    static let settles: TimeInterval = 3
    /// Remembered at once; whoever was heard of longest ago is forgotten first.
    static let cap = 256

    /// What the island has last been told about a session.
    private struct Known {
        var phase: ClaudeSession.Phase
        var at: Date
        var hooked = false
        var listed = false
        var name: String?
        var app: String?
    }

    private let home: String
    private var known: [String: Known] = [:]
    var remembered: Int { known.count }

    /// - Parameter home: the user's home directory; a session started there is shown as "~".
    public init(home: String) { self.home = home }

    /// An event of a session's hooks, on its way to the island.
    /// - Returns: the same, with the name the session has in the list.
    public mutating func heard(_ event: IslandEvent, at now: Date) -> IslandEvent {
        guard let id = event.session, id != SessionID.hands, id != SessionID.ambient, !SessionID.isAgent(id) else { return event }
        guard !event.sessionEnded else { known[id] = nil; return event }
        var session = known[id] ?? Known(phase: .idle, at: now)
        switch event.mood {
        case .working, .listening: session.phase = .working
        case .needsYou: session.phase = .waiting
        case .done: session.phase = .done
        case .failed where event.turnEnded: session.phase = .failed
        default: if session.phase == .waiting, !event.keepsWaiting { session.phase = .working }   // it goes on: it was answered
        }
        if event.interrupted { session.phase = .idle }
        session.hooked = true
        session.at = now
        known[id] = session
        if known.count > Self.cap, let oldest = known.min(by: { $0.value.at < $1.value.at })?.key { known[oldest] = nil }
        var event = event
        event.name = event.name ?? session.name
        return event
    }

    /// - Parameters:
    ///   - seen: when the list was asked for (not when the answer came).
    ///   - app: the bundle id of the app a process runs in (its terminal), asked once per session.
    /// - Returns: what the island does not know yet, in a stable order.
    public mutating func ingest(_ list: [ClaudeSession], at seen: Date, app: (Int32) -> String? = { _ in nil }) -> [IslandEvent] {
        var events: [IslandEvent] = []
        for session in list {
            let first = known[session.id] == nil
            var was = known[session.id] ?? Known(phase: .idle, at: .distantPast)
            if !was.listed, !was.hooked, session.job == nil { was.app = session.pid.flatMap(app) }
            was.listed = true

            var event = IslandEvent(session: session.id)
            var news = false
            // What a hook has just said is newer than this list.
            if !was.hooked || seen.timeIntervalSince(was.at) >= Self.settles { news = Self.tell(session, after: was, at: seen, in: &event) }
            if news {
                was.phase = session.phase
                was.at = seen
            } else if first {
                // Over before he came: old news, and no tile. But if he remembers it at work, it no longer is.
                was.phase = session.phase
                event.mood = .idle
                news = true
            } else if session.name != was.name {
                event.keepsWaiting = true   // a new name answers no question
                news = true
            }
            was.name = session.name
            known[session.id] = was
            guard news else { continue }
            event.agent = HookMapper.agent
            event.project = AgentTracker.project(session.cwd, home: home)
            event.name = session.name
            event.app = was.app
            events.append(event)
        }
        let here = Set(list.map(\.id))
        for (id, was) in known.sorted(by: { $0.key < $1.key }) where was.listed && !here.contains(id) {
            known[id] = nil
            // One that was at work and has no hooks to say so finished by exiting, which is worth telling.
            if was.phase == .working, !was.hooked { events.append(IslandEvent(session: id, mood: .done)) }
            events.append(IslandEvent(session: id, sessionEnded: true))
        }
        return events
    }

    /// Coding sessions were switched off: all he knows from the list leaves.
    public mutating func endAll() -> [IslandEvent] {
        defer { known = [:] }
        return known.filter(\.value.listed).keys.sorted().map { IslandEvent(session: $0, sessionEnded: true) }
    }

    /// Puts what is new about the session into `event`. false: nothing is.
    private static func tell(_ session: ClaudeSession, after was: Known, at seen: Date, in event: inout IslandEvent) -> Bool {
        switch session.phase {
        case was.phase:
            // Still at it: said again from time to time, or its tile would go as that of one that died.
            guard session.phase == .working, seen.timeIntervalSince(was.at) > AgentTracker.stillBusy else { return false }
            event.mood = .working
        case .working:
            event.mood = .working
            event.newTurn = was.phase != .waiting
        case .waiting:
            event.mood = .needsYou
            event.text = was.hooked ? nil : session.question   // its hooks say it better, and may be about to
        case .done, .idle:
            guard was.phase == .working || was.phase == .waiting else { return false }
            // Its hooks tell when a turn is done. They did not: the user broke it off. And whoever was there to
            // answer a question has seen what came of it.
            if was.hooked || was.phase == .waiting { event.interrupted = true } else { event.mood = .done }
        case .failed, .stopped:
            guard was.at != .distantPast else { return false }   // before he came
            if session.phase == .stopped { event.sessionEnded = true } else { event.mood = .failed; event.turnEnded = true }
        }
        return true
    }
}
