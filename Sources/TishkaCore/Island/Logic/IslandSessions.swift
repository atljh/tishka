import Foundation

extension Island {
    /// The sessions the island knows, and what an event does to them (docs/DESIGN.md, "Sessions").
    struct Sessions: Equatable {
        static let cap = 16

        /// What an event meant beyond the record itself.
        struct Outcome: Equatable {
            /// It asks something nobody has been asked yet.
            var asks = false
            /// `.done` or `.failed`: a turn is over.
            var turn: Mood?
            /// What to call the session whose turn is over.
            var name = ""
        }

        /// Least recently active first.
        private(set) var all: [Session] = []

        /// `sessions`: what `StateFile.load` kept, at most `cap` of them.
        init(_ sessions: [Session] = []) { all = sessions }

        // MARK: Events

        /// nil: the event has nothing to do with any session the island knows or should know.
        mutating func apply(_ event: IslandEvent, id: String, now: Date) -> Outcome? {
            var outcome = Outcome()
            let project = Text.clamp(event.project, Text.title)
            if let merged = event.merged { clear(merged, from: id, project: project) }

            // Only an event that says what the session is up to brings a record into being, or its
            // tile back after a dismissal. A stray late hook of a session that is gone does neither.
            let telling: Bool
            if case .set = event.badge { telling = true } else {
                telling = event.newTurn || [.working, .listening, .needsYou, .done, .failed].contains(event.mood)
            }
            let index = all.firstIndex { $0.id == id }
            guard index != nil || telling else { return nil }
            var session = index.map { all.remove(at: $0) } ?? Session(id: id, turnSince: now, last: now)
            // A badge alone says nothing about a turn.
            if index == nil, event.mood == nil, !event.newTurn { session.state = .idle }
            let wasWaiting = session.asked != nil
            let wasResting = index != nil && session.resting

            if telling { session.hidden = false }
            session.ended = false
            session.last = now
            session.agent = Text.clamp(event.agent, Text.title) ?? session.agent
            // For hands it is the app this task ended in: the last one's says nothing about it.
            session.project = session.isHands ? project : project ?? session.project
            session.ownName = Text.clamp(event.name, Text.title) ?? session.ownName
            session.title = session.title ?? Text.clamp(event.title, Text.title)
            session.app = Text.clamp(event.app, 200) ?? session.app
            if let line = Text.clamp(event.text, Text.line) { session.activity = line }

            if event.newTurn { session.state = .working; session.turnSince = now; session.unseen = false }

            // Anything a waiting session does, short of asking again, means it was answered.
            var movedOn = wasWaiting && !event.keepsWaiting
            switch event.mood {
            case .needsYou:
                movedOn = false
                outcome.asks = ask(&session, event, now: now)
            case .done:
                session.state = .done; session.unseen = !session.isHands; movedOn = true
                outcome.turn = .done
            case .failed where event.turnEnded || session.isHands:   // hands have no turn to go on with
                session.state = .failed; session.unseen = !session.isHands; movedOn = true
                outcome.turn = .failed
            case .idle:
                if !session.resting { session.state = .idle }   // at rest already: what it finished with stands
                movedOn = true
            case .working, .listening:
                if !wasWaiting || movedOn { session.state = .working }
            case .failed, .sleep, .dance, nil:   // a tool that failed mid-turn changes the activity, nothing else
                break
            }
            if event.interrupted { session.state = .idle; session.unseen = false; movedOn = true; outcome.turn = nil }
            if movedOn {
                session.asked = nil
                outcome.asks = false
                if session.state == .waiting { session.state = .working }
            }
            if session.asked != nil { session.state = .waiting }
            // A new turn, announced or not (hands and scanned agents send no prompt).
            if wasResting, !session.resting { session.turnSince = now }

            switch event.badge {
            case .set(var badge)?:
                badge.text = Text.clamp(badge.text, Text.line) ?? ""
                badge.url = Text.webLink(badge.url)
                session.badge = badge
                session.unseen = !session.isHands
            case .clearFailures?:
                if session.badge?.kind == .tests || session.badge?.kind == .build { session.badge = nil }
            case nil:
                break
            }

            outcome.name = session.name
            if event.sessionEnded {
                session.asked = nil
                outcome.asks = false
                // Gone, unless it still has something to show for itself.
                guard session.unseen || session.badge != nil else { return outcome }
                session.ended = true
                if !session.resting { session.state = .idle }
            }
            all.append(session)
            while all.count > Self.cap {
                all.remove(at: all.dropLast().firstIndex { $0.asked == nil } ?? 0)
            }
            return outcome
        }

