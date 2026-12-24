import Foundation

extension Island {
    /// The sessions the island knows, and what an event does to them (docs/DESIGN.md, "Sessions").
    struct Sessions: Equatable {
        static let cap = 16

        /// What an event meant beyond the record itself.
        struct Outcome: Equatable {
            enum Question { case none, new, updated }
            var question = Question.none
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
            session.project = project ?? session.project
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
                outcome.question = ask(&session, event, now: now)
            case .done:
                session.state = .done; session.unseen = !session.isHands; movedOn = true
                outcome.turn = .done
            case .failed where event.turnEnded:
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
                outcome.question = .none
                if session.state == .waiting { session.state = .working }
            }
            if session.asked != nil { session.state = .waiting }
            if wasResting, !session.resting {
                // A new turn, announced or not (hands and scanned agents send no prompt).
                session.turnSince = now
                if session.isHands { session.project = project }   // the app the task before ended in is not this one's
            }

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
                outcome.question = .none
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

        private func ask(_ session: inout Session, _ event: IslandEvent, now: Date) -> Outcome.Question {
            var kind = Asked.Kind.open
            if session.isHands {   // only Tishka's own hands may put up Allow / Cancel or the checklist
                kind = event.confirm.map(Asked.Kind.confirm) ?? event.setup.map(Asked.Kind.setup) ?? .notice
            }
            let text = Text.clamp(event.text, Text.question) ?? tr("Waiting for you", "Ждёт тебя")
            guard var asked = session.asked else {
                session.asked = Asked(text: text, kind: kind, since: now, at: now)
                return .new
            }
            // Already waiting. Hands knows best what it asks; a coding session keeps its question
            // unless the new one says more ("waiting for you" never replaces "needs your OK: …").
            guard session.isHands ? (asked.text != text || asked.kind != kind) : text.count > asked.text.count else { return .none }
            var another = false   // a second request, not the first one said differently
            if case .confirm(let request) = kind { another = request.id != asked.confirm?.id }
            asked.text = text
            asked.kind = kind
            if another { asked.at = now; asked.answered = false }
            session.asked = asked
            return another ? .new : .updated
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

        mutating func answered(_ id: String) {
            guard let index = all.firstIndex(where: { $0.id == id }) else { return }
            all[index].asked?.answered = true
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

        // MARK: Time

        mutating func prune(now: Date) {
            all.removeAll { session in session.expires.map { now >= $0 } ?? false }
        }

        // MARK: Reading

        /// The sessions that may show: all of them, or only Tishka's own while coding sessions are switched off.
        func shown(_ showSessions: Bool) -> [Session] {
            showSessions ? all : all.filter(\.isHands)
        }

        /// Those that wait, the one to ask about first: hands' confirm or checklist, else whoever has waited longest.
        static func waiting(_ sessions: [Session]) -> [Session] {
            func rank(_ session: Session) -> Int { session.isHands && session.asked?.kind != .notice ? 0 : 1 }
            func since(_ session: Session) -> Date { session.asked?.since ?? .distantFuture }
            return sessions.filter { $0.asked != nil }.enumerated()
                .sorted { (rank($0.element), since($0.element), $0.offset) < (rank($1.element), since($1.element), $1.offset) }
                .map(\.element)
        }
    }
}
