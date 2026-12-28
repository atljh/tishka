import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// A move at a chessboard: the model reads the position, an engine finds the move, and he shows it with an arrow or, asked to
// play, makes it. Both go the way of everything else: the arrow is a ring with a beginning, and the move two presses.
extension HandsEngine {
    /// Brings the chessboard forward that they have open in a browser, behind another window or another tab: asked for a move
    /// they mean that one. Only at the beginning; later they may have gone elsewhere on purpose. Where there is none, or it
    /// does not come, what is in front is looked at.
    // ponytail: by the names of the tabs. A board in front that nothing names, a picture in a chat, loses to such a tab; one in
    // the second window of a browser is chosen there, but the window stays where it is; a window in the Dock or on another
    // Space is not found; and a tab that slept may still be loading when he looks.
    func fetchBoard(_ run: HandsRun) async throws {
        guard ChessRequest.isAbout(run.asked) || ChessRequest.isAbout(run.task), run.app.map({ ChessRequest.rank(ofTab: $0.name) == nil }) ?? true else { return }
        let front = run.app
        var best: (app: HandsApp, tab: BoardTab)?
        for app in [front].compactMap({ $0 }) + desktop.runningApps().filter({ front?.isSame(as: $0) != true }) where await desktop.isBrowser(app) {
            if let tab = await boardTab(of: app), best.map({ tab.order < $0.tab.order }) ?? true { best = (app, tab) }
        }
        try checkpoint(run)
        guard let (app, first) = best, !(first.chosen && front?.isSame(as: app) == true) else { return }   // they are looking at it
        doing(tr("Bringing the board forward", "Вывожу доску вперёд"), run)
        try await yield(run)
        guard await desktop.activate(app) else { return Log.info("hands: chess: the browser with the board did not come forward") }
        run.app = app
        // Looked for again, as the numbers of the last list are gone. A page changes its title whenever it likes.
        run.list = await desktop.elements(of: app, .tabs)
        guard let tab = await boardTab(of: app), !tab.chosen else { return Log.info("hands: chess: brought the browser with the board forward") }
        let acted = run.acted
        run.fetches = true
        defer { (run.fetches, run.acted) = (false, acted) }   // the arrow or the move is what he did
        let did = try await perform(HandsCall(tool: "press_element", action: .pressElement(tab.id), say: "", label: "the tab with the board"), run)
        guard !did.failed else { return Log.info("hands: chess: the tab with the board could not be pressed") }
        var isThere = false
        try await until(HandsLimits.coming) {
            isThere = await self.boardTab(of: app).map { $0.chosen && $0.rank <= tab.rank } ?? false
            return isThere
        }
        try await pause(pauses.settle)   // until it is drawn
        Log.info("hands: chess: the tab with the board was pressed and \(isThere ? "came" : "did not come") forward")
    }

    private struct BoardTab {
        var id: Int, rank: Int, chosen: Bool
        var order: Int { 2 * rank + (chosen ? 0 : 1) }
    }

    /// The tab of a browser that most surely has a chessboard. By its whole name: the site stands at the end, where a list cuts it off.
    private func boardTab(of app: HandsApp) async -> BoardTab? {
        var tabs: [BoardTab] = []
        for tab in await desktop.elements(of: app, .tabs).elements where tab.subrole == "AXTabButton" {
            if let rank = await desktop.inspect(element: tab.id)?.name.flatMap(ChessRequest.rank) { tabs.append(BoardTab(id: tab.id, rank: rank, chosen: tab.value == "1")) }
        }
        return tabs.min { $0.order < $1.order }
    }

