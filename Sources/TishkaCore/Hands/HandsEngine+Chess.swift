import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// A move at a chessboard: the model reads the position, an engine finds the move, and he shows it with an arrow or, asked to
// play, makes it. Both go the way of everything else: the arrow is a ring with a beginning, and the move two presses.
extension HandsEngine {
    func chess(_ board: ChessBoard, _ call: HandsCall, _ run: HandsRun) async throws -> Did {
        guard board.opponent != .person else {
            throw HandsError(tr("Against a person an engine's move is cheating. I help against the computer, with puzzles and once the game is over.",
                                "Против человека ход движка — это обман. Я помогаю в игре с компьютером, с задачами и когда партия окончена."), refused: true)
        }
        guard let chessEngine else { throw HandsError("there is no chess engine on this computer; do not work out a move yourself") }
        let acts = desktop.user.acts, answer: String
        do {
            answer = try await lasting(run, hands: true) { [script = board.script] in try await chessEngine(script) }.get()
        } catch is CancellationError {
            try checkpoint(run)
            throw HandsError("\(astray(run, since: acts) ?? "the user came in between"); look again first")
        }
        let move = try board.move(from: answer), listed = ChessBoard.listed(in: run.list.elements)
        guard run.showing else { return try await play(move, on: board, listed, call, run) }

        var from = board.frame(of: move.from)
        if let element = listed?[move.from] {
            guard let now = await desktop.frame(of: element.id) else { throw HandsError("the board is not there any more; look again first") }
            from = now
        }
        let to = listed?[move.to].map { HandsSpot.element($0.id) } ?? .area(board.frame(of: move.to))
        return Did(line: "\(call.label): \(try await show(to, from: from, move.text, last: true, run))", wantShot: true, endsStep: true)
    }

    /// Two presses, each through the gate like any other: on the man, and on where it goes.
    private func play(_ move: ChessBoard.Move, on board: ChessBoard, _ listed: [String: HandsElement]?, _ call: HandsCall, _ run: HandsRun) async throws -> Did {
        note(move.text, run)
        var last: Did?
        for square in [move.from, move.to] {
            let frame = board.frame(of: square)
            let action = listed?[square].map { HandsAction.pressElement($0.id) } ?? .click(at: CGPoint(x: frame.midX, y: frame.midY), button: .left, count: 1, modifiers: [])
            if let before = last?.action { try await settle(after: before, before: action, run) }
            try checkpoint(run)
            var did = try await perform(HandsCall(tool: call.tool, action: action, say: "", label: "chess_move, \(square)"), run)
            did.changed = did.changed || last != nil   // the man may be picked up already
            if did.failed { return did }
            last = did
        }
        return Did(line: "chess_move: pressed \(move.from) and then \(move.to); look whether the man has moved", wantShot: true, changed: true, action: last?.action, endsStep: true)
    }
}
