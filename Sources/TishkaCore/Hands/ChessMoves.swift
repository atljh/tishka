import Foundation

/// What one or two moves make of a position. Whether a king is left in check only `ending` asks: the rest is to tell whether
/// one position can come of another.
struct ChessMoves {
    /// From a8 to h1, as in `ChessBoard`.
    var men: [Character?]
    var isWhite: Bool
    /// "KQkq", or what is left of it.
    var castling: String

    /// The position that `now` shows, if it is this one or this one a move or two later. With that it is known whose move it is.
    func reaching(_ now: [Character?]) -> (position: ChessMoves, plies: Int)? {
        if men == now { return (self, 0) }
        let next = after()
        if let found = next.first(where: { $0.men == now }) { return (found, 1) }
        for one in next where zip(one.men, now).count(where: { $0 != $1 }) <= 4 {   // castling changes four squares, and nothing more
            if let found = one.after().first(where: { $0.men == now }) { return (found, 2) }
        }
        return nil
    }

    enum Ending { case mate, draw }

    /// How the game has ended for whoever is to move. nil: they have a move.
    // ponytail: a pawn beside may always be taken in passing here, so a mate that only this would parry is missed; and a draw by
    // repetition or for want of men is none. A model has to look then.
    var ending: Ending? {
        var other = self
        other.isWhite.toggle()
        // Whoever may castle has a step of the king as well, and castling out of check is none.
        let hasMove = after().contains { next in zip(next.men, men).count(where: { $0 != $1 }) < 4 && !next.takesKing }
        return hasMove ? nil : other.takesKing ? .mate : .draw
    }
    private var takesKing: Bool {
        let king: Character = isWhite ? "k" : "K"
        return after().contains { !$0.men.contains(king) }
    }

    func after() -> [ChessMoves] {
        var all: [ChessMoves] = []
        func isOwn(_ man: Character) -> Bool { man.isUppercase == isWhite }
        /// - Parameter also: what changes besides.
        func add(_ from: Int, _ to: Int, as man: Character? = nil, also: [(Int, Character?)] = []) {
            var next = self
            next.men[to] = man ?? men[from]
            next.men[from] = nil
            for (square, man) in also { next.men[square] = man }
            // Whoever has moved, or was taken at home, castles no more.
            let homes: [(Character, [Int])] = [("K", [60, 63]), ("Q", [60, 56]), ("k", [4, 7]), ("q", [4, 0])]
            next.castling.removeAll { right in homes.contains { $0.0 == right && ($0.1.contains(from) || $0.1.contains(to)) } }
            next.isWhite.toggle()
            all.append(next)
        }
        func square(_ from: Int, _ right: Int, _ down: Int) -> Int? {
            let column = from % 8 + right, row = from / 8 + down
            return (0..<8).contains(column) && (0..<8).contains(row) ? row * 8 + column : nil
        }
        let straight = [(1, 0), (-1, 0), (0, 1), (0, -1)], slanted = [(1, 1), (1, -1), (-1, 1), (-1, -1)]
        for from in men.indices {
            guard let man = men[from], isOwn(man) else { continue }
            func go(_ ways: [(Int, Int)], far: Bool) {
                for (right, down) in ways {
                    var at = from
                    while let to = square(at, right, down) {
                        if let there = men[to] {
                            if !isOwn(there) { add(from, to) }
                            break
                        }
                        add(from, to)
                        if !far { break }
                        at = to
                    }
                }
            }
            switch man.lowercased() {
            case "p":
                let down = isWhite ? -1 : 1, last = isWhite ? 0 : 7
                func step(_ to: Int, also: [(Int, Character?)] = []) {
                    if to / 8 == last { for man in isWhite ? "QRBN" : "qrbn" { add(from, to, as: man) } } else { add(from, to, also: also) }
                }
                if let one = square(from, 0, down), men[one] == nil {
                    step(one)
                    if from / 8 == (isWhite ? 6 : 1), let two = square(from, 0, 2 * down), men[two] == nil { step(two) }
                }
                for right in [-1, 1] {
                    guard let to = square(from, right, down) else { continue }
                    if let there = men[to] { if !isOwn(there) { step(to) } }
                    else if from / 8 == (isWhite ? 3 : 4), let beside = square(from, right, 0), men[beside] == (isWhite ? "p" : "P") { step(to, also: [(beside, nil)]) }
                }
            case "n": go([(1, 2), (2, 1), (-1, 2), (-2, 1), (1, -2), (2, -1), (-1, -2), (-2, -1)], far: false)
            case "b": go(slanted, far: true)
            case "r": go(straight, far: true)
            case "q": go(straight + slanted, far: true)
            default:
                go(straight + slanted, far: false)
                let king = isWhite ? 60 : 4
                guard from == king else { break }
                if castling.contains(isWhite ? "K" : "k"), men[king + 1] == nil, men[king + 2] == nil { add(king, king + 2, also: [(king + 3, nil), (king + 1, men[king + 3])]) }
                if castling.contains(isWhite ? "Q" : "q"), men[king - 1] == nil, men[king - 2] == nil, men[king - 3] == nil {
                    add(king, king - 2, also: [(king - 4, nil), (king - 1, men[king - 4])])
                }
            }
        }
        return all
    }
}
