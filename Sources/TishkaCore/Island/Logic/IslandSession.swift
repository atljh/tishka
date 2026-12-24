import Foundation

extension Island {
    /// What the island remembers of one session: a coding agent's, or Tishka's own hands'.
    struct Session: Equatable {
        enum State: String, Codable { case working, waiting, done, failed, idle }

        /// A session that has said nothing for this long is taken off the island.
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

        var isHands: Bool { id == SessionID.hands }
        /// A session without a project folder has no tile (but may still ask a question).
        var hasTile: Bool { (isHands || project != nil) && !hidden }
        var resting: Bool { state == .done || state == .failed || state == .idle }
        var working: Bool { state == .working && !hidden }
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

        /// Its question has been up so long without a word from the session that the user may put it away.
        func stale(at now: Date) -> Bool { now >= last.addingTimeInterval(Self.quietFor) }
    }

    /// The question a session waits on.
    struct Asked: Equatable {
        enum Kind: Equatable {
            /// A coding session asks in its terminal.
            case open
            /// Hands says something that is answered on screen.
            case notice
            case confirm(ConfirmRequest)
            case setup(SetupState)
        }
        var text: String
        var kind: Kind
        /// When the session began to wait: whoever has waited longest is asked about first.
        var since: Date
        /// When this very request arrived: a confirm's keys are armed a moment after.
        var at: Date
        /// Allow or Cancel has been pressed; hands has not moved on yet.
        var answered = false

        var confirm: ConfirmRequest? {
            if case .confirm(let request) = kind { return request }
            return nil
        }
    }
}
