import Foundation
import Testing
@testable import TishkaCore

/// The board he was last asked about: he reads the next position himself, or leaves it to the model.
@MainActor @Suite struct ChessMemoryTests {
    nonisolated private static let middle = "r2q1rk1/pp2bppp/2n1bn2/3p4/3N4/2N1B3/PPP1BPPP/R2Q1RK1 w - - 0 1"
    private let app = HandsApp(name: "Google Chrome", bundleID: "com.google.Chrome", pid: 7), now = Date(timeIntervalSince1970: 1_800_000_000)
    private let area = CGRect(x: 100, y: 200, width: 800, height: 800)

    private func board(_ fen: String, whiteBelow: Bool = true) throws -> ChessBoard {
        try ChessBoard(fen: fen, area: area, whiteBelow: whiteBelow, opponent: .computer)
    }
    private func moves(_ fen: String) throws -> ChessMoves {
        let board = try board(fen)
        return ChessMoves(men: board.men, isWhite: board.isWhite, castling: board.castling)
    }
    /// The position after these moves, each "from to" and perhaps a new man.
    nonisolated static func moved(_ men: [Character?], _ moves: String...) -> [Character?] {
        var men = men
        func at(_ name: Substring) -> Int { let signs = Array(name.utf8); return (56 - Int(signs[1])) * 8 + Int(signs[0]) - 97 }
        for move in moves {
            let from = at(move.prefix(2)), to = at(move.dropFirst(2).prefix(2))
            men[to] = move.count > 4 ? move.last : men[from]
            men[from] = nil
        }
        return men
    }

    /// A board drawn with plain shapes: light and dark squares, men with an outline, and what a site paints besides.
    nonisolated static func draw(_ men: [Character?], whiteBelow: Bool = true, shift: Int = 0, lit: Set<Int> = [], dot: Int? = nil, tick: Int? = nil) -> [UInt8] {
        let cell = ChessMemory.cell, side = ChessMemory.side
        var picture: [UInt8] = []
        for row in 0..<side { for column in 0..<side {
            let y = min(max(row - shift, 0), side - 1), x = min(max(column + shift, 0), side - 1), place = y / cell * 8 + x / cell, square = whiteBelow ? place : 63 - place
            let u = x % cell - cell / 2, v = y % cell - cell / 2
            var color: [UInt8] = (x / cell + y / cell).isMultiple(of: 2) ? [235, 236, 208] : [115, 149, 82]
            if lit.contains(square) { color = [245, 246, 130] }
            if x % cell < 4, y % cell < 5, x < cell { color = [90, 110, 60] }   // the number of the rank
            if let man = men[square] {
                func inside(_ u: Int, _ v: Int) -> Bool {
                    switch man.lowercased() {
                    case "p": u * u + v * v < 16
                    case "n": abs(u) + abs(v) < 8 && u < 4
                    case "b": abs(u) < 3 && abs(v) < 8
                    case "r": abs(u) < 6 && abs(v) < 6
                    case "q": abs(v) < 8 && abs(u) < 1 + (v + 8) / 2
                    default: abs(u) < 2 && abs(v) < 8 || abs(v) < 2 && abs(u) < 8
                    }
                }
                if inside(u, v) {
                    let edge = !(inside(u - 1, v) && inside(u + 1, v) && inside(u, v - 1) && inside(u, v + 1))
                    color = man.isUppercase ? (edge ? [80, 80, 80] : [249, 249, 249]) : (edge ? [30, 30, 30] : [90, 87, 83])
                }
            } else if square == dot, u * u + v * v < 14 { color = [100, 120, 80] }
            if let tick {   // a site's "well done", over the upper right corner of the square
                let at = whiteBelow ? tick : 63 - tick, right = x - (at % 8 + 1) * cell, down = y - at / 8 * cell
                if right * right + down * down <= 20 { color = abs(right) < 2 && abs(down) < 2 ? [255, 255, 255] : [60, 170, 60] }
            }
            picture += color
        } }
        return picture
    }

