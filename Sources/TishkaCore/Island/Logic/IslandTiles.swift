import Foundation

extension Island {
    /// Sessions and cards as rows and one summary line (docs/DESIGN.md, "Reveal, tiles, chat").
    enum Tiles {
        static let cap = 8

        /// The rows, most pressing first, and the moment one of their minute counters next changes.
        /// - Parameters:
        ///   - sessions: as `Sessions.shown` has them, the newest last.
        ///   - unfolded: the sessions that want nothing share one row, `others`, and have their own below it only if this is
        ///     true. nil: there is no such row, everyone has their own.
        static func rows(sessions: [Session], cards: [Card], now: Date, unfolded: Bool? = nil) -> (tiles: [Tile], others: [Session], next: Date?) {
            var soon = Soonest(now: now)
            var ranked: [(rank: Double, tile: Tile)] = []
            let listed = sessions.reversed().filter(\.hasTile)   // newest first within a rank
            var others = unfolded == nil ? [] : listed.filter { !$0.wantsUser(at: now) }
            if others.count < 2 { others = [] }   // one row in place of one row saves nothing
            if !others.isEmpty { ranked.append((3, Self.row(others: others, unfolded: unfolded == true, now: now))) }
            for session in listed {
                let folds = others.contains { $0.id == session.id }
                if folds, unfolded != true { continue }   // not even made: its minutes would call for a refresh nobody sees
                let (rank, tile) = row(session, now: now, soon: &soon)
                ranked.append((folds ? 3 + rank / 10 : rank, tile))   // right below their row, before any card
            }
            for card in cards { ranked.append(row(card, now: now, soon: &soon)) }
            let sorted = ranked.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }
            // Unfolded, their row takes nobody's place: a click on it must not leave out the last of them.
            let tiles = sorted.prefix(others.isEmpty || unfolded != true ? cap : cap + 1).map(\.element.tile)
            // Crowded out by those that want something: then the summary has to count them.
            return (tiles, tiles.contains { $0.kind == .others } ? others : [], soon.date)
        }

        /// "1 working · 4 finished · 1 at rest": everyone in it is counted, once.
        private static func row(others: [Session], unfolded: Bool, now: Date) -> Tile {
            let resting = others.count { !$0.working(at: now) && !($0.unseen && ($0.state == .done || $0.state == .failed)) }
            let parts = [summary(others, waiting: 0, now: now, quiet: false), resting > 0 ? tr("\(resting) at rest", "\(resting) в покое") : ""]
            return Tile(id: SessionID.others, kind: .others, mark: .icon(unfolded ? .unfolded : .folded), tint: .neutral,
                        title: parts.filter { !$0.isEmpty }.joined(separator: " · "),
                        status: unfolded ? tr("Hide", "Скрыть") : tr("Show", "Показать"), dismissible: false)
        }

        /// "2 working · 1 needs you", "All quiet".
        /// - Parameter quiet: say so when there is nothing to count. Under a card that is open it would not be true.
        static func summary(_ sessions: [Session], waiting: Int, now: Date, quiet: Bool = true) -> String {
            let working = sessions.filter { $0.hasTile && $0.working(at: now) }.count
            let finished = sessions.filter { $0.hasTile && $0.unseen && ($0.state == .done || $0.state == .failed) }.count
            var parts: [String] = []
            if working > 0 { parts.append(tr("\(working) working", Russian.working(working))) }
            if waiting > 0 { parts.append(tr(waiting == 1 ? "1 needs you" : "\(waiting) need you", Russian.waiting(waiting))) }
            if finished > 0 { parts.append(tr("\(finished) finished", Russian.finished(finished))) }
            return parts.isEmpty && quiet ? tr("All quiet", "Всё тихо") : parts.joined(separator: " · ")
        }

        /// The summary's counts in Russian. Apart from `summary` so that their forms can be checked
        /// without switching the whole process, and every test running beside that one, to Russian.
        enum Russian {
            static func working(_ count: Int) -> String { "\(count) \(L10n.plural(count, "работает", "работают", "работают"))" }
            static func waiting(_ count: Int) -> String { "\(count) \(L10n.plural(count, "ждёт", "ждут", "ждут")) вас" }
            static func finished(_ count: Int) -> String { "\(count) \(L10n.plural(count, "завершена", "завершены", "завершено"))" }
        }

        static var onYourMac: String { tr("On your Mac", "На вашем Mac") }
        static var needsYou: String { tr("Needs you", "Ждёт вас") }

        // MARK: A session

