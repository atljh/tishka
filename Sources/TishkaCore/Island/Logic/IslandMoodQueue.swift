import Foundation

extension Island {
    /// Which mood shows when.
    ///
    /// The state says what he is doing (`base`: asking, listening, working, asleep, idle). Things
    /// that just happened (done, failed, a dance) play on top of that for a moment and are queued,
    /// so a burst of events neither flickers nor lags behind.
    struct MoodQueue: Equatable {
        /// A mood that is not rest shows at least this long.
        static let minShow: TimeInterval = 1.2
        static let maxQueued = 2

        private(set) var current = Mood.idle
        private(set) var previous = Mood.idle
        private(set) var since = Date.distantPast
        private var queue: [Mood] = []
        /// What the state called for when the moment on show began.
        private var under = Mood.idle

        static func priority(_ mood: Mood) -> Int {
            switch mood {
            case .idle, .sleep: 0
            case .listening, .working: 1
            case .done, .dance: 2
            case .failed: 3
            case .needsYou: 4
            }
        }

        /// How long a mood plays before the state's own mood is back. nil: it holds.
        static func length(_ mood: Mood) -> TimeInterval? {
            switch mood {
            case .done: 2.6
            case .failed: 2.8
            case .dance: 8
            default: nil
            }
        }

        /// Something happened that is worth a moment: `.done`, `.failed`, `.dance`. A repeat counts once.
        mutating func push(_ mood: Mood) {
            guard Self.length(mood) != nil, mood != (queue.last ?? current) else { return }
            queue.append(mood)
            if queue.count > Self.maxQueued { queue.removeFirst() }
        }

        /// Move on as far as `now` allows; `base` is the mood the state calls for.
        /// Returns when to call again for the mood's own sake (nil: not before `base` changes).
        mutating func advance(base: Mood, now: Date) -> Date? {
            // While a question waits nothing else gets a turn.
            queue.removeAll { Self.priority($0) < Self.priority(base) }
            since = min(since, now)   // the clock may have been set back
            while true {
                let settled = since.addingTimeInterval(Self.minShow)
                let mayLeave = Self.priority(current) == 0 || now >= settled
                if !queue.isEmpty {
                    guard mayLeave else { return settled }
                    // The most important first, the oldest among equals; whatever was queued before it is stale.
                    var best = 0
                    for index in queue.indices where Self.priority(queue[index]) > Self.priority(queue[best]) { best = index }
                    let next = queue[best]
                    queue.removeFirst(best + 1)
                    if next != current { enter(next, at: now) }
                    under = base
                    continue
                }
                if let length = Self.length(current) {
                    let end = since.addingTimeInterval(length)
                    if now >= end { enter(base, at: now); continue }
                    // Something new to do cuts a moment short (a question, the user starting to
                    // talk, a new prompt). The same work still going on underneath does not.
                    guard Self.priority(base) > 0, base != under else { return end }
                    guard mayLeave else { return settled }
                    enter(base, at: now)
                    continue
                }
                guard base != current else { return nil }
                guard mayLeave else { return settled }
                enter(base, at: now)
            }
        }

        private mutating func enter(_ mood: Mood, at now: Date) {
            previous = current
            current = mood
            since = now
        }
    }
}
