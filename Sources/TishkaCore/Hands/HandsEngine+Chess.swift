import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// A move at a chessboard: the model reads the position, an engine finds the move, and he shows it with an arrow or, asked to
// play, makes it. Both go the way of everything else: the arrow is a ring with a beginning, and the move two presses.
extension HandsEngine {
    /// Asked for nothing but a move he needs one look: the picture, one short question to the model, the engine. No list of
    /// what is on the screen, as a board says nothing of itself there, and no plan.
    /// - Returns: nil where that was not enough, and for whether a move he has made is there: the steps of a task go on from here.
    func glance(_ run: HandsRun) async throws -> HandsOutcome? {
        guard let request = ChessRequest(run.asked) ?? ChessRequest(run.task), run.showing || request == .play,
              let tool = run.tools.first(where: { $0.name == "chess_move" }) else { return nil }
        for step in 1...2 {   // twice if the user has clicked or scrolled meanwhile
            run.step = step
            try await yield(run)
            try await retarget(run)
            try checkpoint(run)
            run.acts = desktop.user.acts
            measure(run)
            doing(tr("Looking at the board", "Смотрю на доску"), run)
            let arrived = clock.now
            // The Mac's own board is seen at an angle, and names its squares at once.
            run.list = HandsScreen()
            if let app = run.app, app.bundleID == "com.apple.Chess" { run.list = await desktop.elements(of: app, .windows) }
            // A browser says nothing of what lies under a click until it has been asked who it is; the gate wants to know that.
            else if let app = run.app, !run.showing { _ = await desktop.elements(of: app, .button("AXCloseButton")) }
            let shot = try await capture(nil)
            fit(shot, run)
            run.known = run.added.count
            var text = "The user's words: \(run.asked.jsonQuoted)\nThe app in front: \((run.app?.name ?? "none").jsonQuoted)\nThe screenshot: \(Int(run.screen.width)) x \(Int(run.screen.height)) px"
            if !run.list.elements.isEmpty { text += "\nWhat the app lists:\n" + HandsStepText.table(run.list, scale: run.scale) }
            var ask = LLMRequest(tier: .strong, system: HandsTools.board, messages: [.user([.text(text), .jpeg(shot.jpeg)])], tools: [tool], maxTokens: HandsLimits.replyTokens)
            ask.effort = .low
            let looked = clock.now
            guard let reply = try await think(ask, run) else { return nil }   // the user said more: that may be another task
            let thought = clock.now
            if reply.stop == .refusal { return ended(run, .refused, tr("I declined that one.", "От этого я отказался.")) }
            guard [.end, .toolUse].contains(reply.stop) else { return nil }
            if reply.turn.toolCalls.isEmpty {   // there is no board, or something covers it
                let said = reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if said.isEmpty { return nil }
                note(said, run)
                return finish(run, said: true)
            }
            let did = try await perform(reply.turn.toolCalls, run)
            Log.info("hands: chess: looked \(milliseconds(since: arrived) - milliseconds(since: looked)) ms, model \(milliseconds(since: looked) - milliseconds(since: thought)) ms, engine and move \(milliseconds(since: thought)) ms")
            if run.shown || run.result != nil {
                if let result = run.result { note(result, run) }
                return finish(run, said: true)
            }
            guard did.last?.failed == true, run.acted.isEmpty, run.added.count == run.known, astray(run, since: run.acts) != nil else { return nil }
        }
        return nil
    }

    func chess(_ board: ChessBoard, _ call: HandsCall, _ run: HandsRun) async throws -> Did {
        guard board.opponent != .person else {
            let no = HandsError(tr("Against a person an engine's move is cheating. I help against the computer, with puzzles and once the game is over.",
                                "Против человека ход движка — это обман. Я помогаю в игре с компьютером, с задачами и когда партия окончена."), refused: true)
            run.result = no.message   // the last word: nobody is to look for another way
            throw no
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
