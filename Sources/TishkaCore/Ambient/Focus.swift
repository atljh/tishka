import Foundation

/// The focus timer: 25 minutes of work, 5 of rest, again and again until it is stopped.
public enum FocusPhase: Sendable, Equatable {
    case off
    /// A work block. Nudges that are not urgent are held back until it ends.
    case work(until: Date)
    /// The break after a block. The next block starts by itself when it ends.
    case rest(until: Date)

    var isWork: Bool {
        if case .work = self { return true }
        return false
    }
}

extension AmbientEngine {
    /// How long a work block lasts, and the break after it.
    public static let focusWork: TimeInterval = 25 * 60
    public static let focusRest: TimeInterval = 5 * 60
    /// The newest lines the focus tile keeps; a player skipping through an album must not grow it without end.
    static let heldLimit = 20

    /// Start a focus session, or stop it. Stopping during the break only cancels the next block.
    public func focus(_ on: Bool) {
        if on {
            beginWork(now())
        } else {
            let wasWorking = focusPhase.isWork
            focusPhase = .off
            if wasWorking {
                settleFocus()
                say(tr("Focus off", "Фокус выключен"))
            }
        }
        reschedule()
    }

    var focusDeadline: Date? {
        switch focusPhase {
        case .off: nil
        case .work(let until), .rest(let until): until
        }
    }

    func advanceFocus(_ now: Date) {
        // The clock may have been set back: no block is longer than a block.
        if case .work(let until) = focusPhase, until > now + Self.focusWork {
            focusPhase = .work(until: now + Self.focusWork)
            ports.emit(.card(focusCard))
        } else if case .rest(let until) = focusPhase {
            focusPhase = .rest(until: until.within(Self.focusRest, of: now))
        }
        if case .work(let until) = focusPhase, now >= until {
            let restEnds = until + Self.focusRest
            focusPhase = .rest(until: restEnds)
            settleFocus()
            // Noticed only after the break was over too (the Mac slept): there is no break left to announce.
            if now < restEnds { say(tr("Break · \(Int(Self.focusRest / 60)) min", "Перерыв · \(Int(Self.focusRest / 60)) мин"), icon: .figure) }
        }
        if case .rest(let until) = focusPhase, now >= until { beginWork(now) }
    }

    private func beginWork(_ now: Date) {
        // Restarting a block that is already running is silent.
        if !focusPhase.isWork { say(tr("Focus · \(Int(Self.focusWork / 60)) min", "Фокус · \(Int(Self.focusWork / 60)) мин")) }
        held = []
        focusPhase = .work(until: now + Self.focusWork)
        ports.emit(.card(focusCard))
    }

    /// A block is over: what it held back stays as a tile until it is looked at; nothing held, no tile.
    private func settleFocus() {
        ports.emit(held.isEmpty ? .removeCard(Self.focusCardID) : .card(focusCard))
    }

    static let focusCardID = "focus"

    var focusCard: Card {
        if case .work(let until) = focusPhase {
            return Card(id: Self.focusCardID, kind: .focus, title: tr("Focus", "Фокус"), at: until, held: held)
        }
        return Card(id: Self.focusCardID, kind: .focus, title: tr("Held back", "Отложено"), held: held)
    }
}
