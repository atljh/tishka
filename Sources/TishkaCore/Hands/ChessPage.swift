import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A chessboard as the page itself describes it. Chess.com and lichess make every man an element of its own whose classes say
/// what it is, and a browser hands those classes out with the rest: the whole position in some thirty milliseconds, and exact.
struct ChessPage: Equatable {
    /// From a8 to h1, as in `ChessBoard`.
    let men: [Character?]
    /// The 64 squares, in pt.
    let area: CGRect
    let whiteBelow: Bool
    /// nil: the page does not say whose move it is. `isMarked`: the last move is marked. Without that the first move of a
    /// puzzle may be still to come, though the page says already whose the next one is.
    let isWhite: Bool?, isMarked: Bool
    /// Where a pawn that has just gone two squares can be taken.
    let passant: String?
    /// By the address, and only where that leaves no doubt. nil: somebody has to look who that is.
    let opponent: ChessBoard.Opponent?
    /// The puzzle is done, and where the next one is to be had.
    let isOver: Bool, next: CGRect?

    /// nil: there is no board, or more than one, or it is not all in sight, or a man is on his way.
    init?(_ page: HandsPage) {
        let men = page.parts.compactMap { part in Self.man(part.classes).map { (sign: $0, part: part) } }
        guard men.count(where: { $0.sign == "K" }) == 1, men.count(where: { $0.sign == "k" }) == 1 else { return nil }
        let side = men.map(\.part.frame.width).sorted()[men.count / 2]
        func isEight(_ length: CGFloat) -> Bool { side >= 12 && abs(length - 8 * side) <= side / 4 }
        let boards = page.parts.map(\.frame).filter { frame in
            isEight(frame.width) && isEight(frame.height) && men.count { frame.contains($0.part.frame.middle) } * 2 > men.count
        }
        guard let area = boards.min(by: { $0.width < $1.width }), page.sight.insetBy(dx: -2, dy: -2).contains(area) else { return nil }
        /// The place counted from the upper left. nil: between two squares, or beside the board.
        func place(_ frame: CGRect) -> Int? {
            let x = (frame.midX - area.minX) / area.width * 8, y = (frame.midY - area.minY) / area.height * 8
            guard (0..<8).contains(x), (0..<8).contains(y), abs(x - x.rounded(.down) - 0.5) < 0.2, abs(y - y.rounded(.down) - 0.5) < 0.2 else { return nil }
            return Int(y) * 8 + Int(x)
        }
        // Where the page names the square, that is where a man stands: one that has glided there is said to lie where it began, for
        // good. Which way round the board is, most of them tell all the same. Without names the board says it of itself.
        let named = men.filter { Self.square($0.part.classes) != nil }, turned: Bool
        if named.isEmpty {
            let ways = Set(page.parts.flatMap(\.classes)).intersection(["orientation-white", "orientation-black"])
            guard ways.count == 1 else { return nil }
            turned = ways.contains("orientation-black")
        } else {
            guard named.count == men.count else { return nil }
            func agree(_ turned: Bool) -> Int { named.count { man in place(man.part.frame).map { turned ? 63 - $0 : $0 } == Self.square(man.part.classes) } }
            let (up, down) = (agree(false), agree(true))
            guard up != down, max(up, down) >= 2 else { return nil }
            turned = down > up
        }
        func square(_ part: HandsPage.Part) -> Int? { Self.square(part.classes) ?? place(part.frame).map { turned ? 63 - $0 : $0 } }
        var board: [Character?] = Array(repeating: nil, count: 64)
        for man in men {
            guard let square = square(man.part), board[square] == nil else { return nil }
            board[square] = man.sign
        }
        // The man that stands on one of the two squares of the last move has made it.
        let marks = Set(page.parts.filter { !$0.classes.isEmpty && !Self.marks.isDisjoint(with: $0.classes) }.compactMap(square))
        let moved = marks.filter { board[$0] != nil }, texts = page.parts.compactMap(\.text)
        if marks.count == 2, moved.count == 1, let to = moved.first, let man = board[to], let from = marks.first(where: { $0 != to }) {
            (isWhite, isMarked) = (man.isLowercase, true)
            let other: Character = man == "P" ? "p" : "P", file = to % 8
            let isBeside = file > 0 && board[to - 1] == other || file < 7 && board[to + 1] == other
            let isTwo = (man == "P" || man == "p") && abs(to - from) == 16
            passant = isTwo && isBeside ? ChessBoard.name(ofSquare: (from + to) / 2) : nil
        } else {
            let white = texts.contains { Self.whiteMoves.matches($0) }, black = texts.contains { Self.blackMoves.matches($0) }
            // Before the first move no page says whose it is, and it is always White's.
            let first: Bool? = board == ChessMemory.start ? true : nil
            (isWhite, isMarked, passant) = (white == black ? first : white, marks.count > 1, nil)
        }
        (self.men, self.area, whiteBelow, opponent) = (board, area, !turned, Self.opponent(at: page.address))
        isOver = texts.contains { Self.over.matches($0) }
        next = page.parts.first { $0.text.map(Self.nextOne.matches) == true && $0.frame.width >= 8 && page.sight.contains($0.frame) }?.frame
    }