    @Test func aPositionComesOfAnother() throws {
        let start = try moves("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq -")
        #expect(start.after().count == 20 && start.reaching(start.men)?.plies == 0)
        let one = start.reaching(Self.moved(start.men, "e2e4")), two = start.reaching(Self.moved(start.men, "e2e4", "g8f6"))
        #expect(one?.plies == 1 && one?.position.isWhite == false && two?.plies == 2 && two?.position.isWhite == true)
        // Two moves of one side, a move nobody can make, three moves, a man that has gone.
        for wrong in [["e2e4", "d2d4"], ["a1a5"], ["e2e4", "e7e5", "g1f3"]] {
            #expect(start.reaching(wrong.reduce(start.men) { Self.moved($0, $1) }) == nil, "\(wrong)")
        }
        // Counted by others: the well-known position with every kind of move, 48 of them, none of which leaves a king in check.
        let every = try moves("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq -")
        #expect(every.after().count == 48)
        #expect(every.reaching(Self.moved(every.men, "e1g1", "h1f1"))?.position.castling == "kq" && every.reaching(Self.moved(every.men, "e1c1", "a1d1", "e8g8", "h8f8"))?.plies == 2)
        #expect(every.reaching(Self.moved(every.men, "h1g1"))?.position.castling == "Qkq")
        let pawns = try moves("4k3/P7/8/3pP3/8/8/8/4K3 w - -")
        var taken = Self.moved(pawns.men, "e5d6")
        taken[27] = nil
        #expect(pawns.reaching(taken)?.plies == 1, "in passing")
        #expect(pawns.reaching(Self.moved(pawns.men, "a7a8N"))?.plies == 1 && pawns.reaching(Self.moved(pawns.men, "a7a8")) == nil)
    }

    @Test(arguments: [true, false]) func heReadsTheNextPositionHimself(whiteBelow: Bool) throws {
        let first = try board(Self.middle, whiteBelow: whiteBelow)
        var memory = try #require(ChessMemory(first, Self.draw(first.men, whiteBelow: whiteBelow), app: app, title: "Bot", at: now))
        // The queen goes to a square of the other colour, and both squares are lit.
        let men = Self.moved(first.men, "d1d2", "a8c8"), picture = Self.draw(men, whiteBelow: whiteBelow, shift: 1, lit: [0, 2, 51, 59])
        let found = memory.read(picture, app: app, title: "Bot", at: now + 60), read = try #require(found)
        #expect(read.men == men && read.isWhite && read.opponent == .computer && read.area == area && read.whiteBelow == whiteBelow)
        let again = memory.read(picture, app: app, title: "Bot", at: now + 70)
        #expect(again == nil, "asked again about the same position")
        let next = memory.read(Self.draw(Self.moved(men, "d2e1"), whiteBelow: whiteBelow), app: app, title: "Bot", at: now + 80)
        #expect(next?.isWhite == false, "and on from there")
    }

    /// Puzzles put a tick on the move, half over the squares beside it. It may cost him a look, but never makes another position.
    @Test func aTickOnTheMoveIsNoMan() throws {
        let first = try board(Self.middle), memory = try #require(ChessMemory(first, Self.draw(first.men), app: app, title: "", at: now))
        var read = 0, all = 0
        for (index, one) in memory.position.after().enumerated() where index % 5 == 0 {   // each takes a while
            guard let tick = (0..<64).first(where: { one.men[$0] != nil && one.men[$0] != first.men[$0] }), let two = one.after().first else { continue }
            #expect(memory.follow(Self.draw(two.men))?.position.men == two.men, "it has gone")
            for men in [one.men, two.men] {
                let found = memory.follow(Self.draw(men, lit: [tick], tick: tick))
                #expect(found == nil || found?.position.men == men, "\(tick)")
                (read, all) = (read + (found == nil ? 0 : 1), all + 1)
            }
        }
        #expect(all > 10 && read == all, "\(read) of \(all)")
    }

    @Test func whatHeIsNotSureOfIsForTheModel() throws {
        let first = try board(Self.middle), good = Self.moved(first.men, "d1d2", "a8c8")
        func reads(_ picture: [UInt8], title: String = "Bot", pid: Int32 = 7, after: TimeInterval = 60) throws -> Bool {
            var memory = try #require(ChessMemory(first, Self.draw(first.men), app: app, title: "Bot", at: now))
            return memory.read(picture, app: HandsApp(name: app.name, bundleID: app.bundleID, pid: pid), title: title, at: now + after) != nil
        }
        #expect(try reads(Self.draw(good)))
        #expect(try !reads(Self.draw(good), title: "Ann vs Bob") && !reads(Self.draw(good), pid: 8) && !reads(Self.draw(good), after: 601) && !reads(Self.draw(good), after: -5))
        #expect(try !reads(Self.draw(good, whiteBelow: false)), "turned round")
        #expect(try !reads(Self.draw(good, shift: 9)), "scrolled")
        #expect(try !reads(Self.draw(good, dot: 40)), "a man he does not know")
        #expect(try !reads(Self.draw(Self.moved(good, "b2b3", "b7b6"))), "too much has happened")
        #expect(try !reads(Self.draw(board("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq -").men)) && !reads([]), "another game")
    }

