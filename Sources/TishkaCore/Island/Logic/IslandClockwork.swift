import Foundation

extension Date {
    /// This moment, or `length` from `now` if it is further off than that by now: the clock was set back, and what was to
    /// end in a few seconds would stay for as long as it was set back.
    func within(_ length: TimeInterval, of now: Date) -> Date { min(self, now.addingTimeInterval(length)) }
}

extension Island {
    /// The earliest moment something is still due.
    struct Soonest {
        let now: Date
        private(set) var date: Date?

        init(now: Date) { self.now = now }

        mutating func add(_ candidate: Date?) {
            guard let candidate else { return }
            // Whatever is due by `now` has to be dealt with before the next deadline is named:
            // one that is not in the future would have the shell call back at once, for ever.
            assert(candidate > now, "a deadline was left unhandled")
            if candidate > now, candidate < date ?? .distantFuture { date = candidate }
        }
    }

    /// Numbers that change with the clock. Each is found by comparing dates, not by dividing an
    /// interval, so a tick that arrives exactly at `next` already sees the new number.
    enum Clockwork {
        private static let limit = 1e15

        /// How many of the moments `first`, `first + period`, … have come by `now`, and the next one.
        static func steps(from first: Date, every period: TimeInterval, now: Date) -> (count: Int, next: Date) {
            func moment(_ index: Int) -> Date { first.addingTimeInterval(Double(index) * period) }
            let estimate = now.timeIntervalSince(first) / period
            // A date from nowhere (a damaged file) must not send the loops below counting for ever.
            guard estimate.isFinite, estimate < limit else { return (estimate > 0 ? Int(limit) : 0, .distantFuture) }
            var count = Int(max(estimate, 0))
            while count > 0, moment(count - 1) > now { count -= 1 }
            while moment(count) <= now { count += 1 }
            return (count, moment(count))
        }

        /// Whole `unit`s left until `end`, rounded to the nearest, and the moment that number drops.
        static func countdown(to end: Date, unit: TimeInterval, now: Date) -> (left: Int, next: Date?) {
            /// From this moment on fewer than `count` are left.
            func drop(_ count: Int) -> Date { end.addingTimeInterval(-(Double(count) - 0.5) * unit) }
            let estimate = (end.timeIntervalSince(now) / unit).rounded()
            guard estimate.isFinite, estimate < limit else { return (estimate > 0 ? Int(limit) : 0, nil) }
            var left = Int(max(estimate, 0))
            while left > 0, drop(left) <= now { left -= 1 }
            while drop(left + 1) > now { left += 1 }
            return (left, left > 0 ? drop(left) : nil)
        }
    }
}
