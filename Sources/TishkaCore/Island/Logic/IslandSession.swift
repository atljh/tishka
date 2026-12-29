import Foundation

extension Island {
    /// What the island remembers of one session: a coding agent's, or Tishka's own hands'.
    struct Session: Equatable {
        enum State: String, Codable { case working, waiting, done, failed, idle }

        /// One that has said nothing for this long is not at work any more, and leaves unless it has news.
        static let quietFor: TimeInterval = 30 * 60
        /// One that is finished and seen, for this long.
        static let restsFor: TimeInterval = 10 * 60
        /// One that is finished and not yet seen, or has news.
        static let unseenFor: TimeInterval = 24 * 3600

        let id: String
        var agent: String?
        var project: String?
        /// What Claude Code calls it. Not kept on disk: the list says it again.
        var ownName: String?
        /// What it is about, until it has a name. The first one wins.
        var title: String?
        /// Bundle id of the app it runs in.
        var app: String?
        /// Its last line.
        var activity = ""
        var state = State.working
        /// When the turn in progress began: "Working · 3m" counts from here.
        var turnSince: Date
        /// Its last event. Expiry counts from here.
        var last: Date
        var badge: Badge?
        /// Finished, or has news, and nobody has opened it yet.
        var unseen = false
        /// What it waits for. Set exactly while `state == .waiting`.
        var asked: Asked?
        /// Its tile was dismissed. It is back with the next event that says what the session is up to.
        var hidden = false
        /// The session itself is gone; the record stays only until it has been seen.
        var ended = false

        /// Whether a session may have this id. Tiles are opened and put away by their ids, so those of
        /// the cards are taken (see `Card.id`); and ids are kept on disk, so an endless one is refused.
        static func mayBeCalled(_ id: String) -> Bool {
            (1...256).contains(id.utf8.count) && id != SessionID.ambient
                && id != SessionID.others && id != "music" && id != "focus" && !id.hasPrefix("meeting:")
        }

        var isHands: Bool { id == SessionID.hands }
        /// A session without a project folder has no tile (but may still ask a question).
        var hasTile: Bool { (isHands || project != nil) && !hidden }
        /// It has something for the user, so it has a row of its own whatever the others do: it asks, it has a badge, or it
        /// stopped and nobody has looked.
        func wantsUser(at now: Date) -> Bool {
            asked != nil || !isHands && (badge != nil || unseen && state(at: now) == .failed)
        }
        var resting: Bool { state == .done || state == .failed || state == .idle }
        /// Since when it is what it is. It gives the row its place: by the last word of each, those at work would trade
        /// places with every tool, under the pointer too.
        var since: Date { resting ? last : turnSince }
        var hue: Double { Text.hue(project ?? id) }
        /// What to call it in a line: "fix the login", "api", "Codex".
        var name: String { ownName ?? project ?? agent ?? "Claude Code" }
        /// With its project beside it, where there is room for both.
        var fullName: String { ownName.flatMap { own in project.map { "\(own) · \($0)" } } ?? name }
        /// What to call it where there is room to say what it is about.
        var heading: String? { ownName ?? title ?? agent }

        /// When it leaves by itself. nil: never, somebody has to answer or dismiss it.
        var expires: Date? {
            if asked != nil { return hasTile ? nil : last.addingTimeInterval(Self.quietFor) }
            return last.addingTimeInterval(unseen ? Self.unseenFor : resting ? Self.restsFor : Self.quietFor)
        }

        /// Silent for so long that it cannot be said to work any more, and that the user may put its question away.
        func stale(at now: Date) -> Bool { now >= last.addingTimeInterval(Self.quietFor) }

        /// What to say it is doing. Killed at work, or the Mac went down: the last word of that turn is
        /// not coming, and news nobody has seen must not keep it at work for a day. The record itself
        /// stays as it was: if it does say something, the turn goes on, and its clock with it.
        func state(at now: Date) -> State { state == .working && stale(at: now) ? .idle : state }
        func working(at now: Date) -> Bool { state(at: now) == .working && !hidden }
    }

    /// The question a session waits on, and how far it has come with asking it.
    struct Asked: Equatable {
        enum Kind: Equatable {
            /// A coding session asks in its terminal.
            case open
            /// Hands says something that is answered on screen.
            case notice
            case confirm(ConfirmRequest)
            case setup(SetupState)
        }
        /// nil: it waits, and nobody said for what.
        var text: String?
        var kind: Kind
        /// When the session began to wait: whoever has waited longest is asked about first.
        var since: Date
        /// When this very request arrived: a confirm's keys are armed a moment after.
        var at: Date
        /// Allow or Cancel has been pressed; hands has not moved on yet.
        var answered = false
        /// The user has gone to see about it: its card does not come up by itself any more.
        private(set) var acknowledged = false
        /// How often the card came up by itself: when the question was first on top, then to remind.
        var turns = 0
        /// When it may next. Overdue by the time the questions before this one have made way.
        var nextTurn = Date.distantPast
        /// The card shows until then (and for as long as the island is being looked at). nil: folded.
        var openUntil: Date?

        mutating func open(for seconds: TimeInterval, now: Date) {
            let until = now.addingTimeInterval(seconds)
            openUntil = max(openUntil ?? until, until)
        }

        mutating func acknowledge() {
            acknowledged = true
            openUntil = nil
        }

        var confirm: ConfirmRequest? {
            if case .confirm(let request) = kind { return request }
            return nil
        }
    }
}