    /// The next game may be against a person, and begins like this one.
    @Test func aBeginningIsNeverKnown() throws {
        let start = try board("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq -")
        var memory = try #require(ChessMemory(start, Self.draw(start.men), app: app, title: "Bot", at: now))
        let men = Self.moved(start.men, "e2e4", "e7e5")
        let read = memory.read(Self.draw(men), app: app, title: "Bot", at: now + 5), later = try board(Self.middle).men
        #expect(memory.follow(Self.draw(men))?.plies == 2 && read == nil)
        #expect(ChessMemory.isEarly(men) && !ChessMemory.isEarly(later))
    }

    @Test func aMisreadBoardIsNotLearned() throws {
        let men = try board(Self.middle).men
        #expect(ChessMemory(try board(Self.middle.replacingOccurrences(of: "2n1bn2", with: "2n1nn2")), Self.draw(men), app: app, title: "", at: now) == nil, "a bishop is no knight")
        #expect(ChessMemory(try board(Self.middle), Self.draw(Self.moved(men, "a8c8")), app: app, title: "", at: now) == nil, "it has changed since")
        #expect(ChessMemory(try board(Self.middle), [], app: app, title: "", at: now) == nil)
    }

    // MARK: - In a task

    private func call(opponent: String = "computer") -> (String, JSONValue) {
        ("chess_move", ["fen": .string(Self.middle), "left": 100, "top": 100, "right": 500, "bottom": 500, "go_on": false, "white_at_bottom": true, "opponent": .string(opponent)])
    }

    @Test func theNextMoveTakesNoModel() async throws {
        let rig = Rig(clock: LeapingClock()), men = try board(Self.middle).men
        rig.show(fiveLinks)
        var now = men
        rig.desktop.board = { Self.draw(now) }
        rig.engine.chessEngine = { $0.contains("PPPQBPPP") ? "move e3h6" : "move d1d2" }
        rig.llm.then(.calls(call()))
        #expect(await rig.engine.show(task: "best move?", asked: "best move?").notes.last == "Queen d1 → d2")
        now = Self.moved(men, "d1d2", "a8c8")
        let second = await rig.engine.show(task: "best move?", asked: "best move?")
        #expect(second.state == .done && second.notes.last == "Bishop e3 → h6" && rig.llm.requests.count == 1 && rig.desktop.arrows.count == 2)
        // The same once more: the model looks.
        rig.llm.then(.calls(call()))
        _ = await rig.engine.show(task: "best move?", asked: "best move?")
        #expect(rig.llm.requests.count == 2)
    }

    @Test func whoNamesASideIsRead() async throws {
        let rig = Rig(clock: LeapingClock()), men = try board(Self.middle).men
        rig.show(fiveLinks)
        var now = men
        rig.desktop.board = { Self.draw(now) }
        rig.engine.chessEngine = { _ in "move d1d2" }
        rig.llm.then(.calls(call()), .says("Black has none."))
        _ = await rig.engine.show(task: "best move?", asked: "best move?")
        now = Self.moved(men, "d1d2", "a8c8")
        _ = await rig.engine.show(task: "покажи лучший ход за чёрных", asked: "покажи лучший ход за чёрных")
        #expect(rig.llm.requests.count == 2 && rig.desktop.arrows.count == 1)
        #expect(["за белых", "for Black", "ход черных"].allSatisfy(ChessRequest.namesSide) && !ChessRequest.namesSide("покажи лучший ход"))
    }

    @Test func aMoveHeHasMadeAndSeesIsTheEnd() async throws {
        let rig = Rig(clock: LeapingClock()), men = try board(Self.middle).men, desktop = rig.desktop
        rig.show(fiveLinks)
        desktop.board = { Self.draw(desktop.inputs.count < 2 ? men : Self.moved(men, "d1d2")) }
        rig.engine.chessEngine = { _ in "move d1d2" }
        rig.llm.then(.calls(call()))
        let outcome = await rig.engine.run(task: "make a move for me")
        #expect(outcome.state == .done && outcome.notes.last == "Queen d1 → d2" && desktop.inputs.count == 2 && rig.llm.requests.count == 1)
        // It does not move: the model looks at that.
        let stuck = Rig(clock: LeapingClock())
        stuck.show(fiveLinks)
        stuck.desktop.board = { Self.draw(men) }
        stuck.engine.chessEngine = { _ in "move d1d2" }
        stuck.llm.then(.calls(call()), .says("It did not move."))
        #expect(await stuck.engine.run(task: "make a move for me").notes.last == "It did not move." && stuck.llm.requests.count == 2)
    }

