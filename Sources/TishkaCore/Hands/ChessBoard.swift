import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A chess position as the model read it from the screen, and where the board lies there. The move comes from an engine: no
/// language model plays well, and each of them is sure of its move.
public struct ChessBoard: Sendable, Equatable {
    /// Who sits on the other side. Against a person a move from an engine is cheating.
    public enum Opponent: String, Sendable, CaseIterable { case computer, nobody, person }

    /// The men as FEN writes them, from a8 to h1.
    private(set) var men: [Character?]
    private(set) var isWhite: Bool
    private(set) var castling: String
    /// The 64 squares, in pt.
    let area: CGRect
    let whiteBelow: Bool
    let opponent: Opponent
    /// The square behind a pawn that has just gone two, if one of the others could take it there.
    var passant = "-"
    static let empty = "8/8/8/8/8/8/8/8"
    /// Not one move, but the puzzle or the game to its end.
    var goesOn = false

    /// Nothing the model has read is trusted: the engine takes any position, and answers it with nonsense.
    /// - Parameter known: the men, where nobody had to write them down.
    init(fen: String, men known: [Character?]? = nil, castling rights: String? = nil, area: CGRect, whiteBelow: Bool, opponent: Opponent) throws {
        let fields = fen.split(separator: " "), ranks = fields.first?.split(separator: "/", omittingEmptySubsequences: false) ?? []
        guard fields.count >= 2, ranks.count == 8, ["w", "b"].contains(fields[1]) else { throw HandsError("fen must have eight ranks and then w or b for whose move it is") }
        var men: [Character?] = []
        for (index, rank) in ranks.enumerated() {
            var row: [Character?] = []
            for sign in rank {
                if let empty = "12345678".contains(sign) ? sign.wholeNumberValue : nil { row += Array(repeating: nil, count: empty) }
                else if "KQRBNPkqrbnp".contains(sign) { row.append(sign) }
                else { throw HandsError("there is no man called \(String(sign).jsonQuoted) in a fen") }
            }
            guard row.count == 8 else { throw HandsError("rank \(8 - index) of the fen has \(row.count) squares and not 8: read the board again") }
            men += row
        }
        if let known { men = known }
        guard men.count(where: { $0 == "K" }) == 1, men.count(where: { $0 == "k" }) == 1 else { throw HandsError("each side has one king: read the board again") }
        guard !(men.prefix(8) + men.suffix(8)).contains(where: { $0 == "P" || $0 == "p" }) else { throw HandsError("no pawn stands on rank 1 or 8: read the board again") }
        // Only what can still be true: whether the king has moved and come back nobody sees.
        let homes: [(Character, Int, Character, Int, Character)] = [("K", 60, "K", 63, "R"), ("Q", 60, "K", 56, "R"), ("k", 4, "k", 7, "r"), ("q", 4, "k", 0, "r")]
        let asked = rights ?? (fields.count > 2 ? String(fields[2]) : "-")
        let castling = String(homes.filter { asked.contains($0.0) && men[$0.1] == $0.2 && men[$0.3] == $0.4 }.map(\.0))
        self.men = men; self.castling = castling.isEmpty ? "-" : castling; isWhite = fields[1] == "w"
        self.area = area; self.whiteBelow = whiteBelow; self.opponent = opponent
    }

    /// The same board with the men as they stand now.
    func with(_ position: ChessMoves) -> ChessBoard {
        var board = self
        (board.men, board.isWhite, board.castling, board.passant) = (position.men, position.isWhite, position.castling.isEmpty ? "-" : position.castling, "-")
        return board
    }

    var fen: String {
        let ranks = (0..<8).map { rank in
            var text = "", empty = 0
            for man in men[rank * 8..<rank * 8 + 8] {
                guard let man else { empty += 1; continue }
                text += (empty > 0 ? "\(empty)" : "") + String(man)
                empty = 0
            }
            return text + (empty > 0 ? "\(empty)" : "")
        }
        // ponytail: en passant only where a page tells what moved last, as a picture does not; ask the model for it if that capture is missed.
        return "\(ranks.joined(separator: "/")) \(isWhite ? "w" : "b") \(castling) \(passant) 0 1"
    }

    // MARK: - The engine

    /// What an engine that speaks xboard's language is told. Without `force` it plays the side it had before; `easy`: it does
    /// not go on thinking afterwards. With twenty seconds left for the whole game it takes half a second for a move.
    var script: String { script(seconds: 20) }
    func script(seconds: Int) -> String { "xboard\nnew\nforce\neasy\nlevel 0 1 0\ntime \(seconds * 100)\nsetboard \(fen)\ngo\n" }

