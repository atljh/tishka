import Foundation
import Testing
@testable import TishkaCore

/// A move at a chessboard: read by the model, found by an engine, and shown with an arrow or played.
@MainActor @Suite(.timeLimit(.minutes(5))) struct HandsChessTests {
    private let rig = Rig(), asked = Heard()
    nonisolated private static let start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

    private func board(_ fen: String, whiteBelow: Bool = true) throws -> ChessBoard {
        try ChessBoard(fen: fen, area: CGRect(x: 100, y: 200, width: 800, height: 800), whiteBelow: whiteBelow, opponent: .computer)
    }
    /// The board takes 100...500 px each way: a square is 50 px, which is 100 pt.
    private func call(_ fen: String = start, whiteBelow: Bool = true, opponent: String = "computer") -> (String, JSONValue) {
        ("chess_move", ["fen": .string(fen), "left": 100, "top": 100, "right": 500, "bottom": 500, "go_on": false, "white_at_bottom": .bool(whiteBelow), "opponent": .string(opponent)])
    }
    private func plays(_ answer: String) {
        rig.engine.chessEngine = { [asked] script in
            await asked.take(script)
            return answer
        }
    }
    /// The Mac's own Chess: every square is a button, and none lies where a flat board would have it.
    private var squares: [HandsElement] {
        (0..<64).map { index in
            let name = "\("abcdefgh".map(String.init)[index % 8])\(index / 8 + 1)"
            return HandsElement(id: index + 1, role: "AXButton", name: index / 8 == 1 ? "white pawn, \(name)" : name,
                                frame: CGRect(x: 7 + index % 8 * 61, y: 900 - index / 8 * 53, width: 60, height: 52))
        }
    }

    @Test(arguments: [start, "r3k2r/8/8/3pP3/8/8/8/R3K2R b Kq - 0 1", "4k3/P6p/8/8/8/8/1p5P/4K3 w - - 0 1", "8/4pK1p/1PPpR3/k3Q3/3R2p1/B1PqrPnN/1b1p1P1n/4r3 b - - 0 1"])
    func aPositionReachesTheEngineAsItWasRead(_ fen: String) throws {
        #expect(try board(fen).fen == fen)
        #expect(try board(fen).script.contains("force\neasy\nlevel 0 1 0\ntime 2000\nsetboard \(fen)\ngo\n"))
    }

    @Test func whatCannotStandOnABoardIsReadAgain() throws {
        #expect(try board("4k3/8/8/8/8/8/8/4K2R w KQkq").fen == "4k3/8/8/8/8/8/8/4K2R w K - 0 1", "castling only where king and rook are at home")
        for wrong in ["", "words", "8/8/8/8/8/8/8/8 w -", "4k3/8/8/8/8/8/8/4K3", "4k3/8/8/8/8/8/8/4K3 x -", "4k3/8/8/8/8/8/4K3 w -", "4k3/9/8/8/8/8/8/4K3 w -", "4k3/7/8/8/8/8/8/4K3 w -",
                      "4k2P/8/8/8/8/8/8/4K3 w -", "4k3/8/8/8/8/8/8/3KK3 w -", "4k3/x7/8/8/8/8/8/4K3 w -", "4k3/8/8/8/8/8/8/4K3\nquit w -"] {
            #expect(throws: HandsError.self, "\(wrong)") { try board(wrong) }
        }
    }

    @Test func anAnswerHasToFitTheBoard() throws {
        #expect(try board(Self.start).move(from: "move g1f3") == .init(from: "g1", to: "f3", text: "Knight g1 → f3"))
        #expect(try board("8/8/8/8/8/k7/2p5/K7 b - -").move(from: "move c2c1q").text == "Pawn c2 → c1 = Queen")
        // Black's men, an empty square, his own man, and no move at all.
        for wrong in ["move e7e5", "move e4e5", "move a1a2", "move ", "move e2", "move z9e4", "move e2e4e5", "ponder e2e4"] {
            #expect(throws: HandsError.self, "\(wrong)") { try board(Self.start).move(from: wrong) }
        }
        #expect(throws: HandsError.self, "a king is never taken") { try board("4k3/8/8/8/8/8/8/K3R3 w - -").move(from: "move e1e8") }
        #expect(throws: HandsError("there is no move in this position: the game is over (a draw)")) { try board(Self.start).move(from: "1/2-1/2 {Draw}") }
        #expect(throws: HandsError("there is no move in this position: the game is over (checkmate)")) { try board(Self.start).move(from: "0-1 {Black Mates}") }
    }

    @Test func aSquareLiesWhereTheBoardIsTurned() throws {
        let white = try board(Self.start), black = try board(Self.start, whiteBelow: false)
        #expect(white.frame(of: "a1") == CGRect(x: 100, y: 900, width: 100, height: 100) && white.frame(of: "h8") == CGRect(x: 800, y: 200, width: 100, height: 100))
        #expect(black.frame(of: "a1") == white.frame(of: "h8") && black.frame(of: "e2") == CGRect(x: 400, y: 300, width: 100, height: 100))
        #expect(ChessBoard.square(in: "white pawn, e2") == "e2" && ChessBoard.square(in: "e2") == "e2" && ChessBoard.square(in: "Room b12") == nil && ChessBoard.square(in: nil) == nil)
        #expect(ChessBoard.listed(in: squares)?["e2"]?.id == 13 && ChessBoard.listed(in: Array(squares.dropLast())) == nil)
    }

    @Test func heShowsTheMoveWithAnArrow() async {
        plays("move g1f3")
        rig.show(fiveLinks)
        rig.llm.then(.calls(call()))
        let outcome = await rig.engine.show(task: "what is the best move?", asked: "what is the best move?")
        #expect(outcome.state == .done && outcome.notes.last == "Knight g1 → f3" && asked.pieces.count == 1)
        #expect(rig.desktop.rings == [CGRect(x: 700, y: 700, width: 100, height: 100)] && rig.desktop.arrows == [CGRect(x: 800, y: 900, width: 100, height: 100)])
        #expect(rig.desktop.inputs.isEmpty && rig.desktop.stays && rig.llm.requests.count == 1, "one reply of the model, and nothing is pressed")
        #expect(rig.desktop.reads == ["TextEdit: AXCloseButton"] && rig.desktop.shots.count == 1 && rig.llm.requests[0].tools.map(\.name) == ["chess_move"], "a picture and one tool: no page tells what stands on a board")
    }

    private let chrome = HandsApp(name: "Google Chrome", bundleID: "com.google.Chrome", pid: 12), settings = HandsApp(name: "System Settings", bundleID: "com.apple.systempreferences", pid: 13)
    private func tabs(_ titles: [String], chosen: Int, others: [HandsElement] = []) {
        rig.desktop.running = [settings, chrome]
        rig.desktop.web = { HandsPage(address: "www.chess.com/analysis", sight: CGRect(x: 0, y: 0, width: 2000, height: 1152), parts: []) }   // whoever that is against
        let all = titles.enumerated().map { HandsElement(id: $0.offset + 1, role: "AXRadioButton", subrole: "AXTabButton", name: $0.element, value: $0.offset == chosen ? "1" : "0",
                                                         frame: CGRect(x: 200 * $0.offset, y: 40, width: 190, height: 30)) } + others
        rig.show(all, app: chrome.name)
        // A tab that is pressed is the chosen one.
        rig.desktop.during = { [rig, chrome] action in
            guard case .pressElement(let id) = action else { return }
            for index in rig.desktop.lists[chrome.name]!.elements.indices { rig.desktop.lists[chrome.name]!.elements[index].value = index == id - 1 ? "1" : "0" }
        }
    }

    /// Whether the user has said it or the chat has put it into its own words.
    @Test(arguments: ["покажи лучший ход", "Найти лучший ход в шахматах на экране и показать его стрелкой"]) func heBringsTheBoardForwardHimself(_ task: String) async {
        plays("move g1f3")
        tabs(["He finds the best move at a chessboard", "Learn chess", "Puzzles, and a title so long that a list would cut its end off - Chess.com"], chosen: 0)
        rig.desktop.front = settings
        rig.llm.then(.calls(call()))
        let outcome = await rig.engine.show(task: task, asked: "какой ход?")
        #expect(rig.desktop.inputs == [.pressElement(3)] && rig.desktop.front == chrome && rig.questions.isEmpty)
        #expect(outcome.state == .done && rig.desktop.arrows.count == 1 && rig.desktop.shots.count == 1 && outcome.actions.count == 1, "and then he looks: the arrow is what he did")
    }

    /// A page about chess is in front, as this very change is on GitHub.
    @Test func aPageAboutChessIsNoBoard() async {
        plays("move g1f3")
        tabs(["Asked for a move at chess he brings the board forward", "Puzzles - Chess.com"], chosen: 0)
        rig.desktop.front = chrome
        rig.llm.then(.calls(call()))
        _ = await rig.engine.show(task: "best move in chess", asked: "best move in chess")
        #expect(rig.desktop.inputs == [.pressElement(2)] && rig.desktop.arrows.count == 1)
    }

    /// Chrome says in the name that a tab was asleep, and the page has a new title for every puzzle.
    @Test func aTabThatChangesItsNameIsFoundAllTheSame() async {
        plays("move g1f3")
        tabs(["Mail", "Puzzles - Chess.com - Inactive tab"], chosen: 0)
        rig.desktop.front = settings
        var reads = 0
        rig.desktop.whileReading = { [rig, chrome] in
            reads += 1
            rig.desktop.lists[chrome.name]?.elements[1].name = "Puzzle \(reads) - Chess.com"
        }
        rig.llm.then(.calls(call()))
        let began = rig.clock.now
        _ = await rig.engine.show(task: "best move in chess", asked: "best move in chess")
        #expect(rig.desktop.inputs == [.pressElement(2)] && rig.desktop.arrows.count == 1 && rig.clock.now.timeIntervalSince(began) < HandsLimits.coming)
    }

    @Test func aBoardBehindAWindowNeedsNoPress() async {
        plays("move g1f3")
        tabs(["Mail", "Puzzles - Chess.com"], chosen: 1)
        rig.desktop.front = settings
        rig.llm.then(.calls(call()))
        _ = await rig.engine.show(task: "best move in chess", asked: "best move in chess")
        #expect(rig.desktop.inputs.isEmpty && rig.desktop.front == chrome && rig.desktop.arrows.count == 1)
    }

    @Test func whatIsNoBoardStaysWhereItIs() async {
        // In front already; only a page about one and a bookmark; and a task that has nothing to do with it.
        for (titles, chosen, front, task) in [(["Play - Chess.com", "lichess.org"], 0, chrome, "покажи лучший ход"), (["He finds a move at a chessboard"], 0, settings, "покажи лучший ход"),
                                              (["Mail", "Puzzles - Chess.com"], 0, settings, "show me where the sound settings are")] {
            tabs(titles, chosen: chosen, others: [HandsElement(id: titles.count + 1, role: "AXButton", name: "Chess.com", frame: CGRect(x: 0, y: 80, width: 80, height: 20))])
            rig.desktop.front = front
            rig.llm.then(.says("There is nothing."), .says("There is nothing."))
            _ = await rig.engine.show(task: task, asked: task)
            #expect(rig.desktop.inputs.isEmpty && rig.desktop.front == front, "\(task), \(titles)")
        }
    }

    @Test func toPlayHeBringsItForwardAsWell() async {
        plays("move e2e4")
        tabs(["Mail", "Puzzles - Chess.com"], chosen: 0)
        rig.desktop.front = settings
        rig.llm.then(.calls(call()), .says("Done."))
        _ = await rig.engine.run(task: "make a move for me")
        #expect(rig.desktop.inputs.first == .pressElement(2) && rig.desktop.inputs.count == 3 && rig.questions.isEmpty)
    }

    @Test func aBoardThatNamesItsSquaresIsGoneBy() async {
        plays("move e2e4")
        rig.desktop.front = HandsApp(name: "Chess", bundleID: "com.apple.Chess", pid: 11)
        rig.show(squares, app: "Chess")
        rig.llm.then(.calls(call()))
        _ = await rig.engine.show(task: "best move?", asked: "best move?")
        #expect(rig.desktop.rings == [squares[28].frame] && rig.desktop.arrows == [squares[12].frame])
    }

    @Test func askedToHePlaysItWithTwoPresses() async {
        plays("move e2e4")
        rig.desktop.front = HandsApp(name: "Chess", bundleID: "com.apple.Chess", pid: 11)
        rig.show(squares, app: "Chess")
        rig.llm.then(.calls(call()), .says("I moved the pawn to e4."))
        let outcome = await rig.engine.run(task: "make a move for me")
        #expect(outcome.state == .done && rig.desktop.inputs == [.pressElement(13), .pressElement(29)])
        #expect(rig.llm.text(2).contains("chess_move: pressed e2 and then e4") && rig.llm.images(2) == 1, "he looks whether it has worked")
    }

    @Test func onAPageTheSquaresAreClicked() async {
        plays("move e7e5")
        rig.show(fiveLinks)
        rig.llm.then(.calls(call("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq -", whiteBelow: false)), .says("Done."))
        _ = await rig.engine.run(task: "make a move for me")
        #expect(rig.desktop.reads.first == "TextEdit: AXCloseButton", "a browser is woken for the gate, and not listed")
        #expect(rig.desktop.inputs == [CGPoint(x: 550, y: 850), CGPoint(x: 550, y: 650)].map { .click(at: $0, button: .left, count: 1, modifiers: []) })
    }

    /// Each press is judged by itself: a no to the first is the end of the move.
    @Test func theGateIsAskedForEveryPress() async {
        plays("move e2e4")
        rig.show(fiveLinks)
        rig.desktop.hit = { _ in HandsTarget(role: "AXButton", name: "Send") }
        rig.llm.then(.calls(call()), .says("You said no."))
        _ = await rig.engine.run(task: "make a move for me")
        #expect(rig.questions.count == 1 && rig.desktop.inputs.isEmpty && rig.llm.text(2).contains("failed (the user said no"))
    }

    @Test(arguments: [true, false]) func againstAPersonHeHelpsWithNothing(shows: Bool) async {
        plays("move e2e4")
        rig.show(squares)
        rig.llm.then(.calls(call(opponent: "person")))
        let outcome = shows ? await rig.engine.show(task: "best move?", asked: "best move?") : await rig.engine.run(task: "make a move for me")
        #expect(asked.pieces.isEmpty && rig.desktop.rings.isEmpty && rig.desktop.inputs.isEmpty)
        #expect(outcome.notes.last?.contains("cheating") == true && rig.llm.requests.count == 1, "that is the last word")
    }

    /// The same in the middle of a longer task, and asked for the whole game.
    @Test(arguments: ["open the game with Ann and win it", "сыграй за меня партию для теста"]) func norInATask(said: String) async {
        plays("move e2e4")
        rig.show(squares)
        rig.llm.then(.calls(call(opponent: "person")))
        let outcome = await rig.engine.run(task: said, asked: said)
        #expect(asked.pieces.isEmpty && rig.desktop.inputs.isEmpty && outcome.notes.last?.contains("cheating") == true && rig.llm.requests.count == 1)
    }

    @Test func aBoardMisreadIsReadAgainInSteps() async {
        plays("move e2e4")
        rig.show(fiveLinks)
        rig.llm.then(.calls(call("8/8 w -")), .calls(call()))
        let outcome = await rig.engine.show(task: "best move?", asked: "best move?")
        #expect(outcome.state == .done && rig.desktop.arrows.count == 1 && rig.llm.requests.count == 2)
        #expect(rig.llm.requests[1].tools.count > 1 && rig.llm.text(2).contains("eight ranks"), "with all his tools, and what was wrong")
    }

    @Test func whoClicksMeanwhileGetsAFreshLook() async {
        let rig = Rig(clock: LeapingClock())   // he waits until they have been still for a second
        rig.engine.chessEngine = { [asked] script in
            await asked.take(script)
            return "move e2e4"
        }
        rig.show(fiveLinks)
        rig.llm.then(.calls(call()), .calls(call()))
        let desktop = rig.desktop
        rig.llm.before { number in if number == 1 { await MainActor.run { desktop.user.acts += 1 } } }
        let outcome = await rig.engine.show(task: "best move?", asked: "best move?")
        #expect(outcome.state == .done && desktop.arrows.count == 1 && desktop.shots.count == 2)
        #expect(rig.llm.requests.map(\.tools.count) == [1, 1] && asked.pieces.count == 1)
    }

    @Test func whereNoBoardIsHeSaysSo() async {
        plays("move e2e4")
        rig.show(fiveLinks)
        rig.llm.then(.says("The terminal covers the board: move it away."))
        let outcome = await rig.engine.run(task: "make a move for me")
        #expect(outcome.notes.last == "The terminal covers the board: move it away." && rig.llm.requests.count == 1 && rig.desktop.inputs.isEmpty)
    }

    @Test func whoAsksForAMoveAndNothingElse() {
        for said in ["Покажи лучший ход", "покажи мне лучший ход стрелкой", "Какой лучший ход?", "какой тут лучший ход", "лучший ход", "Тишка, подскажи ход", "чем мне лучше пойти?", "куда ходить",
                     "покажи лучший ход за белых", "Покажи лучшие ходы", "покажи стрелочками лучшие ходы", "покажи лучший ход на chess.com", "какой ход лучше?", "какой ход сейчас самый лучший", "show me the best moves on chess.com", "show me the best move", "Find the best move in this position.", "what's the best chess move here?"] {
            #expect(ChessRequest(said, sure: true) == .show, "\(said)")
            #expect(InstantCommand.steps(said) == nil && MacCommand.match(said) == nil, "\(said)")
        }
        for said in ["Сделай ход за меня", "сделай ход", "сделай лучший ход", "сделай ход за меня на chess.com", "Походи за меня", "сходи за меня, пожалуйста", "make a move for me", "play the best move"] {
            #expect(ChessRequest(said, sure: true) == .play, "\(said)")
            #expect(InstantCommand.steps(said) == nil && MacCommand.match(said) == nil, "\(said)")
        }
        for said in ["ходи сам дальше и решай", "ходи за меня", "ходи за белых", "ходи сам", "реши эту шахматную задачу", "играй за меня", "доиграй за меня", "solve this chess puzzle", "finish the game for me"] {
            #expect(ChessRequest(said, sure: true) == .playOn, "\(said)")
            #expect(InstantCommand.steps(said) == nil && MacCommand.match(said) == nil, "\(said)")
        }
        for said in ["Реши задачу в шахматах", "Играй в шахматы за меня", "Сыграй за меня", "сыграй за меня партию для теста", "сыграй партию за меня", "play a game for me", "играй в шахматы", "solve this puzzle on lichess"] { #expect(ChessRequest(said, sure: true) == .playOn, "\(said)") }
        for said in ["Помоги мне выиграть в шахматы", "Давай следующий ход", "расскажи про шахматы", "сыграй в карты"] { #expect(ChessRequest(said, sure: true) == nil, "\(said)") }
        for said in ["реши задачу", "решай сам", "играй дальше", "solve the puzzle"] { #expect(ChessRequest(said, sure: true) == nil && ChessRequest(said) == .playOn, "\(said)") }
        // A job, a flat, an evening out; and what is more than a move.
        for said in ["what's the best move?", "make a move"] { #expect(ChessRequest(said, sure: true) == nil && ChessRequest(said) != nil, "\(said)") }
        for said in ["куда пойти сегодня вечером", "куда сходить", "сходи за хлебом", "ходи в магазин", "реши задачу по физике", "играй музыку", "ход конём", "сделай ход конём", "какой лучший ход, если меня зовут в другую фирму", "what's the best move for my career",
                     "open chess.com and make a move", "покажи лучший ресторан", "какой ход лучше для карьеры", "покажи лучшие фильмы", "move the window", "best movie", "открой шахматы", ""] {
            #expect(ChessRequest(said) == nil, "\(said)")
        }
    }

    @Test func withoutAnEngineThereIsNoMove() async {
        rig.show(squares)
        rig.llm.then(.calls(call()), .says("I have no engine."))
        _ = await rig.engine.run(task: "make a move for me")
        #expect(rig.desktop.inputs.isEmpty && rig.llm.text(2).contains("do not work out a move yourself"))
    }

    /// Dragged, or pressed and pressed again; anything else is the end of the arrow as well.
    @Test func theArrowStandsUntilTheMoveIsMade() async {
        let from = CGRect(x: 100, y: 500, width: 100, height: 100), to = CGRect(x: 300, y: 300, width: 100, height: 100), desktop = rig.desktop
        func down(_ at: CGPoint) { (desktop.user.acts, desktop.user.clicks, desktop.user.clicked) = (desktop.user.acts + 1, desktop.user.clicks + 1, at) }
        func up(_ at: CGPoint) { (desktop.user.releases, desktop.user.released) = (desktop.user.releases + 1, at) }
        func fate(_ ring: HandsRing) async -> HandsRing.Fate? {
            var ring = ring
            return await ring.fate(on: desktop) { rig.clock.now }
        }
        let start = CGPoint(x: 150, y: 550), end = CGPoint(x: 350, y: 350), first = HandsRing(round: nil, at: to, from: from, before: desktop.user)
        #expect(await fate(first) == nil)
        down(start)
        #expect(await fate(first) == nil, "the man is picked up")
        up(start)
        #expect(await fate(first) == nil)
        down(end)
        up(end)
        #expect(await fate(first) == .pressed)

        let second = HandsRing(round: nil, at: to, from: from, before: desktop.user)
        #expect(await fate(second) == nil, "what was let go before it came does not count")
        down(start)
        up(end)
        #expect(await fate(second) == .pressed)

        let third = HandsRing(round: nil, at: to, from: from, before: desktop.user)
        down(CGPoint(x: 900, y: 900))
        #expect(await fate(third) == .passed)
    }

    @Test func aSquareOfTheMacsOwnBoardIsFree() {
        func verdict(_ name: String, _ app: String, role: String = "AXButton") -> Verdict {
            RiskRules.check(.pressElement(1), HandsScene(target: HandsTarget(role: role, name: name, app: "Chess", appID: app)))
        }
        #expect(verdict("white pawn, e2", "com.apple.Chess") == .allow)
        for other in [verdict("Resign", "com.apple.Chess"), verdict("Send, e2", "com.example.mail")] { #expect(other != .allow) }
    }
}