    // MARK: - To the end

    /// A page that answers his moves: after each pair of clicks, the position that comes next.
    private func puzzle(_ rig: Rig, _ positions: [[Character?]], _ moves: [String]) {
        let desktop = rig.desktop, said = moves
        rig.show(fiveLinks)
        desktop.board = { Self.draw(positions[min(desktop.inputs.count / 2, positions.count - 1)]) }
        let asked = asked
        rig.engine.chessEngine = { script in
            let black = script.contains(" b ")
            if !black { asked.take(script) }
            return black ? "move a7a6" : said[min(asked.pieces.count, said.count) - 1]
        }
    }
    private let asked = Heard()
    private func goesOn(_ yes: Bool, opponent: String = "nobody") -> (String, JSONValue) {
        var (name, arguments) = call(opponent: opponent)
        arguments["go_on"] = .bool(yes)
        return (name, arguments)
    }

    /// In whatever words: the model says that it goes on, and then it is asked no more until there is nothing to answer.
    @Test func aPuzzleIsSolvedWithoutAskingBetweenMoves() async throws {
        let rig = Rig(clock: LeapingClock()), men = try board(Self.middle).men
        let one = Self.moved(men, "d1d2", "a8c8"), two = Self.moved(one, "e3h6", "g7h6"), three = Self.moved(two, "d2h6")
        puzzle(rig, [men, one, two, three], ["move d1d2", "move e3h6", "move d2h6"])
        rig.llm.then(.calls(goesOn(true)), .says("Solved."))
        let outcome = await rig.engine.run(task: "keep going there until the puzzle is done")
        #expect(outcome.state == .done && outcome.notes.last == "Solved." && rig.desktop.inputs.count == 6 && rig.llm.requests.count == 2)
        #expect(rig.llm.text(2).contains("made 3 moves (Queen d1 → d2, Bishop e3 → h6, Queen d2 → h6)"))
        #expect(asked.pieces.count == 3 && asked.pieces[1].contains("setboard 2rq1rk1/pp2bppp/2n1bn2/3p4/3N4/2N1B3/PPPQBPPP/R4RK1 w - - 0 1"))
    }

    /// The user's own words say it, whatever the model makes of them.
    @Test(arguments: [("ходи сам дальше и решай", false, 4), ("сходи за меня", true, 2)]) func theUsersWordsDecide(said: String, model: Bool, presses: Int) async throws {
        let rig = Rig(clock: LeapingClock()), men = try board(Self.middle).men, one = Self.moved(men, "d1d2", "a8c8")
        puzzle(rig, [men, one, Self.moved(one, "e3h6")], ["move d1d2", "move e3h6"])
        rig.llm.then(.calls(goesOn(model)), .says("Solved."))
        _ = await rig.engine.run(task: said)
        #expect(rig.desktop.inputs.count == presses)
    }

    /// First one move, and then the rest: he knows the board by then, and no model reads it again.
    @Test func heGoesOnFromABoardHeKnows() async throws {
        let rig = Rig(clock: LeapingClock()), men = try board(Self.middle).men
        let one = Self.moved(men, "d1d2", "a8c8"), two = Self.moved(one, "e3h6", "g7h6"), three = Self.moved(two, "d2h6")
        puzzle(rig, [men, one, two, three], ["move d1d2", "move e3h6", "move d2h6"])
        rig.llm.then(.calls(goesOn(false)))
        #expect(await rig.engine.run(task: "сходи за меня").state == .done && rig.desktop.inputs.count == 2)
        rig.llm.then(.says("Solved."))
        let outcome = await rig.engine.run(task: "ходи сам дальше и решай")
        #expect(outcome.notes.last == "Solved." && rig.desktop.inputs.count == 6 && rig.llm.requests.count == 2)
    }

    @Test func oneMoveIsOne() async throws {
        let rig = Rig(clock: LeapingClock()), men = try board(Self.middle).men
        puzzle(rig, [men, Self.moved(men, "d1d2", "a8c8")], ["move d1d2", "move e3h6"])
        rig.llm.then(.calls(goesOn(false)), .says("Made it."))
        _ = await rig.engine.run(task: "play a chess move there please, just the one")
        #expect(rig.desktop.inputs.count == 2)
    }