    /// For whoever sits below, which on these pages is the user. nil: it is not their move, or nobody can tell, or a rule is broken.
    var board: ChessBoard? {
        guard let opponent, let isWhite, isWhite == whiteBelow else { return nil }
        let empty = ChessBoard.empty
        // ponytail: castling wherever king and rook are at home; whether they have moved and come back no page says.
        guard var board = try? ChessBoard(fen: "\(empty) \(isWhite ? "w" : "b") -", men: men, castling: "KQkq", area: area, whiteBelow: whiteBelow, opponent: opponent) else { return nil }
        board.passant = passant ?? "-"
        return board
    }

    /// Whom one plays there. Only addresses at which nobody else can sit: a battle and a race are against people, and at any other
    /// a model looks who it is.
    static func opponent(at address: String) -> ChessBoard.Opponent? {
        guard !people.matches(address) else { return nil }
        return puzzles.matches(address) ? .nobody : bots.matches(address) ? .computer : nil
    }
    private static let puzzles = HandsPattern(#"^(?:(?:www\.)?chess\.com(?:/[a-z]{2})?/puzzles|lichess\.org/training)(?:/|$)"#)
    private static let bots = HandsPattern(#"^(?:www\.)?chess\.com(?:/[a-z]{2})?/(?:play|game)/computer(?:/|$)"#)
    private static let people = HandsPattern(#"battle|rush|race"#)

    private static let marks: Set<String> = ["highlight", "last-move"]
    private static let whiteMoves = HandsPattern(#"^(?:white to move|find the best move for white\.?|ход белых|белые начинают|найдите лучший ход за белых\.?)$"#)
    private static let blackMoves = HandsPattern(#"^(?:black to move|find the best move for black\.?|ход ч[её]рных|ч[её]рные начинают|найдите лучший ход за ч[её]рных\.?)$"#)
    private static let over = HandsPattern(#"^(?:solved!?|success!|puzzle complete!|решено!?|задача решена!?|успех!)$"#)
    private static let nextOne = HandsPattern(#"^[^\p{L}]*(?:next puzzle|continue training|следующая задача|продолжить тренировку)$"#)   // behind an icon

    /// "piece wn square-56", in any order, or "white knight".
    private static func man(_ classes: [String]) -> Character? {
        if classes.contains("piece") {
            guard let code = classes.first(where: { $0.count == 2 && "wb".contains($0.first!) && "kqrbnp".contains($0.last!) }), square(classes) != nil else { return nil }
            return code.first == "w" ? Character(code.uppercased().suffix(1).description) : code.last
        }
        guard !classes.contains("ghost"), !classes.contains("fading"), classes.contains("white") != classes.contains("black"),
              let kind = kinds.first(where: { classes.contains($0.key) })?.value else { return nil }
        return classes.contains("white") ? Character(kind.uppercased()) : kind
    }
    private static let kinds: [String: Character] = ["king": "k", "queen": "q", "rook": "r", "bishop": "b", "knight": "n", "pawn": "p"]

    /// "square-56" is e6: the file, and then the rank.
    private static func square(_ classes: [String]) -> Int? {
        for name in classes where name.hasPrefix("square-") {
            let signs = name.dropFirst(7).compactMap(\.wholeNumberValue)
            if signs.count == 2, name.count == 9, (1...8).contains(signs[0]), (1...8).contains(signs[1]) { return (8 - signs[1]) * 8 + signs[0] - 1 }
        }
        return nil
    }
}
