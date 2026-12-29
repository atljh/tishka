import Foundation
import Testing
@testable import TishkaCore

/// A board that the page itself describes, as Chrome gave chess.com and lichess out on 28 December 2026.
@MainActor @Suite(.timeLimit(.minutes(5))) struct ChessPageTests {
    typealias Part = HandsPage.Part
    nonisolated static let sight = CGRect(x: 0, y: 0, width: 2000, height: 1152)

    /// Chess.com: every man has its square in its classes, and lies there.
    nonisolated static func chessCom(_ fen: String, last: [String] = [], whiteBelow: Bool = true, words: [String] = [], at address: String = "www.chess.com/puzzles/rated", x: Int = 396, over: Bool = false) -> HandsPage {
        let board = try! ChessBoard(fen: fen + " w -", area: CGRect(x: x, y: 246, width: 592, height: 592), whiteBelow: whiteBelow, opponent: .nobody)
        func part(_ square: Int, _ classes: [String]) -> Part {
            Part(classes: classes + ["square-\(square % 8 + 1)\(8 - square / 8)"], frame: board.frame(of: ChessBoard.name(ofSquare: square)))
        }
        var parts = [Part(classes: ["board-layout-chessboard"], frame: CGRect(x: x, y: 180, width: 592, height: 720)), Part(classes: ["board"], frame: board.area),
                     Part(classes: ["element-pool"], frame: CGRect(x: 212, y: 246, width: 1, height: 0))]
        parts += last.map { name in part((0..<64).first { ChessBoard.name(ofSquare: $0) == name }!, ["highlight"]) }
        parts += board.men.enumerated().compactMap { index, man in man.map { part(index, ["piece", ($0.isUppercase ? "w" : "b") + $0.lowercased()]) } }
        parts += words.map { Part(text: $0, frame: CGRect(x: 1020, y: 300, width: 200, height: 20)) }
        if over { parts += [Part(text: "Solved", frame: CGRect(x: 1020, y: 300, width: 60, height: 20)), Part(classes: ["cc-button-component"], text: "Next Puzzle", frame: CGRect(x: 1020, y: 700, width: 200, height: 48))] }
        return HandsPage(address: address, sight: sight, parts: parts)
    }

    /// Lichess: only what they are, and where they lie, to the nearest point. Black sits below.
    private func lichess(moving: Bool = false) -> HandsPage {
        func at(_ x: Double, _ y: Double, _ classes: String...) -> Part { Part(classes: classes, frame: CGRect(x: x, y: y, width: 73, height: 73)) }
        return HandsPage(address: "lichess.org/training", sight: Self.sight, parts: [
            Part(classes: ["cg-wrap", "cgv1", "orientation-black", "manipulable"], frame: CGRect(x: 572, y: 294, width: 583, height: 583)),
            Part(frame: CGRect(x: 575, y: 294, width: 580, height: 580)),
            at(792, 511, "last-move"), at(865, 439, "last-move"), at(180, 220, "last-move"), at(647, 801, "black", "king"), at(937, 729, "black", "bishop"), at(937, 656, "white", "queen"),
            at(575, 656, "white", "pawn"), at(1082, 584, "black", "pawn"), at(792, 511, "white", "king"), at(1010, moving ? 390 : 366, "black", "queen"), at(720, 294, "white", "rook"),
        ])
    }

    @Test func aPageTellsThePosition() throws {
        let page = try #require(ChessPage(Self.chessCom("1r4k1/pp6/4N3/8/8/8/8/6K1", last: ["b8", "f8"], words: ["Puzzles", "White to move"])))
        #expect(page.area == CGRect(x: 396, y: 246, width: 592, height: 592) && page.whiteBelow && page.isWhite == true && page.isMarked && page.opponent == .nobody && !page.isOver)
        #expect(page.board?.fen == "1r4k1/pp6/4N3/8/8/8/8/6K1 w - - 0 1")
        let turned = try #require(ChessPage(Self.chessCom("4k3/8/8/8/3pP3/8/8/4K2R", last: ["e2", "e4"], whiteBelow: false)))
        #expect(turned.board?.fen == "4k3/8/8/8/3pP3/8/8/4K2R b K e3 0 1", "the pawn beside it can take that one in passing")
        #expect(ChessPage(Self.chessCom("4k3/8/8/8/2p1P3/8/8/4K3", last: ["e2", "e4"], whiteBelow: false))?.board?.fen.hasSuffix("b - - 0 1") == true, "and here none can")
    }

    @Test func soDoesOneWithoutTheNamesOfTheSquares() throws {
        let page = try #require(ChessPage(lichess()))
        #expect(!page.whiteBelow && page.isWhite == false && page.isMarked && page.opponent == .nobody)
        #expect(page.board?.fen == "6k1/2b5/2Q4P/p7/4K3/8/1q6/5R2 b - - 0 1")
        var solved = lichess()
        solved.parts += [Part(text: "Success!", frame: CGRect(x: 1200, y: 400, width: 90, height: 20)), Part(classes: ["continue"], text: "\u{E02D} CONTINUE TRAINING", frame: CGRect(x: 1200, y: 460, width: 200, height: 60))]
        #expect(ChessPage(solved)?.isOver == true && ChessPage(solved)?.next == CGRect(x: 1200, y: 460, width: 200, height: 60) && !page.isOver)
        #expect(ChessPage(lichess(moving: true)) == nil, "a man between two squares is on his way")
    }

    /// Chess.com lets a man glide, and Chrome goes on saying that he lies where he began.
    @Test func aManStandsWhereThePageSaysAndNotWhereHeLay() throws {
        var page = Self.chessCom("kr6/ppN5/8/8/8/8/8/6K1", last: ["e6", "c7"])
        let knight = try #require(page.parts.firstIndex { $0.classes.contains("wn") }), rook = try #require(page.parts.firstIndex { $0.classes.contains("br") })
        page.parts[knight].frame = CGRect(x: 690, y: 393, width: 75, height: 75)
        page.parts[rook].frame = CGRect(x: 766, y: 246, width: 74, height: 74)
        let read = try #require(ChessPage(page))
        #expect(read.men == (try ChessBoard(fen: "kr6/ppN5/8/8/8/8/8/6K1 b -", area: .zero, whiteBelow: true, opponent: .nobody)).men && read.whiteBelow && read.isWhite == false)
    }

    @Test func whoseMoveItIsHasToBeSure() throws {
        let fen = "1r4k1/pp6/4N3/8/8/8/8/6K1"
        #expect(try #require(ChessPage(Self.chessCom(fen, words: ["White to move"]))).board != nil && #require(ChessPage(Self.chessCom(fen, words: ["Ход белых"]))).isMarked == false)
        #expect(ChessPage(Self.chessCom(fen, words: ["Black to move"]))?.board == nil, "white sits below")
        // Nothing said; a man picked up; and what somebody writes in a chat.
        #expect(ChessPage(Self.chessCom(fen))?.isWhite == nil && ChessPage(Self.chessCom(fen, last: ["b8", "f8", "e6"]))?.isWhite == nil)
        #expect(ChessPage(Self.chessCom(fen, words: ["I think it was white to move there"]))?.isWhite == nil)
    }

    @Test func aBoardOutOfSightOrOneOfSeveralIsNone() {
        let page = Self.chessCom("1r4k1/pp6/4N3/8/8/8/8/6K1", last: ["b8", "f8"])
        var scrolled = page, two = page
        scrolled.sight = CGRect(x: 0, y: 300, width: 2000, height: 800)
        two.parts += Self.chessCom("4k3/8/8/8/8/8/8/4K3", x: 1200).parts
        #expect(ChessPage(page) != nil && ChessPage(scrolled) == nil && ChessPage(two) == nil && ChessPage(HandsPage(address: "", sight: Self.sight, parts: [])) == nil)
    }

    /// Without a model nobody asks who sits there, so only an address where nobody can.
    @Test func whomTheyPlayIsKnownByTheAddressOrNotAtAll() {
        for address in ["www.chess.com/puzzles/rated", "chess.com/puzzles", "www.chess.com/ru/puzzles/problem/123", "lichess.org/training", "lichess.org/training/WF84N"] { #expect(ChessPage.opponent(at: address) == .nobody, "\(address)") }
        for address in ["www.chess.com/play/computer", "www.chess.com/game/computer/3439401296", "chess.com/ru/game/computer/1"] { #expect(ChessPage.opponent(at: address) == .computer, "\(address)") }
        for address in ["www.chess.com/puzzles/battle", "www.chess.com/puzzles/rush", "www.chess.com/play/online", "www.chess.com/game/live/123", "www.chess.com/game/191162628502", "www.chess.com/game/computers/1", "www.chess.com/analysis", "lichess.org/racer", "lichess.org/abcdefgh", "lichess.org/",
                        "evil.com/puzzles", "chess.com.evil.com/puzzles", "evil.com/chess.com/puzzles", "www.chess.com/puzzlesomething", ""] { #expect(ChessPage.opponent(at: address) == nil, "\(address)") }
    }

    // MARK: - In a task

    private let chrome = HandsApp(name: "Google Chrome", bundleID: "com.google.Chrome", pid: 12), asked = Heard()
    private static let first = "1r4k1/pp6/4N3/8/8/8/8/6K1"

    /// A page that answers: after each pair of presses what comes next.
    private func rig(_ pages: [HandsPage], moves: [String], tab: String = "Puzzles - Chess.com", clock: LeapingClock = LeapingClock()) -> Rig {
        let rig = Rig(clock: clock), desktop = rig.desktop, asked = asked
        desktop.front = chrome
        rig.show([HandsElement(id: 1, role: "AXRadioButton", subrole: "AXTabButton", name: tab, value: "1", frame: CGRect(x: 0, y: 40, width: 190, height: 30))], app: chrome.name)
        // As Chrome answers for what lies there.
        desktop.hit = { [chrome] point in
            point.x > 1000 ? HandsTarget(role: "AXButton", name: "Next Puzzle", app: chrome.name, appID: chrome.bundleID) : HandsTarget(role: "AXGroup", subrole: "AXEmptyGroup", app: chrome.name, appID: chrome.bundleID)
        }
        desktop.web = { pages[min(desktop.inputs.count / 2, pages.count - 1)] }
        rig.engine.chessEngine = { script in
            asked.take(script)
            return moves[min(asked.pieces.count, moves.count) - 1]
        }
        return rig
    }

    @Test func anArrowTakesNoModel() async {
        let rig = rig([Self.chessCom(Self.first, last: ["b8", "f8"])], moves: ["move e6d8"])
        let outcome = await rig.engine.show(task: "какой следующий ход", asked: "какой следующий ход")
        #expect(outcome.state == .done && outcome.notes.last == "Knight e6 → d8" && rig.desktop.arrows.count == 1)
        #expect(rig.llm.requests.isEmpty && rig.desktop.shots.isEmpty && rig.desktop.inputs.isEmpty)
    }

    @Test func aPuzzleTakesNoneToItsEnd() async {
        let rig = rig([], moves: [])
        rig.engine.chessEngine = { [asked] script in
            await asked.take(script)
            return script.contains("1r4k1/pp1N4") ? "move g1g2" : "move d7f8"
        }
        // The first one is answered; the answer comes with the white king where it went.
        rig.desktop.web = { [desktop = rig.desktop] in
            switch desktop.inputs.count {
            case 0, 1: Self.chessCom("1r4k1/pp1N4/8/8/8/8/8/6K1", last: ["c8", "b8"])
            case 2, 3: Self.chessCom("5rk1/pp1N4/8/8/8/8/6K1/8", last: ["b8", "f8"])
            default: Self.chessCom("5Nk1/pp6/8/8/8/8/6K1/8", last: ["d7", "f8"], over: true)
            }
        }
        let outcome = await rig.engine.run(task: "реши эту задачу", asked: "реши эту задачу")
        #expect(outcome.state == .done && outcome.notes.last == "Solved: Knight d7 → f8." && rig.desktop.inputs.count == 4)
        #expect(rig.llm.requests.isEmpty && rig.desktop.shots.isEmpty && rig.questions.isEmpty)
    }

    /// The one that is done stays on the screen until the next is asked for.
    @Test func solvedOnesAreLeftBehind() async {
        func rigged() -> Rig {
            let rig = rig([], moves: ["move e6f8"])
            rig.desktop.web = { [desktop = rig.desktop] in
                switch desktop.inputs.count {
                case 0: Self.chessCom("5Nk1/pp6/8/8/8/8/6K1/8", last: ["d7", "f8"], over: true)
                case 1, 2: Self.chessCom("5rk1/pp6/4N3/8/8/8/8/6K1", last: ["b8", "f8"])
                default: Self.chessCom("5Nk1/pp6/8/8/8/8/8/6K1", last: ["e6", "f8"], over: true)
                }
            }
            return rig
        }
        let next = rigged(), outcome = await next.engine.run(task: "реши следующую задачу", asked: "реши следующую задачу")
        #expect(next.desktop.inputs.first == .click(at: CGPoint(x: 1120, y: 724), button: .left, count: 1, modifiers: []) && next.desktop.inputs.count == 3 && next.questions.isEmpty)
        #expect(outcome.notes.last == "Solved: Knight e6 → f8." && next.llm.requests.isEmpty)
        let shown = rigged(), said = await shown.engine.show(task: "покажи лучший ход", asked: "покажи лучший ход")
        #expect(said.notes.last?.hasPrefix("This puzzle is done.") == true && shown.desktop.inputs.isEmpty && shown.desktop.arrows.isEmpty && shown.llm.requests.isEmpty)
    }

    /// A person may sit there, or a window lie over it: then a model looks, as ever.
    @Test func whatThePageDoesNotSettleIsLookedAt() async {
        let live = rig([Self.chessCom(Self.first, last: ["b8", "f8"], at: "www.chess.com/game/live/1")], moves: ["move e6d8"])
        live.llm.then(.says("That is a game against a person."))
        _ = await live.engine.show(task: "покажи лучший ход", asked: "покажи лучший ход")
        #expect(live.llm.requests.count == 1 && live.desktop.arrows.isEmpty)
        let covered = rig([Self.chessCom(Self.first, last: ["b8", "f8"])], moves: ["move e6d8"])
        covered.desktop.hit = { _ in HandsTarget(role: "AXWindow", app: "Notes") }
        covered.llm.then(.says("Notes covers the board."), .says("Notes covers the board."))
        _ = await covered.engine.run(task: "сделай ход", asked: "сделай ход")
        #expect(covered.desktop.inputs.isEmpty && covered.llm.requests.count == 1)
    }

    /// Whose move it is stands there before the other side has made the first one.
    @Test func thePuzzleHasToHaveBegun() async {
        let clock = LeapingClock(), rig = rig([], moves: ["move e6d8"], clock: clock), began = clock.now
        rig.desktop.web = { clock.now.timeIntervalSince(began) < 0.8 ? Self.chessCom("1r4k1/pp3r2/4N3/8/8/8/8/6K1", words: ["White to move"]) : Self.chessCom(Self.first, last: ["f7", "f8"], words: ["White to move"]) }
        _ = await rig.engine.show(task: "покажи лучший ход", asked: "покажи лучший ход")
        #expect(asked.pieces.count == 1 && asked.pieces[0].contains(Self.first) && rig.llm.requests.isEmpty)
        // It never does: a model looks.
        let stuck = self.rig([Self.chessCom(Self.first, words: ["White to move"])], moves: ["move e6d8"])
        stuck.llm.then(.says("I can't tell."))
        _ = await stuck.engine.show(task: "покажи лучший ход", asked: "покажи лучший ход")
        #expect(stuck.llm.requests.count == 1 && stuck.desktop.arrows.isEmpty)
    }

    /// The page goes on telling what stands on a board that has been covered since.
    @Test func aWindowThatComesLaterStopsHim() async {
        let rig = rig([Self.chessCom("1r4k1/pp1N4/8/8/8/8/8/6K1", last: ["c8", "b8"]), Self.chessCom("5rk1/pp1N4/8/8/8/8/6K1/8", last: ["b8", "f8"])], moves: ["move g1g2", "move d7f8"])
        let open = rig.desktop.hit
        rig.desktop.hit = { [desktop = rig.desktop] in desktop.inputs.count < 2 ? open($0) : HandsTarget(role: "AXWindow", app: "Notes", appID: "com.apple.Notes") }
        rig.engine.chessEngine = { $0.contains("1r4k1/pp1N4") ? "move g1g2" : "move d7f8" }
        rig.llm.then(.says("Notes covers the board."), .says("Notes covers the board."))
        _ = await rig.engine.run(task: "реши", asked: "реши")
        #expect(rig.desktop.inputs.count == 2)
    }

    /// The computer's page before the first move: nothing is marked but the pawn they have picked up, and nothing says whose move
    /// it is. White begins. With the first move the game gets an address of its own.
    @Test func aGameWithTheComputerIsPlayedFromItsBeginning() async {
        let said = "сыграй за меня партию для теста", bots = "www.chess.com/play/computer", game = "www.chess.com/game/computer/3439401296", start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR"
        let pages = [Self.chessCom(start, last: ["e2"], at: bots),
                     Self.chessCom("rnbqkbnr/ppppp1pp/5p2/8/4P3/8/PPPP1PPP/RNBQKBNR", last: ["f7", "f6"], at: game),
                     Self.chessCom("rnbqkbnr/ppppp2p/5p2/6p1/3PP3/8/PPP2PPP/RNBQKBNR", last: ["g7", "g5"], at: game),
                     Self.chessCom("rnbqkbnr/ppppp2p/5p2/6pQ/3PP3/8/PPP2PPP/RNB1KBNR", last: ["d1", "h5"], at: game)]
        let rig = rig(pages, moves: [], tab: "Play Chess Online Against the Computer - Chess.com")
        rig.engine.chessEngine = { $0.contains("/8/8/8/8/") ? "move e2e4" : $0.contains("3PP3") ? "move d1h5" : "move d2d4" }
        let outcome = await rig.engine.run(task: said, asked: said)
        #expect(outcome.state == .done && outcome.notes.last == "Checkmate: Queen d1 → h5." && rig.desktop.inputs.count == 6)
        #expect(rig.llm.requests.isEmpty && rig.desktop.shots.isEmpty && rig.questions.isEmpty)
        #expect(ChessPage(Self.chessCom(start, whiteBelow: false, at: bots)).map { $0.board == nil } == true, "Black waits")
        // Where a person may sit nothing is played from the page: a model looks who it is.
        let live = self.rig([Self.chessCom(start, at: "www.chess.com/play/online")], moves: ["move e2e4"])
        live.llm.then(.says("That is a game against a person."))
        _ = await live.engine.run(task: said, asked: said)
        #expect(live.desktop.inputs.isEmpty && live.llm.requests.count == 1)
    }

    /// Where a pawn has got to the last rank both sites ask what it becomes: the queen lies on that square, and the knight,
    /// the rook and the bishop on the next ones.
    @Test(arguments: [("q", 8, false), ("n", 7, false), ("b", 5, false), ("q", 8, true)]) func aPawnBecomesWhatTheEngineSays(man: String, rank: Int, byItself: Bool) async throws {
        let bots = "www.chess.com/play/computer", rig = rig([], moves: ["move a7a8\(man)"], tab: "Play Chess Online Against the Computer - Chess.com")
        rig.desktop.web = { [desktop = rig.desktop] in
            desktop.inputs.count < (byItself ? 2 : 3) ? Self.chessCom("8/P5k1/8/8/8/8/7K/8", last: ["h7", "g7"], at: bots) : Self.chessCom("\(man.uppercased())7/6k1/8/8/8/8/7K/8", last: ["a7", "a8"], at: bots)
        }
        let outcome = await rig.engine.run(task: "сделай ход", asked: "сделай ход")
        let squares = [7, 8] + (byItself ? [] : [rank])
        #expect(rig.desktop.inputs == squares.map { .click(at: CGPoint(x: 396 + 37, y: 246 + (8 - $0) * 74 + 37), button: .left, count: 1, modifiers: []) })
        #expect(outcome.state == .done && rig.llm.requests.isEmpty)
    }

    /// Some bots take their time, and a long game takes more than a task may. He sees his own move, so there is nothing to look for.
    @Test func aBotMayThinkAndAGameMayBeLong() async throws {
        let bots = "www.chess.com/play/computer", clock = LeapingClock(), rig = rig([], moves: [], tab: "Play Chess Online Against the Computer - Chess.com", clock: clock), began = clock.now
        var moves = 0, moved = clock.now
        // Two rooks go up and down, thirty times, and then the page is gone.
        func fen(_ white: Int, _ black: Int) -> String { (white % 2 == 0 ? "6k1/5ppp/8/8/8/8/5PPP/R5K1" : "6k1/5ppp/8/8/8/8/R4PPP/6K1").replacingOccurrences(of: "6k1", with: black % 2 == 0 ? "r5k1" : "1r4k1") }
        rig.desktop.web = { [desktop = rig.desktop] in
            let made = desktop.inputs.count / 2
            if made == 30 { return nil }
            if made > moves { (moves, moved) = (made, clock.now) }
            let isAnswered = made == 0 || clock.now.timeIntervalSince(moved) > 12
            let last = made % 2 == 0 ? ["b8", "a8"] : ["a8", "b8"]
            return isAnswered ? Self.chessCom(fen(made, made), last: last, at: bots) : Self.chessCom(fen(made, made - 1), last: made % 2 == 1 ? ["a1", "a2"] : ["a2", "a1"], at: bots)
        }
        rig.engine.chessEngine = { $0.contains("R5K1") ? "move a1a2" : "move a2a1" }
        rig.llm.then(.says("Still going."))
        _ = await rig.engine.run(task: "доиграй до конца", asked: "доиграй до конца")
        #expect(rig.desktop.inputs.count == 60 && clock.now.timeIntervalSince(began) > HandsLimits.taskSeconds)
        #expect(rig.llm.requests.count == 1, "only once nothing answers any more")
    }

    /// What he cannot read may be the answer, and then nobody is thinking: a model looks soon.
    @Test func forABoardHeCannotReadHeDoesNotWait() async {
        let bots = "www.chess.com/play/computer", clock = LeapingClock(), rig = rig([], moves: ["move a1a2"], tab: "Play Chess Online Against the Computer - Chess.com", clock: clock)
        var moved: Date?
        rig.desktop.web = { [desktop = rig.desktop] in
            if desktop.inputs.count < 2 { return Self.chessCom("r5k1/5ppp/8/8/8/8/5PPP/R5K1", last: ["b8", "a8"], at: bots) }
            if moved == nil { moved = clock.now }
            // His own move, and a second later a board that no move leads to.
            return clock.now.timeIntervalSince(moved!) < 1 ? Self.chessCom("r5k1/5ppp/8/8/8/8/R4PPP/6K1", last: ["a1", "a2"], at: bots) : Self.chessCom("6k1/8/8/8/8/8/R4PPP/6K1", at: bots)
        }
        rig.llm.then(.says("Another game."))
        _ = await rig.engine.run(task: "доиграй до конца", asked: "доиграй до конца")
        #expect(rig.llm.requests.count == 1 && clock.now.timeIntervalSince(moved!) < 10)
        #expect(rig.llm.text(1).contains("could not be read"))
    }

    /// Taken in passing: a man goes from a square that nobody has moved to.
    @Test func aPawnTakenInPassingIsFollowed() async {
        for said in ["сделай ход", "реши"] {
            let rig = rig([Self.chessCom("4k3/8/8/3pP3/8/8/8/4K3", last: ["d7", "d5"]), Self.chessCom("4k3/8/3P4/8/8/8/8/4K3", last: ["e5", "d6"], over: said == "реши")], moves: ["move e5d6"])
            let outcome = await rig.engine.run(task: said, asked: said)
            #expect(outcome.state == .done && rig.desktop.inputs.count == 2 && rig.llm.requests.isEmpty && rig.questions.isEmpty, "\(said)")
            #expect(asked.pieces.last?.contains("4k3/8/8/3pP3/8/8/8/4K3 w - d6") == true)
        }
    }

    // MARK: - What is asked

    @Test func atTheBoardAFewWordsAreEnough() {
        for said in ["какой следующий ход", "можешь подсказать, какой ход сделать", "Тишка, какой ход?", "что мне тут делать", "подскажи", "куда идти", "покажи стрелкой лучший ход, пожалуйста", "как решить", "дай подсказку", "какой ход сделать", "подскажи, какой ход сделать", "что лучше сыграть", "which move to make", "what move should I play", "what move should I play on this board", "tell me what move to make", "next move?", "what should I do", "найди лучший ход",
                     "Найти лучший ход в шахматах на экране и показать его стрелкой"] { #expect(ChessRequest(atBoard: said) == .show, "\(said)") }
        for said in ["сходи", "сделай следующий ход", "походи за меня", "найди лучший ход и сходи", "можешь сделать ход", "make the next move", "сыграй ход", "сделай ход в партии", "сделай ход для теста"] { #expect(ChessRequest(atBoard: said) == .play, "\(said)") }
        for said in ["реши", "реши эту задачу", "реши следующую", "реши ещё одну", "давай решай дальше", "доиграй до конца", "solve it", "сыграй партию", "сыграй за меня партию для теста", "play a game"] { #expect(ChessRequest(atBoard: said) == .playOn, "\(said)") }
        // One word that does not belong there, and the chat reads the sentence.
        for said in ["should I play on", "почему этот ход лучший", "отмени ход", "верни ход назад", "не ходи", "сходи конём", "сходи e4", "какой ход сделал соперник", "сходи за хлебом", "реши задачу по физике", "играй музыку", "сдавайся", "закрой шахматы",
                     "why is that the best move", "undo the move", "don't make a move", "move the window", "привет", "сколько времени", "спасибо", "следующий", "открой следующую вкладку", ""] { #expect(ChessRequest(atBoard: said) == nil, "\(said)") }
    }

    @Test func onlyWhereABoardIsInFront() async {
        let board = rig([Self.chessCom(Self.first)], moves: []), mail = rig([], moves: [], tab: "Inbox - Mail")
        #expect(await board.engine.chess("какой следующий ход") == true)
        #expect(await board.engine.chess("реши") == false)
        for said in ["какой ход сделать", "what move should I play on this board"] { #expect(await board.engine.chess(said) == true, "\(said)") }
        #expect(await board.engine.chess("почему этот ход лучший") == nil)
        #expect(await mail.engine.chess("реши") == nil)
        #expect(await Rig().engine.chess("реши") == nil)
    }
}
