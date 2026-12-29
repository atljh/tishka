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
        run.fetched = true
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
        // Only where the words may be such: it lists the tabs.
        let near = if let app = run.app, [run.asked, run.task].contains(where: { ChessRequest($0) == nil && ChessRequest(atBoard: $0) != nil }) { await isAtBoard(app) } else { false }
        func request(in text: String) -> ChessRequest? { ChessRequest(text) ?? (near ? ChessRequest(atBoard: text) : nil) }
        let own = request(in: run.asked)
        if own == nil, request(in: run.task) == nil, ChessRequest.isAbout(run.task) { Log.info("hands: chess: takes the steps of a task: more than a move is asked for") }
        guard let request = own ?? request(in: run.task), run.showing || request != .show,
              let tool = run.tools.first(where: { $0.name == "chess_move" }) else { return nil }
        run.goesOn = request == .playOn ? true : own == nil ? nil : false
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
                let page = try await page(of: app, request, run)
                if let outcome = try await over(run) { return outcome }
                let known = if let page { page } else { await recall(run) }
                if var board = known {
                    board.goesOn = request == .playOn
                    run.recalled = true
                    let did = try await perform(HandsCall(tool: tool.name, action: .chess(board), say: "", label: tool.name), run)
                    run.history.did(step: step, did.line, risk: HandsStepText.riskLine(tool: tool.name, action: nil, failed: did.failed))
                    Log.info("hands: chess: \(page == nil ? "a board he knows" : "read from the page"), \(milliseconds(since: arrived)) ms")
                    if let outcome = try await over(run) { return outcome }
                    if !did.failed || !run.acted.isEmpty { return nil }
                    (run.recalled, run.paged) = (false, nil)   // and the model reads it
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

    /// The board as the page tells it, for an address that says whom they play. It waits for a move that is still being made, and
    /// for the page to come. nil: a model has to look, and the log says why.
    private func page(of app: HandsApp, _ request: ChessRequest, within patience: TimeInterval = HandsLimits.boardComes, _ run: HandsRun) async throws -> ChessBoard? {
        guard !ChessRequest.namesSide(run.asked), !ChessRequest.namesSide(run.task) else { return nil }
        let end = clock.now.addingTimeInterval(patience)
        var why = "it is no page that he knows"
        while true {
            let isLast = clock.now >= end
            // A tab that he has only just chosen may still have to say what it is.
            let raw = await desktop.page(of: app)
            if raw == nil, !run.fetched { break }
            if let raw {
                guard ChessPage.opponent(at: raw.address) != nil else {
                    why = "the address does not say whom they play"
                    break
                }
                why = "no board on the page"
                if let page = ChessPage(raw) {
                    if page.isOver {
                        guard request == .playOn, let next = page.next else {
                            run.result = tr("This puzzle is done. Say “solve the next one” to go on.", "Эта задача уже решена. Скажите «реши следующую», чтобы продолжить.")
                            return nil
                        }
                        // The next one, through the gate like any other press.
                        let did = try await perform(HandsCall(tool: "click", action: .click(at: CGPoint(x: next.midX, y: next.midY), button: .left, count: 1, modifiers: []), say: "", label: "the next puzzle"), run)
                        guard !did.failed else {
                            why = "the next puzzle could not be had"
                            break
                        }
                        try await until(HandsLimits.answerToMove) { await self.desktop.page(of: app).flatMap(ChessPage.init).map { $0.men != page.men && !$0.isOver } ?? false }
                        return try await self.page(of: app, .play, within: HandsLimits.nextPuzzleComes, run)   // once: what comes now is the board
                    }
                    why = "it is not their move, or the page does not say"
                    if let board = page.board, page.isMarked || isLast && page.opponent == .computer || board.men == ChessMemory.start {
                        run.paged = page
                        return board
                    }
                }
            }
            guard clock.now < end else { break }
            try await pause(HandsLimits.boardPoll)
            try checkpoint(run)
        }
        Log.info("hands: chess: not read from the page: \(why)")
        return nil
    }

    /// Whether the tab they look at has a chessboard, by its name.
    func isAtBoard(_ app: HandsApp) async -> Bool {
        guard await desktop.isBrowser(app), let tab = await boardTab(of: app) else { return false }
        return tab.chosen && tab.rank == 0
    }

    /// What the board looks like now: as the page tells it, where that has told it before.
    private func look(_ area: CGRect, _ run: HandsRun) async -> ChessMemory.Look? {
        guard run.paged != nil else { return await desktop.pixels(of: area, side: ChessMemory.side).map(ChessMemory.Look.picture) }
        // Somebody else may sit there by now, or the board lie elsewhere.
        guard let app = run.app, let page = await desktop.page(of: app).flatMap(ChessPage.init), page.opponent == run.paged?.opponent, page.area == area else { return nil }
        run.paged = page
        return .men(page.men)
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
        var isThere = false, last: ChessMemory.Look?
        try await until(HandsLimits.showing) {
            // The answer to it may be there as well.
            if let picture = await self.look(memory.board.area, run), picture != last {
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
        let acts = desktop.user.acts, answer: String, picture = run.title == nil || run.paged != nil ? nil : await desktop.pixels(of: board.area, side: ChessMemory.side)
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
        if run.paged != nil {
            if let app = await cover(of: move, on: board, run) { throw HandsError("a window of \(app) lies over the board") }
            if let app = run.app { chessMemory = ChessMemory(board, app: app, title: run.title ?? "", at: clock.now) }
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

    /// The app whose window lies over one of the two squares: the page tells what stands on a board that nobody can see.
    private func cover(of move: ChessBoard.Move, on board: ChessBoard, _ run: HandsRun) async -> String? {
        guard run.paged != nil else { return nil }
        for square in [move.from, move.to] {
            if let app = await desktop.inspect(at: board.frame(of: square).middle)?.app, app != run.app?.name { return app }
        }
        return nil
    }

    /// What becomes of a move he has made.
    private enum Answer {
        case move(ChessMoves)
        /// The game is over with it.
        case none(draw: Bool)
        /// It was not taken: the man is back where he was.
        case back
        /// The page says that the puzzle is done.
        case solved
        /// - Parameter why: fixed words, for the log.
        case silence(why: String)
    }

    /// The puzzle or the game to its end. He sees the answers himself, and no model is asked between two moves. Each move goes
    /// through the gate as if it were the only one, and waits for the user's hands.
    private func playOn(_ first: ChessBoard, _ known: ChessMemory, after move: ChessBoard.Move, _ call: HandsCall, _ run: HandsRun) async throws -> Did {
        var memory = known, move = move, made = [move.text], began = clock.now, did = Did(line: "", wantShot: true, changed: true, endsStep: true)
        var ending = "he was stopped", waited = 0, thought = 0, pressed = 0   // fixed words, and milliseconds
        defer {
            run.played = nil   // what comes of the last one is for a model to see
            Log.info("hands: chess: played \(made.count) moves in \(milliseconds(since: began)) ms (the answers \(waited), the engine \(thought), the presses \(pressed)); \(ending)")
        }
        func end(_ why: String) -> Did {
            did.line = "chess_move: made \(made.count) moves (\(made.suffix(5).joined(separator: ", "))); \(why)"
            ending = why
            return did
        }
        while made.count < HandsLimits.chessMoves {
            let position: ChessMoves, asked = clock.now, answer = try await answer(memory, first, run)
            waited += milliseconds(since: asked)
            switch answer {
            case .move(let now): position = now
            case .none(let draw):
                run.result = draw ? tr("The game is over: a draw.", "Партия окончена: ничья.") : tr("Checkmate: \(move.text).", "Мат: \(move.text).")
                return end("the game is over")
            case .back:
                run.result = tr("This move was not taken, so I stopped: \(move.text).", "Этот ход не приняли, поэтому я остановился: \(move.text).")
                return end("the last one was taken back")
            case .solved:
                run.result = tr("Solved: \(move.text).", "Задача решена: \(move.text).")
                return end("the puzzle is solved")
            case .silence(let why): return end("\(why): look whether it is finished")
            }
            memory.advance(to: position, at: clock.now)
            chessMemory = memory
            run.deadline = clock.now.addingTimeInterval(HandsLimits.taskSeconds)   // a game that goes on is not stuck, and `chessMoves` is its end
            var board = first.with(position)
            if let page = run.paged, page.men == position.men { board.passant = page.passant ?? "-" }
            while true {   // once more if the user has come in between
                try await yield(run)
                try await retarget(run)
                try checkpoint(run)
                if run.added.count > run.known { return end("the user said something more") }
                run.acts = desktop.user.acts
                guard run.app?.isSame(as: memory.app) == true, let picture = await look(first.area, run), memory.follow(picture)?.plies == 0,
                      let chessEngine else { return end("then the board was another one: look again") }
                let looked = clock.now, found = await lasting(run, hands: true) { [script = board.script(seconds: board.opponent == .computer ? 10 : 20)] in try await chessEngine(script) }   // in a game there is a next move
                thought += milliseconds(since: looked)
                guard case .success(let line) = found else {
                    try checkpoint(run)
                    if run.added.count == run.known, desktop.user.acts != run.acts { continue }
                    return end("then there was no move from the engine")
                }
                if !line.hasPrefix("move ") {
                    run.result = tr("The game is over.", "Партия окончена.")
                    return end("the game is over")
                }
                move = try board.move(from: line)
                if await cover(of: move, on: board, run) != nil { return end("then a window lay over the board") }
                let acted = run.acted.count, decided = clock.now, next = try await play(move, on: board, nil, call, run)
                pressed += milliseconds(since: decided)
                if !next.failed { break }
                if run.acted.count == acted, run.added.count == run.known, astray(run, since: run.acts) != nil { continue }
                ending = "a press did not go through"
                return next
            }
            made.append(move.text)
        }
        return end("that is the most at a time")
    }

    // ponytail: polled, only while he waits for the answer to his own move; nothing tells when a picture changes.
    private func answer(_ memory: ChessMemory, _ board: ChessBoard, _ run: HandsRun) async throws -> Answer {
        // A puzzle answers at once, and a computer that thinks takes its time.
        let patience = run.paged?.opponent == .nobody ? HandsLimits.answerToPuzzle : HandsLimits.answerToMove
        var end = clock.now.addingTimeInterval(patience), isThere = false, isRead = true, last: ChessMemory.Look?
        // Only while nothing but his own move is there somebody may be thinking. What he cannot read may be the answer; or it passes.
        func unread() {
            if isThere, isRead { end = min(end, clock.now.addingTimeInterval(patience)) }
            isRead = false
        }
        while clock.now < end, run.added.count == run.known {
            try checkpoint(run)
            // A man on his way, or a tick that the page puts on a square, is on no board that he knows: that passes.
            let picture = await look(board.area, run)
            if run.paged?.isOver == true { return .solved }
            if let picture, picture != last {
                last = picture
                switch memory.follow(picture) {
                case (let now, 2)?: return .move(now)
                case (let now, 1)?:
                    (isThere, isRead, end) = (true, true, clock.now.addingTimeInterval(board.opponent == .computer ? HandsLimits.answerOfComputer : patience))
                    if let ending = now.ending { return .none(draw: ending == .draw) }
                case (_, 0)? where isThere: return .back
                case nil: unread()
                default: isRead = true
                }
            } else if picture == nil {
                last = nil
                unread()
            }
            try await pause(HandsLimits.boardPoll)
        }
        return .silence(why: !isRead ? "then there was a board that could not be read" : isThere ? "no answer has come to the last one" : "the last one did not show")
    }

    /// Two presses, each through the gate like any other: on the man, and on where it goes. A third says what a pawn becomes.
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
        // A page may ask what the pawn becomes, or make a queen of it by itself. Where he does not know the board a model has to look.
        if listed == nil, let choice = board.choice(for: move), let memory = chessMemory, memory.position.men == board.men {
            var isThere = false
            try await until(HandsLimits.moveShows) {
                if let picture = await self.look(board.area, run) { isThere = (memory.follow(picture)?.plies ?? 0) > 0 }
                return isThere
            }
            if !isThere {
                try checkpoint(run)
                let did = try await perform(HandsCall(tool: call.tool, action: .click(at: choice.middle, button: .left, count: 1, modifiers: []), say: "", label: "chess_move, \(move.text)"), run)
                if did.failed { return did }
            }
        }
        run.played = board
        return Did(line: "chess_move: pressed \(move.from) and then \(move.to); look whether the man has moved", wantShot: true, changed: true, action: last?.action, endsStep: true)
    }
}

extension CGRect { var middle: CGPoint { CGPoint(x: midX, y: midY) } }
