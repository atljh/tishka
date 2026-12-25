import Foundation

extension Island {
    /// What he says in the status line for a few seconds, one thing after the other.
    struct Messages: Equatable {
        static let showsFor: TimeInterval = 4
        static let cap = 3
        /// A nudge that had to wait this long (the chat was left open) is no longer news.
        static let staleAfter: TimeInterval = 300

        struct Message: Equatable {
            var text: String
            var meta: String?
            /// nil: the mood's.
            var icon: LineIcon?
            /// Tints the line. nil: whatever his mood is while it shows.
            var mood: Mood?
            var at: Date
            /// How a task of his hands ended.
            var hands = false
        }

        private(set) var queue: [Message] = []
        /// When the first in the queue has had its time. nil: it is not on show.
        private(set) var until: Date?

        var current: Message? { until == nil ? nil : queue.first }

        mutating func say(_ message: Message) {
            queue.append(message)
            if queue.count > Self.cap {   // the oldest gives way, even mid-sentence
                queue.removeFirst()
                until = nil
            }
        }

        /// His hands are at something else by now, or that has ended too.
        mutating func forgetHands() {
            if queue.first?.hands == true { until = nil }
            queue.removeAll(where: \.hands)
        }

        /// `canShow`: the line is free (no card is open, nothing is being dictated). A message that
        /// gets covered starts over afterwards. Returns when the one on show has had its time.
        mutating func advance(canShow: Bool, now: Date) -> Date? {
            guard canShow else { until = nil; return nil }
            until = until?.within(Self.showsFor, of: now)
            if let end = until, now >= end {
                queue.removeFirst()
                until = nil
            }
            if until == nil {
                queue.removeAll { now >= $0.at.addingTimeInterval(Self.staleAfter) }
                if !queue.isEmpty { until = now.addingTimeInterval(Self.showsFor) }
            }
            return until
        }
    }
}
