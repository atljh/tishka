import Foundation

/// A session as Claude Code itself lists it: `claude agents --json`, its supported way to see them from outside.
public struct ClaudeSession: Sendable, Equatable {
    /// `.died`: marked as working, and there is no process, which Claude Code keeps for as long as there is work.
    /// `.unknown`: there is no telling. A menu is open, or a later version has a new word for it.
    public enum Phase: Sendable, Equatable {
        case working, waiting, done, failed, stopped, idle, died, unknown

        var atRest: Bool { self == .done || self == .failed || self == .stopped || self == .idle || self == .died }
    }

    /// The id its hooks carry too.
    public var id: String
    /// What `claude attach` takes. A session without one is not in the background: it has a window of its own.
    public var job: String?
    /// What Claude Code calls it.
    public var name: String?
    public var cwd: String
    public var pid: Int32?
    public var phase: Phase
    /// Its process says so itself, now. If not, it is the mark on its work, which may still be that of the turn before.
    public var live: Bool
    /// With `.waiting`: what for, when it says.
    public var question: String?

    public init(id: String, job: String? = nil, name: String? = nil, cwd: String, pid: Int32? = nil, phase: Phase, live: Bool = true, question: String? = nil) {
        self.id = id; self.job = job; self.name = name; self.cwd = cwd; self.pid = pid; self.phase = phase; self.live = live; self.question = question
    }

    /// What the command printed. nil when that is not a list. A later Claude Code may say more: fields and
    /// values not known here, and entries that make no sense, are passed over.
    public static func list(_ printed: Data) -> [ClaudeSession]? {
        guard case .array(let entries)? = try? JSONValue.parse(printed) else { return nil }
        var list: [ClaudeSession] = []
        for session in entries.compactMap(read) {
            // One conversation can be open in two terminals, and some versions list one twice: whichever needs him more stands for both.
            if let twin = list.firstIndex(where: { $0.id == session.id }) {
                if session.urgency > list[twin].urgency { list[twin] = session }
            } else { list.append(session) }
        }
        return list
    }

    private static func read(_ entry: JSONValue) -> ClaudeSession? {
        guard let id = HookMapper.session(entry["sessionId"]), let cwd = entry["cwd"]?.string else { return nil }
        let job = entry["id"]?.string.flatMap { isJob($0) ? $0 : nil }
        let name = entry["name"]?.string.flatMap { isMadeUp($0, job: job, cwd: cwd) ? nil : HookText.short($0) }
        var (phase, live) = Self.phase(status: entry["status"]?.string, state: entry["state"]?.string)
        let waitingFor = entry["waitingFor"]?.string
        // In a terminal that is mostly a menu the user has opened himself (`/model`, `/resume`).
        if job == nil, phase == .waiting, waitingFor == "dialog open" { (phase, live) = (.unknown, false) }
        return ClaudeSession(id: id, job: job, name: name?.isEmpty == false ? name : nil, cwd: cwd, pid: entry["pid"]?.int.flatMap(Int32.init(exactly:)),
                             phase: phase, live: live, question: phase == .waiting ? question(waitingFor) : nil)
    }

    private var urgency: Int { phase == .waiting ? 3 : phase == .working ? 2 : pid != nil ? 1 : 0 }
    /// Only a mark, and wrong news if it is left from the turn before, or if its process is just being started again.
    /// (Done is right even then: this turn is over too.)
    fileprivate var doubtful: Bool { !live && (phase == .waiting || phase == .failed || phase == .stopped || phase == .died) }