        private static func row(_ session: Session, now: Date, soon: inout Soonest) -> (Double, Tile) {
            let hands = session.isHands
            let heading = session.heading
            var tile = Tile(id: session.id, kind: .working, mark: hands ? .icon(.cursor) : .dot(hue: session.hue), tint: .working,
                            title: hands ? onYourMac : heading ?? session.name,
                            subtitle: hands || heading == nil ? nil : session.project, status: "")
            func unlessSeen(_ status: String) -> String {
                session.unseen ? tr("\(status) · not seen", "\(status) · не открыто") : status
            }

            if let asked = session.asked {
                tile.kind = asked.confirm == nil ? .waiting : .approval
                tile.mark = .icon(asked.confirm == nil ? .question : .shield)
                tile.tint = .attention
                tile.status = asked.confirm == nil ? needsYou : tr("Allow or cancel", "Разрешить или отменить")
                tile.activity = session.activity.isEmpty ? nil : session.activity
                tile.emphasized = true
                // Putting a question away would not answer it, until the session has been silent long enough to be gone.
                tile.dismissible = session.stale(at: now)
                if !tile.dismissible { soon.add(session.last.addingTimeInterval(Session.quietFor)) }
                return (0, tile)
            }
            if hands, session.resting {   // the last task, named by the app it ended in, if it was in one
                tile.kind = .task
                tile.tint = .accent
                tile.title = session.project ?? onYourMac
                tile.status = session.activity.isEmpty ? tr("Done", "Готово") : session.activity
                return (5, tile)
            }
            if let badge = session.badge {
                switch badge.kind {
                case .pr:
                    tile.kind = .pr; tile.mark = .icon(.pullRequest); tile.tint = .done
                    tile.status = badge.text.isEmpty ? tr("PR ready", "PR готов") : badge.text
                case .tests:
                    tile.kind = .testsFailed; tile.mark = .icon(.failed); tile.tint = .failed; tile.emphasized = true
                    tile.status = badge.text.isEmpty ? tr("Tests failed", "Тесты не прошли") : badge.text
                case .build:
                    tile.kind = .buildFailed; tile.mark = .icon(.hammer); tile.tint = .failed; tile.emphasized = true
                    tile.status = badge.text.isEmpty ? tr("Build failed", "Сборка не удалась") : badge.text
                }
                return (badge.kind == .pr ? 2 : 1, tile)
            }
            switch session.state(at: now) {
            case .done:
                tile.kind = .done; tile.tint = .done
                tile.status = unlessSeen(tr("Done", "Готово"))
            case .idle:
                tile.kind = .idle; tile.tint = .neutral
                tile.status = unlessSeen(tr("Idle", "Простаивает"))
            case .failed:
                tile.kind = .stopped; tile.tint = .failed; tile.emphasized = session.unseen
                tile.status = unlessSeen(tr("Stopped", "Остановлено"))
                if session.unseen { return (2.5, tile) }
            case .working, .waiting:
                let (minutes, next) = Clockwork.steps(from: session.turnSince.addingTimeInterval(30), every: 60, now: now)
                soon.add(next)
                tile.status = minutes > 0 ? tr("Working · \(minutes)m", "Работает · \(minutes) мин") : tr("Working", "Работает")
                tile.activity = session.activity.isEmpty ? nil : session.activity
                return (3, tile)
            }
            return (5, tile)
        }

        // MARK: A card

        private static func row(_ card: Card, now: Date, soon: inout Soonest) -> (Double, Tile) {
            switch card.kind {
            case .meeting:
                let start = card.at ?? now
                let (minutes, next) = Clockwork.minutes(until: start, now: now)
                soon.add(next)
                let near = start.addingTimeInterval(-Cards.meetingNear)
                if now < near { soon.add(near) }
                let status = minutes > 0 ? tr("In \(minutes) min", "Через \(minutes) мин") : tr("Now", "Сейчас")
                return (now < near ? 4 : 0.5,
                        Tile(id: card.id, kind: .meeting, mark: .icon(.calendar), tint: .meeting, title: card.title, status: status))
            case .focus:
                let held = card.held.count
                guard let end = card.at else {   // the timer is over: what was kept quiet
                    // The card is called "Held back" by now, and so is the status: the row keeps the timer's name.
                    return (6, Tile(id: card.id, kind: .heldBack, mark: .icon(.moon), tint: .focus, title: tr("Focus", "Фокус"),
                                    status: tr("Held back · \(held)", "Отложено · \(held)"),
                                    activity: Text.clamp(card.held.joined(separator: " · "), Text.line)))
                }
                let (minutes, next) = Clockwork.minutes(until: end, now: now)
                soon.add(next)
                var status = tr("\(minutes) min left", "Осталось \(minutes) мин")
                if held > 0 { status += tr(" · \(held) held", " · отложено \(held)") }
                return (6, Tile(id: card.id, kind: .focus, mark: .icon(.moon), tint: .focus, title: card.title, status: status))
            case .music:
                let playing = card.playing != false
                let state = playing ? tr("Playing", "Играет") : tr("Paused", "Пауза")
                return (5.5, Tile(id: card.id, kind: .music, mark: .icon(playing ? .play : .pause), tint: playing ? .music : .neutral,
                                  title: card.title, status: card.note.map { "\(state) · \($0)" } ?? state))
            }
        }
    }
}