        /// Whether that is a question nobody has been asked yet, and not the one it had, told better.
        private func ask(_ session: inout Session, _ event: IslandEvent, now: Date) -> Bool {
            var kind = Asked.Kind.open
            var text = Text.clamp(event.text, Text.question)
            if session.isHands {   // only Tishka's own hands may put up Allow / Cancel or the checklist
                kind = event.confirm.map(Asked.Kind.confirm) ?? event.setup.map(Asked.Kind.setup) ?? .notice
                // Allow is only for what is shown to its last word: the end of a line is where a second command hides.
                if event.confirm != nil, text != nil, let asks = event.text?.trimmingCharacters(in: .whitespacesAndNewlines) {
                    text = asks
                    if asks.unicodeScalars.count > Text.confirm {
                        kind = .notice   // no answer is a no
                        text = Text.clamp(tr("Too long to show you whole, so I won't do it: \(asks)",
                                             "Слишком длинно, чтобы показать целиком, поэтому делать не буду: \(asks)"), Text.question)
                    }
                }
            }
            if var asked = session.asked {
                // It still waits, and this does not say for what: the question it has stands.
                if text == nil, kind == .open || kind == .notice { return false }
                if asked.text == text, asked.kind == kind { return false }
                let same = switch (asked.kind, kind) {
                case (.open, .open): asked.text == nil   // now it says for what
                case (.setup, .setup): true   // the checklist, with other ticks
                default: false   // a confirm that changes in any way is another one: nobody has read it yet
                }
                if same {
                    asked.text = text
                    asked.kind = kind
                    asked.open(for: QuestionCard.opensFor, now: now)
                    session.asked = asked
                    return false
                }
            }
            session.asked = Asked(text: text, kind: kind, since: session.asked?.since ?? now, at: now)
            return true
        }

        /// A pull request was merged: its "ready" badge is done, whichever session merged it.
        private mutating func clear(_ merged: IslandEvent.MergedPR, from id: String, project: String?) {
            func near(_ session: Session) -> Bool { session.id == id || (project != nil && session.project == project) }
            var hits = all.indices.filter { all[$0].badge?.kind == .pr }
            if let number = merged.number {
                hits = hits.filter { all[$0].badge?.url?.hasSuffix("/pull/\(number)") == true }
                // The same number in two repositories: only the one this event comes from.
                if Set(hits.map { all[$0].badge?.url }).count > 1 { hits = hits.filter { near(all[$0]) } }
            } else {
                hits = hits.filter { near(all[$0]) }
            }
            for index in hits { all[index].badge = nil }
        }

        // MARK: The user

        /// The user opened it. A session that is gone has nothing left to stay for.
        mutating func seen(_ id: String) {
            guard let index = all.firstIndex(where: { $0.id == id }) else { return }
            all[index].unseen = false
            if all[index].ended { all.remove(at: index) }
        }

        /// Something about the question `id` waits on, if it does.
        mutating func asked(_ id: String, _ change: (inout Asked) -> Void) {
            guard let index = all.firstIndex(where: { $0.id == id }), var asked = all[index].asked else { return }
            change(&asked)
            all[index].asked = asked
        }

        /// The × on its tile. A question that may still be answered stays; a session that is gone goes for good;
        /// any other is out of sight until it has something to say (and keeps its title for then).
        mutating func dismiss(_ id: String, now: Date) {
            guard let index = all.firstIndex(where: { $0.id == id }) else { return }
            if all[index].asked != nil, !all[index].stale(at: now) { return }
            if all[index].ended { all.remove(at: index); return }
            all[index].asked = nil
            if all[index].state == .waiting { all[index].state = .idle }
            all[index].unseen = false
            all[index].badge = nil
            all[index].hidden = true
        }

        /// Coding sessions were switched off: nobody follows them from here on, so none of them can be
        /// said to ask or to work.
        mutating func loseTrack() {
            for index in all.indices where !all[index].isHands && !all[index].resting {
                all[index].asked = nil
                all[index].state = .idle
            }
        }

        // MARK: Time

        /// Whoever has been silent for too long goes. Returns when somebody next does, or cannot be said to work any more.
        mutating func prune(now: Date) -> Date? {
            all.removeAll { session in session.expires.map { now >= $0 } ?? false }
            return all.compactMap { $0.state(at: now) == .working ? $0.last.addingTimeInterval(Session.quietFor) : $0.expires }.min()
        }

        // MARK: Reading

        /// The sessions that may show, the latest to begin its turn or to come to rest at the end: all of them, or only
        /// Tishka's own while coding sessions are switched off.
        func shown(_ showSessions: Bool) -> [Session] {
            (showSessions ? all : all.filter(\.isHands)).sorted { $0.since < $1.since }
        }

        /// Those that wait, the one to ask about first: hands' confirm or checklist, else the one whose card is
        /// up, else whoever has waited longest of those whose card has yet to come up. A question that has had
        /// its reminders makes way for them, and one the user has been to goes last: neither is forgotten, and
        /// neither keeps the next from being asked.
        static func waiting(_ sessions: [Session], now: Date) -> [Session] {
            func rank(_ asked: Asked, hands: Bool) -> Int {
                let open = QuestionCard.isOpen(asked, now: now)
                guard open || QuestionCard.willOpen(asked, now: now) else { return asked.acknowledged ? 4 : 3 }
                return hands && asked.kind != .notice ? 0 : open ? 1 : 2
            }
            return sessions.enumerated()
                .compactMap { offset, session in session.asked.map { (session: session, place: (rank($0, hands: session.isHands), $0.since, offset)) } }
                .sorted { $0.place < $1.place }
                .map { $0.session }
        }
    }
}