    /// It becomes part of a command line: only what a short id is made of will do.
    static func isJob(_ text: String) -> Bool {
        (1...64).contains(text.utf8.count) && text.utf8.first != UInt8(ascii: "-") && text.utf8.allSatisfy {
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0 | 0x20) || $0 == UInt8(ascii: "-")
        }
    }

    /// Until it has a name, a background session goes by its short id, and one in a terminal by its folder and two
    /// characters ("api-3f"). The first thing it was asked says more than either.
    private static func isMadeUp(_ name: String, job: String?, cwd: String) -> Bool {
        if let job { return name == job }
        // Of the folder's name it takes four words and 40 characters, and makes a "-" of whatever is no Latin letter or digit.
        // It is the folder it was started in: in a worktree it may have been the repository's.
        return [cwd.split(separator: "/").last.map(String.init) ?? "", AgentTracker.project(cwd, home: "")].contains { folder in
            let words = folder.split(whereSeparator: \.isWhitespace).prefix(4).joined(separator: " ").lowercased()
            let slug = words.replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression).prefix(40).trimmingCharacters(in: ["-"])
            return name.range(of: "^\(slug.isEmpty ? "claude" : slug)-[0-9a-f]{2}$", options: .regularExpression) != nil
        }
    }

    /// Where its work stands (`state`) goes before "busy": Claude Code marks a session that is answering as "working", whatever its
    /// mark was. With any other mark it only has a command running that it left behind.
    static func phase(status: String?, state: String?) -> (phase: Phase, live: Bool) {
        switch (status, state) {
        case ("waiting", _): (.waiting, true)
        case (_, "blocked"): (.waiting, false)
        case (_, "done"): (.done, false)
        case (_, "failed"): (.failed, false)
        case (_, "stopped"): (.stopped, false)
        case ("busy", _): (.working, true)
        case (_?, "working"): (.working, false)   // between two steps of its own
        case (nil, "working"): (.died, false)
        case ("idle", nil): (.idle, true)
        default: (.unknown, false)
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
    /// A list shows the moment it was asked for: what a hook said later, or this shortly before, is newer.
    static let settles: TimeInterval = 3
    /// How long a list may be on its way: its command is given five seconds.
    static let onItsWay: TimeInterval = 10
    /// What only a mark says has to stand this long: it is brought up to date some seconds after the turn. So has a
    /// question that its hooks have not told of: they may be about to, and say it better.
    static let stands: TimeInterval = 5
    /// Sessions that only their hooks told of, remembered at once; whoever was heard of longest ago is forgotten first.
    static let cap = 256

    private struct Known {
        /// What the island has last been told, and when. `.distantPast`: nothing yet.
        var phase: ClaudeSession.Phase
        var told = Date.distantPast
        /// When its hooks last spoke. nil: they do not, and the list speaks for it.
        var heard: Date?
        /// When a list last showed it at rest, since then; and whether it has been busy for minutes after that.
        var rested: Date?, stirred = false
        /// Its hooks said that the turn is over, unless they send Claude back once more: the list tells which.
        var mayGoOn = false
        /// Its hooks said that it ended. Kept so that a list from before that does not bring it back.
        var ended = false
        /// A list has had it. The last one had not.
        var listed = false, missing = false
        /// What the list has and he has not told yet, for it has to stand a while; and since when.
        var pending: (phase: ClaudeSession.Phase, since: Date)?
        var background = false
        var name: String?, project: String?, app: String?

        func isNewer(than asked: Date) -> Bool { heard.map { asked.timeIntervalSince($0) < (mayGoOn ? 0 : settles) } ?? false }
        /// The turn is over, and it was the hooks that said so.
        var toldOver: Bool { phase.atRest && heard == told }

        /// The clock has been set back: what he remembers lies ahead, and would outrank every list until that hour has come again.
        mutating func setBack(to asked: Date) {
            let ahead = max(told, pending?.since ?? told).timeIntervalSince(asked)
            guard ahead > onItsWay else { return }
            told -= ahead
            heard? -= ahead
            pending?.since -= ahead
        }
    }

    private let home: String
    private var known: [String: Known] = [:]
    var remembered: Int { known.count }

    /// - Parameters:
    ///   - home: the user's home directory; a session started there is shown as "~".
    ///   - tiles: where the island keeps its sessions from one launch to the next. One that left while he was closed has
    ///     nobody else to say so.
    public init(home: String, tiles: URL? = nil) {
        self.home = home
        for tile in tiles.map({ Island.StateFile.load($0, now: Date()).sessions }) ?? [] where tile.agent == HookMapper.agent {
            known[tile.id] = Known(phase: .idle, listed: true)
        }
    }

    /// The last list had something that only another one can settle.
    public var unsure: Bool { known.values.contains { $0.missing || $0.pending != nil } }

    /// An event of a session's hooks, on its way to the island.
    /// - Returns: the same, with the name and the project the session has in the list.
    public mutating func heard(_ event: IslandEvent, at now: Date) -> IslandEvent {
        guard let id = event.session, id != SessionID.hands, id != SessionID.ambient, !SessionID.isAgent(id) else { return event }
        var event = event
        // One in the background outlives its process, which may be stopped after an hour at rest: what it asked still
        // stands. The list tells when it is gone.
        if event.sessionEnded, known[id]?.background == true { event.sessionEnded = false; event.keepsWaiting = true }
        var session = known[id] ?? Known(phase: .working)
        // Closed long after its turn, by its window say: whoever did that has seen it. A `claude -p` run ends with its turn.
        // ponytail: one that a slow Stop hook of the user's holds up is taken for closed too, and so is a `claude -p` run that waited for a
        // command of its own. `SessionEnd` does not tell them apart.
        if event.sessionEnded, session.phase.atRest, now.timeIntervalSince(session.told) > Self.onItsWay { event.interrupted = true }
        if session.told == .distantPast || session.ended {
            guard event.mood != nil || event.sessionEnded else { return event }   // a word that does not say what it is doing is no beginning
            session.phase = .working
            session.listed = false   // the next list tells whether it has it: some never do
        }
        // A question that only the list has told of stands until the list says otherwise: what a hook tells may be work beside it.
        if session.phase == .waiting, session.heard == nil, !event.newTurn, event.mood != .needsYou || event.text == nil { event.keepsWaiting = true }
        // Sent back to work once, it may be again, and no hook tells. The list does, if it has the session; a `claude -p` run ends without it.
        if event.sessionEnded, session.mayGoOn { event.mood = .done; event.text = tr("done", "готово") }
        session.mayGoOn = event.mayGoOn && session.listed
        if session.mayGoOn { event.mood = .working; event.text = nil; event.keepsWaiting = false }
        let stillAsks = session.phase == .waiting && event.keepsWaiting
        switch event.mood {
        case .needsYou: session.phase = .waiting
        case .done: session.phase = .done
        case .failed where event.turnEnded: session.phase = .failed
        case .working, .listening: if !stillAsks { session.phase = .working }
        default: if session.phase == .waiting, !stillAsks { session.phase = .working }   // it goes on: it was answered
        }
        if event.interrupted || event.sessionEnded { session.phase = .idle }
        session.ended = event.sessionEnded
        // What goes on beside a question says nothing of its answer, so the list may.
        if session.phase != .waiting || !event.keepsWaiting { session.heard = now }
        session.told = now
        session.missing = false
        session.pending = nil
        session.rested = nil
        session.stirred = false
        known[id] = session
        let unlisted = known.filter { !$0.value.listed }
        if unlisted.count > Self.cap, let oldest = unlisted.min(by: { $0.value.told < $1.value.told }) { known[oldest.key] = nil }

        event.name = event.name ?? session.name
        event.project = session.project ?? event.project   // a hook tells the folder the session is in at the moment
        return event
    }

    /// - Parameters:
    ///   - asked: when the list was asked for (not when the answer came).
    ///   - app: the bundle id of the app a process runs in (its terminal), asked once per session.
    /// - Returns: what the island does not know yet, in a stable order.
    public mutating func ingest(_ list: [ClaudeSession], at asked: Date, app: (Int32) -> String? = { _ in nil }) -> [IslandEvent] {
        var events: [IslandEvent] = []
        for id in known.keys { known[id]?.setBack(to: asked) }
        for session in list {
            var was = known[session.id] ?? Known(phase: .idle)
            let first = was.told == .distantPast, late = was.isNewer(than: asked)
            if first, was.project == nil, session.job == nil { was.app = session.pid.flatMap(app) }
            was.listed = true
            was.missing = false
            was.background = session.job != nil
            was.project = AgentTracker.project(session.cwd, home: home)
            if was.ended {
                guard !late else { known[session.id] = was; continue }
                was.ended = false
                was.heard = nil
                if session.phase.atRest { was.phase = session.phase }   // its hooks have told how it ended
            }

            if !late, session.phase.atRest {
                if was.stirred { was.heard = nil }   // busy for minutes, and no hook told of it: they tell nothing any more
                was.rested = asked
            }
            var news = late ? nil : Self.news(of: session, first: first, after: &was, at: asked)
            if news == nil, session.name != nil, session.name != was.name { news = IslandEvent(keepsWaiting: true) }   // a new name answers no question
            was.name = session.name
            known[session.id] = was
            guard var event = news else { continue }
            event.session = session.id
            event.agent = HookMapper.agent
            event.project = was.project
            event.name = session.name
            event.app = was.app
            events.append(event)
        }
        let here = Set(list.map(\.id))
        for (id, was) in known.sorted(by: { $0.key < $1.key }) where (was.listed || was.ended) && !here.contains(id) && !was.isNewer(than: asked) {
            // One list may be cut short: only a second one without it means that it is gone. The user has closed it, or moved
            // it to the background under another id: nothing to announce, and nothing left to show. (But who was last heard of
            // before this launch may have finished unseen.)
            known[id]?.missing = true
            guard was.missing || was.ended else { continue }
            known[id] = nil
            if !was.ended { events.append(IslandEvent(session: id, interrupted: was.told != .distantPast, sessionEnded: true)) }
        }
        return events
    }

    /// Coding sessions were switched off: all he knows from the list leaves.
    public mutating func endAll() -> [IslandEvent] {
        defer { known = [:] }
        return known.filter(\.value.listed).keys.sorted().map { IslandEvent(session: $0, sessionEnded: true) }
    }

    /// What the island does not know yet about a session. nil: nothing.
    private static func news(of session: ClaudeSession, first: Bool, after was: inout Known, at asked: Date) -> IslandEvent? {
        let before = was
        was.pending = nil
        /// Hooks that say nothing for minutes are gone, or have nothing to say: then the list speaks for it.
        let silent = before.heard.map { asked.timeIntervalSince($0) > AgentTracker.stillBusy } ?? true
        var event = IslandEvent()
        switch session.phase {
        case .unknown:
            return nil
        case _ where first && session.phase.atRest:
            // Over before he came: old news, and no tile. But if he remembers it at work, it no longer is.
            event.mood = .idle
        case before.phase where !first:
            // Still at it: said again from time to time, or its tile would go as that of one that died.
            guard session.phase == .working, asked.timeIntervalSince(before.told) > AgentTracker.stillBusy else { return nil }
            event.mood = .working
        case .working:
            // The turn is over if they said so, and they tell of the next one: what is still busy is a command left running, or a compaction,
            // and a mark knows no better. Helpers that an Esc does not stop have hooks of their own.
            guard !before.toldOver else {
                was.stirred = before.rested.map { asked.timeIntervalSince($0) > AgentTracker.stillBusy } ?? false
                return nil
            }
            if silent, before.phase.atRest { was.heard = nil }
            event.mood = .working
            event.newTurn = before.phase.atRest && !first
        case .waiting:
            event.mood = .needsYou
            event.text = before.heard == nil ? session.question : nil
        case .failed:
            guard !before.toldOver else { return nil }
            event.mood = .failed
            event.turnEnded = true
        case .stopped:
            event.sessionEnded = true
        case .done, .idle, .died:
            // Until then it is at work if they say so: only its helpers may be, and the session itself looks idle.
            guard !before.phase.atRest, silent || before.phase == .waiting || before.mayGoOn else { return nil }
            // Its hooks tell when a turn is done. They did not: the user broke it off. And whoever was there to
            // answer a question has seen what came of it. One that died is not done.
            if before.mayGoOn, session.phase != .died {
                event.mood = .done
                (was.heard, was.mayGoOn) = (asked, false)   // they had said so
            } else if before.heard != nil || before.phase == .waiting || session.phase == .died { event.interrupted = true } else { event.mood = .done }
        }
        if !first, session.doubtful || session.phase == .waiting && before.heard != nil {
            let since = before.pending.flatMap { $0.phase == session.phase ? $0.since : nil } ?? asked
            guard asked.timeIntervalSince(since) >= stands else {
                was.pending = (session.phase, since)
                return nil
            }
        }
        was.phase = first && session.phase == .died ? .failed : session.phase   // it will be marked so, and that is old news too
        was.told = asked
        if was.phase == .waiting { was.heard = nil }   // they did not tell of this question, and will not tell of its answer
        return event
    }
}

/// When to ask for the list. Claude Code's folder rings when there may be news; in between, a slow round catches what
/// rings no bell.
public struct ClaudeRounds {
    /// Counted from the end of the look before. What rang may reach the list a moment later: after a bell he looks once more.
    static let echo: TimeInterval = 5, whileBusy: TimeInterval = 15, atRest: TimeInterval = 60
    /// The least time between two looks, whatever rings. It grows while bells bring nothing new, and further while the command fails.
    static let shortest: TimeInterval = 3, idleBells: TimeInterval = 15, broken: TimeInterval = 300

    private var gap = shortest
    private var ended = Date.distantPast
    /// It has rung since the last look began. That look was for a bell itself.
    private var rang = false, answers = false

    public init() {}

    /// A bell. Returns when to look.
    public mutating func rings(at now: Date) -> Date {
        rang = true
        return now.addingTimeInterval(min(gap, max(0, gap - now.timeIntervalSince(ended))))   // `min`: the clock may have been set back
    }

    public mutating func begins() {
        answers = rang
        rang = false
    }

    /// The command failed. Returns when to try again: no bell brings that forward.
    public mutating func fails(at now: Date) -> Date {
        ended = now
        gap = min(Self.broken, max(Self.idleBells, gap * 2))
        return now.addingTimeInterval(gap)
    }

    /// - Parameters:
    ///   - news: it brought something the island did not know.
    ///   - busy: a session works or waits.
    ///   - unsure: it had something that only another look can settle.
    /// - Returns: when to look next, if nothing rings.
    public mutating func ends(news: Bool, busy: Bool, unsure: Bool, at now: Date) -> Date {
        ended = now
        gap = news || !answers ? Self.shortest : min(Self.idleBells, gap * 2)
        return now.addingTimeInterval(rang ? gap : answers || unsure ? max(Self.echo, gap) : busy ? Self.whileBusy : Self.atRest)
    }
}