    /// Whether a line that the engine prints is its answer: a move, or how the game has ended.
    public static func isAnswer(_ line: String) -> Bool { line.hasPrefix("move ") || ["1-0", "0-1", "1/2-1/2"].contains { line.hasPrefix($0) } }

    struct Move: Equatable {
        var from: String, to: String
        /// What a pawn becomes on the last rank, in small letters.
        var becomes: Character?
        /// In words, for the user.
        var text: String
    }

    func move(from answer: String) throws -> Move {
        guard answer.hasPrefix("move ") else {
            guard Self.isAnswer(answer) else { throw HandsError("the chess engine gave no move") }
            throw HandsError("there is no move in this position: the game is over (\(answer.hasPrefix("1/2") ? "a draw" : "checkmate"))")
        }
        let written = Array(answer.dropFirst(5).trimmingCharacters(in: .whitespaces)), wrong = HandsError("the engine's move does not fit the board: read it again")
        guard written.count == 4 || written.count == 5, let from = Self.index(String(written[0..<2])), let to = Self.index(String(written[2..<4])),
              let man = men[from], man.isUppercase == isWhite else { throw wrong }
        // Its own man there, or a king that could be taken: the board or whose move it is was misread.
        if let there = men[to], there.isUppercase == isWhite || "kK".contains(there) { throw wrong }
        let squares = (String(written[0..<2]), String(written[2..<4]))
        var text = "\(Self.name(man)) \(squares.0) → \(squares.1)"
        if written.count == 5 { text += " = \(Self.name(written[4]))" }
        return Move(from: squares.0, to: squares.1, becomes: written.count == 5 ? Character(written[4].lowercased()) : nil, text: text)
    }

    private static func name(_ man: Character) -> String {
        switch man.lowercased() {
        case "k": tr("King", "Король")
        case "q": tr("Queen", "Ферзь")
        case "r": tr("Rook", "Ладья")
        case "b": tr("Bishop", "Слон")
        case "n": tr("Knight", "Конь")
        default: tr("Pawn", "Пешка")
        }
    }

    // MARK: - Where a square is

    private static func index(_ square: String) -> Int? {
        let signs = Array(square.unicodeScalars)
        guard signs.count == 2, ("a"..."h").contains(signs[0]), ("1"..."8").contains(signs[1]) else { return nil }
        return Int(56 - signs[1].value) * 8 + Int(signs[0].value - 97)
    }

    static func name(ofSquare index: Int) -> String { "\("abcdefgh".map(String.init)[index % 8])\(8 - index / 8)" }

    /// The square in a name such as "white pawn, e2", as the Mac's own Chess calls it.
    static func square(in name: String?) -> String? {
        let words = (name ?? "").split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { index($0) != nil }
        return words.count == 1 ? words[0] : nil
    }

    /// The squares an app lists itself, all 64 of them in one window. That is exact, and right for a board seen at an angle too.
    static func listed(in elements: [HandsElement]) -> [String: HandsElement]? {
        let squares = elements.compactMap { element in element.role == "AXButton" ? square(in: element.name).map { ($0, element) } : nil }
        guard squares.count == 64, Set(squares.map(\.1.window)).count == 1 else { return nil }
        let board = Dictionary(squares, uniquingKeysWith: { one, _ in one })
        return board.count == 64 ? board : nil
    }

    /// Where to press for what a pawn becomes: chess.com and lichess lay the queen on the square it has got to, and the others
    /// on the next ones. nil: it becomes nothing.
    func choice(for move: Move) -> CGRect? {
        guard let man = move.becomes, let steps = ["q", "n", "r", "b"].firstIndex(of: man), let to = Self.index(move.to) else { return nil }
        return frame(of: Self.name(ofSquare: to < 8 ? to + 8 * steps : to - 8 * steps))
    }

    /// Where a square lies on a board seen from straight above.
    func frame(of square: String) -> CGRect {
        let index = Self.index(square) ?? 0, place = whiteBelow ? index : 63 - index, side = (width: area.width / 8, height: area.height / 8)
        return CGRect(x: area.minX + CGFloat(place % 8) * side.width, y: area.minY + CGFloat(place / 8) * side.height, width: side.width, height: side.height)
    }
}
