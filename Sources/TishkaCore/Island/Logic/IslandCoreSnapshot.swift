import Foundation

extension Island.Core {
    /// "zzz" comes this long after his eyes closed.
    static let zzzAfter: TimeInterval = 3.5

    /// Everything on show at `now`, and the moment it next changes by the clock alone.
    /// Call after `advance(to: now)`: nothing in here is overdue.
    func snapshot(at now: Date) -> (IslandSnapshot, Date?) {
        var soon = Island.Soonest(now: now)
        var snapshot = IslandSnapshot()
        snapshot.mood = mood.current
        snapshot.previousMood = mood.previous
        snapshot.moodSince = mood.since

        let shown = self.shown
        let waiting = Island.Sessions.waiting(shown, now: now)
        let asking = waiting.first.flatMap { unfolds($0, at: now) ? $0 : nil }
        if let session = asking, let asked = session.asked {
            let kind: Question.Kind
            switch asked.kind {
            case .open: kind = .open
            case .notice: kind = .notice
            case .setup(let state): kind = .setup(state)
            // Past its deadline nothing can be answered any more: the buttons go.
            case .confirm(let request): kind = .confirm(asked: asked.at, deadline: request.deadline, answered: asked.answered || now >= request.deadline)
            }
            snapshot.question = Question(session: session.id, title: session.isHands ? Self.title(of: session) : session.fullName,
                                         text: asked.text ?? tr("Waiting for you", "Ждёт вас"), kind: kind)
        }
        snapshot.waitingCount = waiting.count
        snapshot.work = workShown(at: now)
        snapshot.chat = chat.shown
        snapshot.dictation = dictated

        // Whose card is open has no row below it: the same words would stand there twice.
        let above = asking?.id ?? (snapshot.work == nil ? nil : SessionID.hands), others = shown.filter { $0.id != above }
        snapshot.revealed = reveal.isOn(now)
        var folded: [Island.Session] = []
        if snapshot.revealed {   // rows are drawn only then, and only then are their minutes kept fresh
            let rows = Island.Tiles.rows(sessions: others, cards: cards.shown, now: now, unfolded: reveal.unfolded)
            (snapshot.tiles, folded) = (rows.tiles, rows.others)
            soon.add(rows.next)
        }
        // Nor is whoever the row of the others counts counted above it.
        let counted = others.filter { session in !folded.contains { $0.id == session.id } }
        let quiet = above == nil && Island.Tiles.summary(folded, waiting: 0, now: now, quiet: false).isEmpty
        snapshot.summary = Island.Tiles.summary(counted, waiting: waiting.count { $0.id != above }, now: now, quiet: quiet)

        snapshot.handsFree = handsFree
        snapshot.speaking = speaking
        snapshot.mic = handsFree || dictatingSince != nil
        snapshot.mirror = mirrorUntil != nil
        let cardOpen = asking != nil || snapshot.work != nil || chatShown
        snapshot.line = line(at: now, cardOpen: cardOpen, folded: waiting.first, waiting: waiting.count, soon: &soon)
        return (snapshot, soon.date)
    }

    /// Whose question it is: the session by its name, its project or its agent, or Tishka himself.
    private static func title(of session: Island.Session) -> String {
        session.isHands ? Island.Tiles.onYourMac : session.name
    }

    /// The one line beside the notch, highest first: dictation, a message, what lasts, "zzz".
    private func line(at now: Date, cardOpen: Bool, folded: Island.Session?, waiting: Int, soon: inout Island.Soonest) -> StatusLine? {
        if let since = dictatingSince {
            let (seconds, next) = Island.Clockwork.steps(from: since.addingTimeInterval(1), every: 1, now: now)
            soon.add(next)
            let clock = "\(seconds / 60):\(seconds % 60 < 10 ? "0" : "")\(seconds % 60)"
            return StatusLine(kind: .dictating, icon: .mic, tint: .listening, text: tr("Dictating", "Диктовка"), meta: clock)
        }
        if cardOpen { return nil }   // the card has the floor
        if let message = messages.current {
            return StatusLine(kind: .message, icon: message.icon ?? Island.Text.icon(message.mood),
                              tint: Island.Text.tint(message.mood ?? mood.current), text: message.text, meta: message.meta)
        }
        if let session = folded {   // its card is folded: the question stays in sight
            let text = "\(Island.Tiles.needsYou) · \(Self.title(of: session))"
            return StatusLine(kind: .lasting, icon: .exclamation, tint: .attention, text: Island.Text.clamp(text, Island.Text.line) ?? text,
                              meta: waiting > 1 ? "+\(waiting - 1)" : nil)
        }
        if let lasting = cards.lasting(now: now) {
            soon.add(lasting.next)
            return lasting.line
        }
        if mood.current == .sleep {
            let yawned = mood.since.addingTimeInterval(Self.zzzAfter)
            if now >= yawned { return StatusLine(kind: .asleep, icon: .moon, tint: .neutral, text: "zzz") }
            soon.add(yawned)
        }
        return nil
    }
}