    /// Asked for nothing but a move he needs one look: the picture, one short question to the model, the engine. No list of
    /// what is on the screen, as a board says nothing of itself there, and no plan.
    /// - Returns: nil where that was not enough, and for whether a move he has made is there: the steps of a task go on from here.
    func glance(_ run: HandsRun) async throws -> HandsOutcome? {
        guard let request = ChessRequest(run.asked) ?? ChessRequest(run.task), run.showing || request != .show,
              let tool = run.tools.first(where: { $0.name == "chess_move" }) else { return nil }
        run.goesOn = request == .playOn ? true : ChessRequest(run.asked) == nil ? nil : false
        for step in 1...2 {   // twice if the user has clicked or scrolled meanwhile
            run.step = step
            try await yield(run)
            try await retarget(run)
            try checkpoint(run)
            if !run.added.isEmpty { return nil }   // what they have said besides is for the steps
            run.acts = desktop.user.acts
            measure(run)
            doing(tr("Looking at the board", "Смотрю на доску"), run)
            let arrived = clock.now
            // The Mac's own board is seen at an angle, and names its squares at once.
            run.list = HandsScreen()
            if let app = run.app, app.bundleID == "com.apple.Chess" { run.list = await desktop.elements(of: app, .windows) }
            else if let app = run.app {
                // The title of the window. And a browser says nothing of what lies under a click until it has been asked who it
                // is; the gate wants to know that.
                run.title = await desktop.elements(of: app, .button("AXCloseButton")).windows.first?.title
                if var board = await recall(run) {
                    board.goesOn = request == .playOn
                    run.recalled = true
                    let did = try await perform(HandsCall(tool: tool.name, action: .chess(board), say: "", label: tool.name), run)
                    run.history.did(step: step, did.line, risk: HandsStepText.riskLine(tool: tool.name, action: nil, failed: did.failed))
                    Log.info("hands: chess: a board he knows, \(milliseconds(since: arrived)) ms")
                    if let outcome = try await over(run) { return outcome }
                    if !did.failed || !run.acted.isEmpty { return nil }
                    run.recalled = false   // and the model reads it
                    run.acts = desktop.user.acts
                }
            }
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
                // «Реши задачу» may be about something else that is on the screen.
                if said.isEmpty || (ChessRequest(run.asked, sure: true) ?? ChessRequest(run.task, sure: true)) == nil { return nil }
                note(said, run)
                return finish(run, said: true)
            }
            let did = try await perform(reply.turn.toolCalls, run)
            Log.info("hands: chess: looked \(milliseconds(since: arrived) - milliseconds(since: looked)) ms, model \(milliseconds(since: looked) - milliseconds(since: thought)) ms, engine and move \(milliseconds(since: thought)) ms")
            if let outcome = try await over(run) { return outcome }
            guard did.last?.failed == true, run.acted.isEmpty, run.added.count == run.known, astray(run, since: run.acts) != nil else { return nil }
        }
        return nil
    }

    /// The board as he knows it from the last time. nil: a model has to read it.
    private func recall(_ run: HandsRun) async -> ChessBoard? {
        guard let area = chessMemory?.board.area else { return nil }
        var why = "a side was named", board: ChessBoard?
        if !ChessRequest.namesSide(run.asked), !ChessRequest.namesSide(run.task) {
            why = "no picture"
            if let picture = await desktop.pixels(of: area, side: ChessMemory.side) {
                board = chessMemory?.read(picture, app: run.app, title: run.title, at: clock.now)
                why = chessMemory?.miss ?? ""
            }
        }
        if board == nil { Log.info("hands: chess: the board he knows did not do: \(why)") }
        return board
    }

    /// Whether the move is shown, or made and there to be seen, or refused. nil: somebody has to look.
    private func over(_ run: HandsRun) async throws -> HandsOutcome? {
        if let result = run.result {
            note(result, run)
            return finish(run, said: true)
        }
        if run.shown { return finish(run, said: true) }
        guard run.played != nil, let memory = chessMemory else { return nil }
        var isThere = false, last: [UInt8]?
        try await until(HandsLimits.showing) {
            // The answer to it may be there as well.
            if let picture = await self.desktop.pixels(of: memory.board.area, side: ChessMemory.side), picture != last {
                (last, isThere) = (picture, (memory.follow(picture)?.plies ?? 0) > 0)
            }
            return isThere
        }
        return isThere ? finish(run, said: true) : nil
    }

    func chess(_ board: ChessBoard, _ call: HandsCall, _ run: HandsRun) async throws -> Did {
        guard board.opponent != .person else {
            let no = HandsError(tr("Against a person an engine's move is cheating. I help against the computer, with puzzles and once the game is over.",
                                "Против человека ход движка — это обман. Я помогаю в игре с компьютером, с задачами и когда партия окончена."), refused: true)
            run.result = no.message   // the last word: nobody is to look for another way
            throw no
        }
        guard let chessEngine else { throw HandsError("there is no chess engine on this computer; do not work out a move yourself") }
        let acts = desktop.user.acts, answer: String, picture = run.title == nil ? nil : await desktop.pixels(of: board.area, side: ChessMemory.side)
        do {
            answer = try await lasting(run, hands: true) { [script = board.script] in try await chessEngine(script) }.get()
        } catch is CancellationError {
            try checkpoint(run)
            throw HandsError("\(astray(run, since: acts) ?? "the user came in between"); look again first")
        }
        let move = try board.move(from: answer), listed = ChessBoard.listed(in: run.list.elements)
        if listed == nil, let picture, let app = run.app, let title = run.title, !run.recalled {
            chessMemory = ChessMemory(board, picture, app: app, title: title, at: clock.now)
            Log.info("hands: chess: board \(chessMemory == nil ? "not " : "")learned")
        }
        guard run.showing else {
            let did = try await play(move, on: board, listed, call, run)
            guard run.goesOn ?? board.goesOn, !did.failed else { return did }
            guard let memory = chessMemory, memory.position.men == board.men else {
                Log.info("hands: chess: does not play on: he does not know the board")
                return did
            }
            return try await playOn(board, memory, after: move, call, run)
        }

        var from = board.frame(of: move.from)
        if let element = listed?[move.from] {
            guard let now = await desktop.frame(of: element.id) else { throw HandsError("the board is not there any more; look again first") }
            from = now
        }
        let to = listed?[move.to].map { HandsSpot.element($0.id) } ?? .area(board.frame(of: move.to))
        return Did(line: "\(call.label): \(try await show(to, from: from, move.text, last: true, run))", wantShot: true, endsStep: true)
    }

    /// What becomes of a move he has made.
    private enum Answer {
        case move(ChessMoves)
        /// The game is over with it.
        case none(draw: Bool)
        /// It was not taken: the man is back where he was.
        case back
        case silence
    }

    /// The puzzle or the game to its end. He sees the answers himself, and no model is asked between two moves. Each move goes
    /// through the gate as if it were the only one, and waits for the user's hands.
    private func playOn(_ first: ChessBoard, _ known: ChessMemory, after move: ChessBoard.Move, _ call: HandsCall, _ run: HandsRun) async throws -> Did {
        var memory = known, move = move, made = [move.text], began = clock.now, did = Did(line: "", wantShot: true, changed: true, endsStep: true)
        defer { run.played = nil }   // what comes of the last one is for a model to see
        func end(_ why: String) -> Did {
            did.line = "chess_move: made \(made.count) moves (\(made.suffix(5).joined(separator: ", "))); \(why)"
            log(why)
            return did
        }
        func log(_ why: String) { Log.info("hands: chess: played \(made.count) moves in \(milliseconds(since: began)) ms; \(why)") }   // why: fixed words
        while made.count < HandsLimits.chessMoves {
            let position: ChessMoves
            switch try await answer(memory, first, run) {
            case .move(let now): position = now
            case .none(let draw):
                run.result = draw ? tr("The game is over: a draw.", "Партия окончена: ничья.") : tr("Checkmate: \(move.text).", "Мат: \(move.text).")
                return end("the game is over")
            case .back:
                run.result = tr("This move was not taken, so I stopped: \(move.text).", "Этот ход не приняли, поэтому я остановился: \(move.text).")
                return end("the last one was taken back")
            case .silence: return end("nothing has answered the last one that could be read: look whether it is finished")
            }
            memory.advance(to: position, at: clock.now)
            chessMemory = memory
            let board = first.with(position)
            while true {   // once more if the user has come in between
                try await yield(run)
                try await retarget(run)
                try checkpoint(run)
                if run.added.count > run.known { return end("the user said something more") }
                run.acts = desktop.user.acts
                guard run.app?.isSame(as: memory.app) == true, let picture = await desktop.pixels(of: first.area, side: ChessMemory.side), memory.follow(picture)?.plies == 0,
                      let chessEngine else { return end("then the board was another one: look again") }
                guard case .success(let line) = await lasting(run, hands: true, { [script = board.script] in try await chessEngine(script) }) else {
                    try checkpoint(run)
                    if run.added.count == run.known, desktop.user.acts != run.acts { continue }
                    return end("then there was no move from the engine")
                }
                if !line.hasPrefix("move ") {
                    run.result = tr("The game is over.", "Партия окончена.")
                    return end("the game is over")
                }
                move = try board.move(from: line)
                let acted = run.acted.count, next = try await play(move, on: board, nil, call, run)
                if !next.failed { break }
                if run.acted.count == acted, run.added.count == run.known, astray(run, since: run.acts) != nil { continue }
                log("a press did not go through")
                return next
            }
            made.append(move.text)
        }
        return end("that is the most at a time")
    }

    // ponytail: polled, only while he waits for the answer to his own move; nothing tells when a picture changes.
    private func answer(_ memory: ChessMemory, _ board: ChessBoard, _ run: HandsRun) async throws -> Answer {
        var end = clock.now.addingTimeInterval(HandsLimits.answerToMove), isThere = false, last: [UInt8]?
        while clock.now < end, run.added.count == run.known {
            try checkpoint(run)
            // A man on his way, or a tick that the page puts on a square, is on no board that he knows: that passes.
            if let picture = await desktop.pixels(of: board.area, side: ChessMemory.side), picture != last {
                last = picture
                switch memory.follow(picture) {
                case (let now, 2)?: return .move(now)
                case (let now, 1)? where !isThere:
                    (isThere, end) = (true, clock.now.addingTimeInterval(HandsLimits.answerToMove))
                    if let line = try? await chessEngine?(board.with(now).script), ChessBoard.isAnswer(line), !line.hasPrefix("move ") { return .none(draw: line.hasPrefix("1/2")) }
                case (_, 0)? where isThere: return .back
                default: break
                }
            }
            try await pause(HandsLimits.boardPoll)
        }
        return .silence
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
        run.played = board
        return Did(line: "chess_move: pressed \(move.from) and then \(move.to); look whether the man has moved", wantShot: true, changed: true, action: last?.action, endsStep: true)
    }
}
