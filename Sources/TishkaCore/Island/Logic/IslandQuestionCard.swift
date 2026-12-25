import Foundation

extension Island {
    /// The question on top and its card (docs/DESIGN.md, "Questions"): the twelve seconds, the
    /// reminders and the confirm keys. How far a question has come with them is kept in its `Asked`,
    /// so one that makes way for another goes on from there: it reminds three times, not three
    /// times more, and once the user has opened it, not at all. Then the next has its turn.
    struct QuestionCard: Equatable {
        static let opensFor: TimeInterval = 12
        static let remindsEvery: TimeInterval = 30
        static let remindsFor: TimeInterval = 6
        static let maxReminders = 3
        /// A confirm takes Allow this long after it appeared: a key already on its way down approves nothing.
        static let armsAfter: TimeInterval = 0.6

        private(set) var keysHeld = false

        /// Is Allow / Cancel on `question` still to be had?
        static func answerable(_ question: Asked, approving: Bool, now: Date) -> ConfirmRequest? {
            guard let confirm = question.confirm, !question.answered, now < confirm.deadline else { return nil }
            if approving, now < question.at.addingTimeInterval(armsAfter) { return nil }
            return confirm
        }

        /// A yes or a no in typed words; nil: something else. A voice has no yes (`VoiceAnswer`), a keyboard does.
        static func typed(_ text: String) -> Bool? {
            if VoiceAnswer.isNo(text) { return false }
            let words = NoiseFilter.words(text).filter { !VoiceAnswer.beside.contains($0) }
            return !words.isEmpty && words.allSatisfy(yes.contains) ? true : nil
        }
        private static let yes: Set<String> = ["yes", "y", "yep", "yeah", "ok", "okay", "sure", "allow", "да", "ага", "угу", "ок", "окей", "хорошо",
                                               "давай", "давайте", "можно", "конечно", "разрешаю", "разрешить", "continue", "продолжай", "продолжайте"]

        static func isOpen(_ question: Asked?, now: Date) -> Bool {
            guard let question else { return false }
            if let confirm = question.confirm, now < confirm.deadline { return true }   // up until answered for, or void
            return question.openUntil != nil
        }

        /// Its card has yet to come up by itself, for the first time or to remind. Not once the user has
        /// opened or answered it, or it is too late to.
        static func willOpen(_ question: Asked, now: Date) -> Bool {
            !question.acknowledged && !question.answered && question.turns <= maxReminders && question.confirm.map { now < $0.deadline } ?? true
        }

        /// Open, remind, fold, hold or release the keys, as `now` calls for. `held`: the island is
        /// being looked at, so nothing folds. Returns when to look again.
        mutating func advance(top: inout Asked?, held: Bool, now: Date, effects: inout [Effect]) -> Date? {
            var soon = Soonest(now: now)
            var hold = false
            if var question = top {
                let confirm = question.confirm.flatMap { now < $0.deadline ? $0 : nil }
                question.nextTurn = question.nextTurn.within(Self.remindsEvery, of: now)
                question.openUntil = question.openUntil?.within(Self.opensFor, of: now)
                if Self.willOpen(question, now: now) {
                    if now >= question.nextTurn {
                        if question.turns > 0 { effects.append(.chime(.needsYou)) }   // before the first it chimed as it came
                        question.open(for: question.turns > 0 ? Self.remindsFor : Self.opensFor, now: now)
                        question.turns += 1
                        question.nextTurn = now.addingTimeInterval(Self.remindsEvery)
                    }
                    if question.turns <= Self.maxReminders { soon.add(question.nextTurn) }
                }
                if confirm == nil, !held, let until = question.openUntil, now >= until { question.openUntil = nil }

                let armed = question.at.addingTimeInterval(Self.armsAfter)
                hold = confirm != nil && !question.answered && now >= armed
                if let confirm {
                    soon.add(confirm.deadline)
                    if !question.answered, now < armed { soon.add(armed) }
                } else if !held {
                    soon.add(question.openUntil)
                }
                top = question
            }
            if hold != keysHeld {
                keysHeld = hold
                effects.append(.holdConfirmKeys(hold))
            }
            return soon.date
        }
    }
}
