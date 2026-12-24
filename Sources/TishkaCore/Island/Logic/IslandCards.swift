import Foundation

extension Island {
    /// Meetings, the focus timer and the song: what has a tile without being a session, and what
    /// stays in the status line between messages.
    struct Cards: Equatable {
        /// A meeting keeps its place this long after it started.
        static let meetingLingers: TimeInterval = 10 * 60
        /// From this long before its start a meeting is the next thing on the list.
        static let meetingNear: TimeInterval = 2 * 60

        /// In order of arrival.
        private(set) var all: [Card] = []
        /// Cards whose tile was put away. The status line still shows them.
        private(set) var dismissed: Set<String> = []

        /// Those with a tile.
        var shown: [Card] { all.filter { !dismissed.contains($0.id) } }

        mutating func set(_ raw: Card) {
            guard let card = Self.tidy(raw) else { return }
            if let index = all.firstIndex(where: { $0.id == card.id }) {
                guard all[index] != card else { return }   // nothing new: a dismissed tile stays away
                all[index] = card
            } else {
                all.append(card)
            }
            dismissed.remove(card.id)
        }

        mutating func remove(_ id: String) {
            all.removeAll { $0.id == id }
            dismissed.remove(id)
        }

        mutating func remove(_ kind: Card.Kind) {
            for card in all where card.kind == kind { dismissed.remove(card.id) }
            all.removeAll { $0.kind == kind }
        }

        /// The × on its tile: out of sight until the card changes.
        mutating func dismiss(_ id: String) { dismissed.insert(id) }

        /// Meetings leave by themselves. Returns when the next one does.
        mutating func prune(now: Date) -> Date? {
            func over(_ card: Card) -> Date? { card.kind == .meeting ? card.at?.addingTimeInterval(Self.meetingLingers) : nil }
            for card in all where over(card).map({ now >= $0 }) == true { remove(card.id) }
            return all.compactMap(over).min()
        }

        /// What lasts in the status line: the soonest meeting, else the focus timer, else the song playing.
        func lasting(now: Date) -> (line: StatusLine, next: Date?)? {
            let meetings = all.filter { $0.kind == .meeting }
            if let meeting = meetings.min(by: { ($0.at ?? .distantFuture) < ($1.at ?? .distantFuture) }), let start = meeting.at {
                let (minutes, next) = Clockwork.countdown(to: start, unit: 60, now: now)
                let meta = minutes > 0 ? tr("in \(minutes)m", "через \(minutes) мин") : tr("now", "сейчас")
                return (StatusLine(kind: .lasting, icon: .clock, tint: .meeting, text: meeting.title, meta: meta), next)
            }
            if let focus = all.first(where: { $0.kind == .focus && $0.at != nil }), let end = focus.at {
                let (minutes, next) = Clockwork.countdown(to: end, unit: 60, now: now)
                let meta = tr("\(minutes)m left", "ещё \(minutes) мин")
                return (StatusLine(kind: .lasting, icon: .timer, tint: .focus, text: focus.title, meta: meta), next)
            }
            if let song = all.first(where: { $0.kind == .music && $0.playing != false }) {
                let text = song.note.map { "\(song.title) — \($0)" } ?? song.title
                return (StatusLine(kind: .lasting, icon: .note, tint: .music, text: Text.clamp(text, Text.line) ?? song.title), nil)
            }
            return nil
        }

        /// A card as the island keeps it: short strings, a link only if it is one, and nothing without a title.
        /// Its id is kept as it came (the feature removes the card by it), or the card is not kept.
        private static func tidy(_ raw: Card) -> Card? {
            guard !raw.id.isEmpty, raw.id.utf8.count <= 256, let title = Text.clamp(raw.title, Text.title) else { return nil }
            var card = raw
            card.title = title
            card.at = raw.at.flatMap { $0.timeIntervalSinceReferenceDate.isFinite ? $0 : nil }
            if card.kind == .meeting, card.at == nil { return nil }   // a meeting is nothing without its start
            card.url = Text.webLink(raw.url)
            card.note = Text.clamp(raw.note, Text.title)
            card.player = Text.clamp(raw.player, Text.title)
            card.held = raw.held.prefix(50).compactMap { Text.clamp($0, Text.line) }
            return card
        }
    }
}