    @Test func aMoveThatIsTakenBackIsNotMadeAgain() async throws {
        let rig = Rig(clock: LeapingClock()), men = try board(Self.middle).men, desktop = rig.desktop
        puzzle(rig, [men], ["move d1d2"])
        var looks = 0
        desktop.board = {
            if desktop.inputs.count == 2 { looks += 1 }
            return Self.draw((1...3).contains(looks) ? Self.moved(men, "d1d2") : men)
        }
        rig.llm.then(.calls(goesOn(true)))
        let outcome = await rig.engine.run(task: "ходи сам дальше и решай")
        #expect(desktop.inputs.count == 2 && outcome.notes.last?.contains("not taken") == true && rig.llm.requests.count == 1)
    }

    @Test func mateIsTheEnd() async throws {
        // The black king behind his own men, and the way of White's rook to him.
        let rig = Rig(clock: LeapingClock()), men = try board("6k1/5ppp/8/8/8/8/5PPP/3R2K1 w - -").men
        puzzle(rig, [men, Self.moved(men, "d1d8")], ["move d1d8"])
        var (name, arguments) = goesOn(true)
        arguments["fen"] = "6k1/5ppp/8/8/8/8/5PPP/3R2K1 w - -"
        rig.llm.then(.calls((name, arguments)))
        let outcome = await rig.engine.run(task: "ходи сам дальше и решай")
        #expect(outcome.state == .done && outcome.notes.last == "Checkmate: Rook d1 → d8." && rig.llm.requests.count == 1)
    }

    /// He sees himself that it is over, and starts no engine for it.
    @Test func howAGameEnds() throws {
        func ending(_ fen: String) throws -> ChessMoves.Ending? {
            let board = try board(fen)
            return ChessMoves(men: board.men, isWhite: board.isWhite, castling: board.castling).ending
        }
        for mate in ["3R2k1/5ppp/8/8/8/8/5PPP/6K1 b - -", "rnbqkbnr/ppppp2p/5p2/6pQ/3PP3/8/PPP2PPP/RNB1KBNR b KQkq -", "rnb1kbnr/pppp1ppp/8/4p3/6Pq/5P2/PPPPP2P/RNBQKBNR w KQkq -", "6rk/5Npp/8/8/8/8/8/6K1 b - -"] { #expect(try ending(mate) == .mate, "\(mate)") }
        for draw in ["7k/5Q2/6K1/8/8/8/8/8 b - -", "k7/P7/K7/8/8/8/8/8 b - -"] { #expect(try ending(draw) == .draw, "\(draw)") }
        // The way out is a flight, a man between, or the taking of whoever gives check.
        for more in [Self.middle, "3R2k1/5pp1/8/8/8/8/5PPP/6K1 b - -", "3R2k1/r4ppp/1b6/8/8/8/5PPP/6K1 b - -", "R5k1/1b3ppp/8/8/8/8/5PPP/6K1 b - -", "4k3/8/8/8/8/8/8/R3K2R w KQ -"] {
            #expect(try ending(more) == nil, "\(more)")
        }
        #expect(try ending("3R2k1/3n1ppp/8/8/8/8/5PPP/6K1 b - -") == nil && ending("R2r2k1/5ppp/8/8/8/8/5PPP/3R2K1 b - -") == nil)
    }

    /// Whoever clicks in between is waited for, and he goes on without a model.
    @Test func aClickInBetweenOnlyHoldsHimUp() async throws {
        let rig = Rig(clock: LeapingClock()), men = try board(Self.middle).men, desktop = rig.desktop
        let one = Self.moved(men, "d1d2", "a8c8")
        puzzle(rig, [men, one, Self.moved(one, "e3h6")], ["move d1d2", "move e3h6", "move e3h6"])
        let answer = rig.engine.chessEngine!, asked = asked
        rig.engine.chessEngine = { script in
            let line = try await answer(script)
            if asked.pieces.count == 2, !script.contains(" b ") { await MainActor.run { desktop.user.acts += 1 } }
            return line
        }
        rig.llm.then(.calls(goesOn(true)), .says("Solved."))
        let outcome = await rig.engine.run(task: "ходи сам дальше и решай")
        #expect(outcome.notes.last == "Solved." && desktop.inputs.count == 4 && rig.llm.requests.count == 2)
    }

    /// Nothing of a game against a person is kept.
    @Test func againstAPersonNothingIsLearned() async throws {
        let rig = Rig(), men = try board(Self.middle).men
        rig.show(fiveLinks)
        rig.desktop.board = { Self.draw(men) }
        rig.engine.chessEngine = { _ in "move d1d2" }
        rig.llm.then(.calls(call(opponent: "person")))
        _ = await rig.engine.show(task: "best move?", asked: "best move?")
        #expect(rig.engine.chessMemory == nil && rig.desktop.arrows.isEmpty)
    }
}
