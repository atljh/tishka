import Foundation

extension Island {
    /// Whether the tiles show: while the pointer is on the island, and for a while after a shortcut.
    struct Reveal: Equatable {
        /// The tiles fold this long after the pointer left, so brushing the edge does not close them.
        static let foldsAfter: TimeInterval = 0.4

        private(set) var pointerOn = false
        /// Shown without the pointer until then.
        private(set) var until: Date?
        /// The longest that can be from now.
        private var length: TimeInterval = 0

        mutating func hover(_ on: Bool, now: Date) {
            guard on != pointerOn else { return }
            pointerOn = on
            if !on { show(for: Self.foldsAfter, now: now) }
        }

        mutating func show(for seconds: TimeInterval, now: Date) {
            guard seconds.isFinite, seconds > 0 else { return }
            let end = now.addingTimeInterval(seconds)
            length = until == nil ? seconds : max(length, seconds)
            until = max(until ?? end, end)
        }

        func isOn(_ now: Date) -> Bool { pointerOn || until.map { now < $0 } == true }

        /// Returns when the tiles fold by themselves (nil: not while the pointer is there).
        mutating func advance(now: Date) -> Date? {
            until = until?.within(length, of: now)
            if let end = until, now >= end { until = nil }
            return pointerOn ? nil : until
        }
    }
}
