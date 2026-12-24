import Foundation

extension Island {
    /// When the question card is open (docs/DESIGN.md, "Questions"). Who waits, and for what, is
    /// in the sessions; this keeps the twelve seconds, the reminders and the confirm keys.
    struct QuestionCard: Equatable {
        static let opensFor: TimeInterval = 12
        static let remindsEvery: TimeInterval = 30
        static let remindsFor: TimeInterval = 6
        static let maxReminders = 3
        /// A confirm takes Allow this long after it appeared: a key already on its way down approves nothing.
        static let armsAfter: TimeInterval = 0.6

        /// The card shows until then (and for as long as the island is being looked at). nil: folded.
        private(set) var openUntil: Date?
        /// nil: no reminder is due any more.
        private(set) var remindAt: Date?
        private(set) var reminders = 0
        /// Whose question was on top last time, to notice the next one coming up.
        private(set) var top: String?
        private(set) var keysHeld = false

        /// A question is new: show it, and start reminding from the beginning.
        mutating func open(now: Date) {
            openUntil = now.addingTimeInterval(Self.opensFor)
            reminders = 0
            remindAt = now.addingTimeInterval(Self.remindsEvery)
        }

        /// The question on top reads differently now: show it again.
        mutating func reopen(now: Date) {
            openUntil = now.addingTimeInterval(Self.opensFor)
        }

        /// The user has it: no more chimes.
        mutating func quiet() { remindAt = nil }

        /// The user went to answer it: fold, and no more chimes.
        mutating func acknowledge() { openUntil = nil; remindAt = nil }

        /// Is Allow / Cancel on `question` still to be had?
        static func answerable(_ question: Asked, approving: Bool, now: Date) -> ConfirmRequest? {
            guard let confirm = question.confirm, !question.answered, now < confirm.deadline else { return nil }
            if approving, now < question.at.addingTimeInterval(armsAfter) { return nil }
            return confirm
        }

        func isOpen(_ question: Asked?, now: Date) -> Bool {
            guard let question else { return false }
            if let confirm = question.confirm, now < confirm.deadline { return true }   // up until answered for, or void
            return openUntil != nil
        }

        /// Remind, fold, hold or release the keys, as `now` calls for. `held`: the island is being
        /// looked at, so nothing folds. Returns when to look again.
        mutating func advance(top session: Session?, held: Bool, now: Date, effects: inout [Effect]) -> Date? {
            guard let session, let question = session.asked else {
                if keysHeld { effects.append(.holdConfirmKeys(false)) }
                self = QuestionCard()
                return nil
            }
            if top != session.id {   // the one before it was answered, or sessions were switched back on
                top = session.id
                open(now: now)
            }
            let confirm = question.confirm.flatMap { now < $0.deadline ? $0 : nil }
            if question.confirm != nil, confirm == nil { remindAt = nil }   // too late to answer: nothing to be reminded of
            if let due = remindAt, now >= due {
                reminders += 1
                effects.append(.chime(.needsYou))
                let until = now.addingTimeInterval(Self.remindsFor)
                openUntil = max(openUntil ?? until, until)
                remindAt = reminders < Self.maxReminders ? now.addingTimeInterval(Self.remindsEvery) : nil
            }
            if confirm == nil, !held, let until = openUntil, now >= until { openUntil = nil }

            let armed = question.at.addingTimeInterval(Self.armsAfter)
            let hold = confirm != nil && !question.answered && now >= armed
            if hold != keysHeld {
                keysHeld = hold
                effects.append(.holdConfirmKeys(hold))
            }

            var soon = Soonest(now: now)
            soon.add(remindAt)
            if let confirm {
                soon.add(confirm.deadline)
                if !question.answered, now < armed { soon.add(armed) }
            } else if !held {
                soon.add(openUntil)
            }
            return soon.date
        }
    }
}
