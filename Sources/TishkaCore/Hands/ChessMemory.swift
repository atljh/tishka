import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// What the board looked like that a model has read, so that the next move takes no model. It knows a man by its picture, and
/// believes that only where the whole position comes of the last one by a move or two. That also tells whose move it is, and
/// that it is still the same game: who the opponent is was judged once, and holds for no other. Never written anywhere.
struct ChessMemory {
    /// A picture of the 64 squares, in red, green and blue.
    static let cell = 24, side = 8 * cell
    /// A game that has rested for longer may be another one that began alike.
    static let patience: TimeInterval = 600

    private struct Cell {
        /// What lies in the middle of the square, where no letter or number of the board does; a pixel more each way than is compared.
        var pixels: [SIMD3<Int16>] = []
        var ground = SIMD3<Int16>()
    }
    private struct Man { var name: Character, pixels: [SIMD3<Int16>], isMan: [Bool] }

    private static let inner = 16, reach = 1, outer = inner + 2 * reach

    let app: HandsApp, title: String, board: ChessBoard
    private(set) var position: ChessMoves
    private(set) var seen: Date
    private var known: [Man] = []
    /// Why the last look was not enough, in fixed words for the log.
    private(set) var miss = ""

    /// - Parameter picture: of the board as `board` has it. nil: they do not fit together, so one of them is wrong or late.
    init?(_ board: ChessBoard, _ picture: [UInt8], app: HandsApp, title: String, at time: Date) {
        guard let cells = Self.cells(picture) else { return nil }
        (self.app, self.title, self.board, seen) = (app, title, board, time)
        position = ChessMoves(men: board.men, isWhite: board.isWhite, castling: board.castling)
        for (place, cell) in cells.enumerated() {
            let isMan = Self.isMan(cell), name = board.men[board.whiteBelow ? place : 63 - place]
            guard Self.isEmpty(isMan) == (name == nil) else { return nil }
            guard let name else { continue }
            let same = Self.nearest(cell, known, within: 8)
            if let same, same.name != name { return nil }   // two names for one picture
            if same == nil { known.append(Man(name: name, pixels: cell.pixels, isMan: isMan)) }
        }
    }

    /// The same, where the page tells the position: nothing has to be known by its looks.
    init(_ board: ChessBoard, app: HandsApp, title: String, at time: Date) {
        (self.app, self.title, self.board, seen) = (app, title, board, time)
        position = ChessMoves(men: board.men, isWhite: board.isWhite, castling: board.castling)
    }

    /// The board as `picture` shows it. nil: somebody has to read it.
    mutating func read(_ picture: [UInt8], app: HandsApp?, title: String?, at time: Date) -> ChessBoard? {
        let now = follow(picture)
        if app?.isSame(as: self.app) != true || app?.pid != self.app.pid || title != self.title { miss = "another window" }
        else if !(0...Self.patience).contains(time.timeIntervalSince(seen)) { miss = "too long ago" }
        else if now == nil { miss = "not recognised" }
        else if now?.plies == 0 { miss = "the same position" }   // asked twice about it: somebody should look again
        else if now.map({ Self.isEarly($0.position.men) }) == true { miss = "a beginning" }
        else { miss = "" }
        guard miss.isEmpty, let now else { return nil }
        (position, seen) = (now.position, time)
        return board.with(now.position)
    }

    /// The same game, further on.
    mutating func advance(to position: ChessMoves, at time: Date) { (self.position, seen) = (position, time) }

    /// What the board looks like now.
    enum Look: Equatable { case picture([UInt8]), men([Character?]) }

    func follow(_ look: Look) -> (position: ChessMoves, plies: Int)? {
        switch look {
        case .picture(let picture): follow(picture)
        case .men(let men): position.reaching(men)
        }
    }

    /// Where the game has got to, if it is still the same.
    func follow(_ picture: [UInt8]) -> (position: ChessMoves, plies: Int)? {
        guard let cells = Self.cells(picture) else { return nil }
        var men: [Character?] = Array(repeating: nil, count: 64)
        for (place, cell) in cells.enumerated() where !Self.isEmpty(Self.isMan(cell)) {
            guard let man = Self.nearest(cell, known, within: 32) else { return nil }
            men[board.whiteBelow ? place : 63 - place] = man.name
        }
        return position.reaching(men)
    }

    static let start: [Character?] = Array("rnbqkbnrpppppppp") + Array(repeating: nil, count: 32) + Array("PPPPPPPPRNBQKBNR")
    /// Any new game looks like this, also one against a person.
    static func isEarly(_ men: [Character?]) -> Bool {
        zip(men, start).count(where: { $0 != nil && $0 == $1 }) >= 26
    }

    // MARK: - Pictures

    private static func cells(_ picture: [UInt8]) -> [Cell]? {
        guard picture.count == side * side * 3 else { return nil }
        return (0..<64).map { place in
            func pixel(_ x: Int, _ y: Int) -> SIMD3<Int16> {
                let at = ((place / 8 * cell + y) * side + place % 8 * cell + x) * 3
                return SIMD3(Int16(picture[at]), Int16(picture[at + 1]), Int16(picture[at + 2]))
            }
            let edge = (cell - outer) / 2, ring = 2, end = cell - 1 - ring
            var made = Cell()
            for y in 0..<outer { for x in 0..<outer { made.pixels.append(pixel(edge + x, edge + y)) } }
            // The colour of the square: most of what lies round the man. A letter or a number there is the smaller part.
            let round = (ring...end).flatMap { [pixel($0, ring), pixel($0, end), pixel(ring, $0), pixel(end, $0)] }
            for channel in 0..<3 { made.ground[channel] = round.map { $0[channel] }.sorted()[round.count / 2] }
            return made
        }
    }

    private static func distance(_ a: SIMD3<Int16>, _ b: SIMD3<Int16>) -> Int {
        let difference = a &- b
        return Int(max(abs(difference.x), abs(difference.y), abs(difference.z)))
    }
    private static func isMan(_ cell: Cell) -> [Bool] { cell.pixels.map { distance($0, cell.ground) > 18 } }
    private static func isEmpty(_ isMan: [Bool]) -> Bool { isMan.count(where: \.self) * 33 <= isMan.count }

    /// The man that this can only be. The square may have another colour now, as after a move: what is not the man is held
    /// against the square's own colour. A mistake here makes a position that no move leads to.
    /// - Parameter limit: how far off a pixel may be, on average.
    private static func nearest(_ cell: Cell, _ known: [Man], within limit: Int) -> Man? {
        var best: (man: Man, error: Int)?, other = Int.max
        for man in known {
            var least = Int.max
            for down in -reach...reach { for right in -reach...reach {   // the edges of the board are never quite the same
                var error = 0
                for y in reach..<reach + inner { for x in reach..<reach + inner {
                    let then = (y + down) * outer + x + right
                    error += distance(cell.pixels[y * outer + x], man.isMan[then] ? man.pixels[then] : cell.ground)
                } }
                least = min(least, error)
            } }
            if let now = best {
                if least < now.error {
                    if now.man.name != man.name { other = now.error }
                    best = (man, least)
                } else if now.man.name != man.name { other = min(other, least) }
            } else { best = (man, least) }
        }
        guard let best, best.error <= limit * inner * inner, other == .max || best.error * 5 <= other * 4 else { return nil }
        return best.man
    }
}
