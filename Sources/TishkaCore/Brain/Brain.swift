import Foundation

/// The chat with Tishka: a message in, a reply out to the island.
///
/// A message is a command his hands do at once, or a question for the model. The model may use
/// his hands (five rounds at most, one tool at a time), and whatever happens the turn ends: the
/// island is told, `isBusy` clears, `onEnd` runs once.
@MainActor
public final class Brain: ChatPort {
    /// His hands, where the Mac side has them. Without them he only talks.
    public var hands: (any HandsPort)?
    /// What the Mac is up to, for the "right now" note.
    public var ambientMood: @MainActor () -> AmbientMood = { .idle }
    /// A turn is running. One that was told to stop no longer counts, though it may still be
    /// unwinding: `send` takes the next message.
    public var isBusy: Bool { task.map { !$0.isCancelled } ?? false }

    /// A longer message is cut: it is a question, not a document.
    static let longestMessage = 4000
    /// Five rounds may use a tool; the sixth must be words.
    static let rounds = 6
    /// Of what one reply asks for no more than this is done. It is told to ask for one thing at a time.
    static let callsAtOnce = 5

    private let llm: any LLMClient
    /// Where the turn shows. Tests put a recorder here.
    var surface: ChatSurface
    var soulFile = Paths.soul
    var meFile = Paths.me
    var clock: @MainActor () -> Date = { Date() }
    private(set) var memory = ChatMemory()
    /// The latest turn, until it has ended.
    private var task: Task<Void, Never>?
    /// How many there were: tells a turn whether it is still the latest.
    private var turns = 0
    private var handsAtWork = false
    /// The model declined the last message it was asked.
    private var declined = false

    public init(llm: any LLMClient, island: Island) {
        self.llm = llm
        surface = ChatSurface(island)
    }

    /// `onEnd` runs once for every call, after `send` has returned: also when the message is
    /// empty or a turn is already running (then it is an interjection, or nothing happens but a short notice).
    /// A message sent right after `cancel()` is taken and shown at once, and answered when the stopped turn has unwound.
    public func send(_ text: String, onText: (@MainActor (String) -> Void)?, onEnd: (@MainActor () -> Void)?) {
        let words = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Brain.longestMessage))
        guard !words.isEmpty, !isBusy else {
            if !words.isEmpty, !interject(words) {
                surface.notice(tr("Still thinking about the last one.", "Ещё думаю над прошлым."))
            }
            Task { onEnd?() }
            return
        }
        // A turn is still here only if it was told to stop. The island goes to this one now, his hands and
        // the memory when the other has unwound: two at once would mix there.
        let stopped = task
        if stopped != nil { surface.ended(true) }
        surface.heard(words)
        surface.began()
        turns += 1
        let turn = turns
        let reply = Reply({ [self] piece in
            guard turns == turn else { return }   // too late: another reply stands there now
            surface.append(piece)
            onText?(piece)
        }, silently: { [self] in if turns == turn { surface.append($0) } }, aloud: { onText?($0.isEmpty ? $0 : $0 + "\n") })
        task = Task {
            await stopped?.value
            // Stopped while it waited, it does nothing about what was asked: not even a command of his hands.
            if !Task.isCancelled { await self.answer(words, reply) }
            if self.turns == turn {
                self.surface.ended(Task.isCancelled || reply.stopped)
                self.task = nil
            }
            onEnd?()
        }
    }

    @discardableResult public func interject(_ text: String) -> Bool {
        guard isBusy else { return false }
        if Brain.isStop(text) {
            cancel()
            return true
        }
        guard handsAtWork, hands?.hear(text) == true else { return false }
        surface.heard(text)
        return true
    }

    public func cancel() {
        guard let task else { return }
        task.cancel()
        // His hands do not watch the task: they are told themselves.
        if handsAtWork { hands?.stop() }
    }

    /// Whether a message is nothing but "stop", in one of its forms. While he is busy it is meant for him.
    public nonisolated static func isStop(_ text: String) -> Bool {
        let words = NoiseFilter.words(text).filter { !VoiceAnswer.beside.contains($0) }
        if words.count <= 2, let first = words.first, stops.contains(first) { return true }
        return words.contains(where: stops.contains) && words.allSatisfy { stops.contains($0) || around.contains($0) }
    }
    /// What people say around it when they mean it: "no, stop!", "ok, stop it now", "всё, хватит". Not "не хватит", and not "don't".
    private nonisolated static let around: Set<String> = ["no", "nope", "ok", "okay", "wait", "now", "it", "that", "thats", "right", "there",
                                                          "нет", "ну", "да", "так", "всё", "все", "это", "сейчас", "подожди", "погоди"]
    private nonisolated static let stops: Set<String> = ["stop", "cancel", "abort", "enough", "стоп", "стой", "стойте", "хватит", "отмена", "довольно",
                                             "прекрати", "прекратите", "перестань", "перестаньте", "остановись", "остановитесь"]

    // MARK: A turn

    private func answer(_ words: String, _ reply: Reply) async {
        if let early, case let said = NoiseFilter.words(words), early.words != said {
            dropEarly("asked after \(early.words.count) words of \(said.count), \(zip(early.words, said).prefix { $0 == $1 }.count) of them the same")
        }
        defer { dropEarly("not needed") }
        let start = clock()
        func since() -> Int { Int((clock().timeIntervalSince(start) * 1000).rounded()) }
        if let hands {
            handsAtWork = true
            let answer = await hands.instant(words)
            handsAtWork = false
            Log.info("chat: \(answer == nil ? "no command" : "a command"), known after \(since()) ms")
            if let answer {
                if answer.isSeen {
                    surface.append(answer.text)
                    reply.aloud("")
                } else { reply.say(answer.text) }
                memory.rememberCommand(words, answer)
                return
            }
        }
        guard let (llm, abilities, turn) = await prepare(words) else { return }
        if let problem = abilities.problem {
            reply.tell(problem)
            return
        }
        /// Keeps a turn that did not come to its end. Once his hands have acted every such turn is
        /// kept (of a declined one only that): forgotten, he would deny it and do it twice.
        func keep(unsaid: String = "(something broke before I could answer)") {
            memory.remember(user: turn.user, words: words, said: reply.said.isEmpty ? unsaid : reply.said, lines: turn.lines)
        }
        do {
            if let hands, !turn.tools.isEmpty, abilities.provider != .local, case let sure = ChessRequest(words, sure: true).map({ $0 == .show }), case let chess = sure == nil ? await hands.chess(words) : sure,
               case let shows = chess == true || chess == nil && InstantCommand.isForShowing(words, me: turn.me), shows || chess != nil ? true : await isForHands(words, me: turn.me, hands) {
                Log.info("chat: straight to his hands after \(since()) ms")
                if let next = try await straight(to: hands, shows: shows, turn, llm, reply) { await answer(next, reply) }
                return
            }
            try await converse(turn, llm, reply)
            declined = false
            memory.remember(user: turn.user, words: words, said: reply.said, lines: turn.lines)
        } catch is Refused {
            reply.tell(tr("I'd rather not get into that one.", "На это я лучше не буду отвечать."))
            // Nothing that was said is kept: a declined request that stays in the history gets the next
            // ones declined too. After two in a row one may be in there all the same (it failed or was
            // stopped before anybody declined it, or another model took it): he starts afresh.
            if declined { memory.startAfresh() }
            declined = true
            if !turn.steps.isEmpty { memory.rememberDeeds(["hands. Steps that ran: \(turn.steps.joined(separator: ", "))"]) }
        } catch let stop where stop is CancellationError || stop is Halted {
            reply.stopped = true
            if stop is Halted { reply.tell(tr("OK, I stopped.", "Хорошо, остановился.")) }
            if !turn.lines.isEmpty || !reply.said.isEmpty { keep(unsaid: "(stopped before answering)") }
        } catch {
            let known = error as? LLMError
            if known == nil { Log.error("chat failed: \(type(of: error))") }
            reply.tell(known?.message ?? tr("Something went wrong. The log has the details.", "Что-то пошло не так. Подробности в журнале."))
            // The user's words are kept, so "try again" means something; the error sentence is
            // the app's, not his, and is not. After a request that was too long he starts afresh:
            // a history that does not fit would fail every message after this one too.
            let tooLong = known?.kind == .tooLong
            if tooLong { memory.startAfresh() }
            if !tooLong || !turn.lines.isEmpty { keep() }
        }
    }

    // MARK: Before it is all said

    /// What the chat's model was asked in a pause that may have been the end of the sentence.
    private struct Early {
        let words: [String], asked: Date, request: LLMRequest
        let pieces: AsyncStream<String>, reply: Task<LLMReply, any Error>
    }
    private var early: Early?
    /// Older than this an answer speaks of another moment.
    private static let earlySeconds: TimeInterval = 5

    /// They have paused after these words. Whatever model will get them if that was all is asked already. Nothing shows and
    /// nothing is done until the sentence is over, and if it went on the answer is dropped.
    public func early(_ text: String) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isBusy, !words.isEmpty, words.count <= Brain.longestMessage, !InstantCommand.isCommand(words) || InstantCommand.isForHands(words),
              ChessRequest(words, sure: true) == nil else { return }
        let turn = turns
        Task {
            guard let (llm, abilities, next) = await prepare(words), abilities.problem == nil, abilities.provider.takesEarly else { return }
            if !next.tools.isEmpty, InstantCommand.isForShowing(words, me: next.me) { return }   // his hands ask that in another way
            if !next.tools.isEmpty, await hands?.chess(words) != nil { return }   // a move at the board in front of them needs no chat
            let own = if let hands, !next.tools.isEmpty { await isForHands(words, me: next.me, hands) } else { false }
            guard turns == turn, !isBusy else { return }   // it is over already
            if own { return await hands?.early(words, before: lately) ?? () }
            guard !InstantCommand.isCommand(words) else { return }
            let request = request(next, memory.history + [.user(next.user)], round: 1), (pieces, feed) = AsyncStream<String>.makeStream()
            dropEarly("the sentence went on")
            Log.info("chat: early question asked")
            early = Early(words: NoiseFilter.words(words), asked: clock(), request: request, pieces: pieces, reply: Task {
                defer { feed.finish() }
                return try await llm.complete(request) { feed.yield($0) }
            })
        }
    }

    /// That answer, if it is one to this message, and what it was asked after is still what was said before.
    private func takeEarly(_ turn: Turn, _ request: LLMRequest) -> Early? {
        guard let early else { return nil }
        var same = early.request
        same.messages = request.messages
        guard early.words == NoiseFilter.words(turn.words), same == request, early.request.messages.dropLast() == request.messages.dropLast(),
              0..<Brain.earlySeconds ~= clock().timeIntervalSince(early.asked) else {
            dropEarly(same == request ? "too old, or something was said since" : "he would be told something else now")
            return nil
        }
        self.early = nil
        Log.info("chat: early question used")
        return early
    }

    private func dropEarly(_ why: String) {
        guard let early else { return }
        self.early = nil
        early.reply.cancel()
        Log.info("chat: early question dropped, \(why)")
    }

    /// One provider, with its model and address, for the whole turn, and what it is told.
    private func prepare(_ words: String) async -> (any LLMClient, LLMCapabilities, Turn)? {
        let llm = await (self.llm as? LLMRouter)?.current() ?? self.llm
        let abilities = await llm.capabilities()
        guard !Task.isCancelled else { return nil }
        let tools = hands != nil && abilities.tools && abilities.images ? ChatTools.all : []
        let files = await Persona.files(soul: soulFile, me: meFile)
        let now = NowNote.text(at: clock(), mood: ambientMood(), sessions: surface.recent())
        return (llm, abilities, Turn(words: words, now: now, system: Persona.text(hands: !tools.isEmpty, soul: files.soul, me: files.me), me: files.me,
                                     tools: tools, streams: abilities.streams))
    }

    private func request(_ turn: Turn, _ messages: [LLMMessage], round: Int) -> LLMRequest {
        var request = LLMRequest(tier: .fast, system: turn.system, messages: messages, tools: turn.report == nil ? turn.tools : [], maxTokens: 4000)
        request.toolChoice = round < Brain.rounds ? .auto : .none
        request.oneToolAtATime = true
        request.cacheSystem = true
        return request
    }

    /// Whatever is not beyond doubt is for the chat's model to tell.
    private func isForHands(_ words: String, me: String, _ hands: any HandsPort) async -> Bool {
        if InstantCommand.isForChat(words, me: me) { return false }
        if InstantCommand.isForHands(words) { return true }
        return await hands.opens(words)
    }

    /// What is for his hands beyond doubt goes to them as it was said, and what they say in the end is the answer. The chat's
    /// model would only pass on both, and the user would wait for it twice.
    /// - Parameter shows: he is to show it, and not to do it.
    /// - Returns: what the user said beside a no that ended it. Nobody has answered that.
    private func straight(to hands: any HandsPort, shows: Bool, _ turn: Turn, _ llm: any LLMClient, _ reply: Reply) async throws -> String? {
        handsAtWork = true
        var heard: String?   // the words beside the last ring
        let ran = await ChatTools.run(LLMToolCall(id: "", name: (shows ? ChatTools.showOnScreen : ChatTools.useComputer).name, arguments: ["task": .string(turn.words)]),
                                      asked: turn.words, before: lately, with: hands, saying: { heard = $0; reply.aloud($0) })
        handsAtWork = false
        turn.lines.append(ran.line)
        turn.steps += ran.steps
        if ran.halted { throw Halted() }
        try Task.checkCancellation()
        if ran.outcome?.state == .refused { throw Refused() }
        declined = false
        let next = ran.outcome.flatMap { $0.unheard ? $0.added.last : nil }
        if let error = ran.error { reply.tell(error) } else if next == nil {
            if let outcome = ran.outcome, outcome.added.isEmpty, let last = outcome.notes.last {
                if last == heard { reply.write(last) } else { try await answer(with: last, turn, llm, reply) }
            } else {
                if case .text(let report)? = ran.result.parts.first { turn.report = report }   // what was said meanwhile may have been meant for him, and not for his hands
                try await converse(turn, llm, reply)
            }
        }
        memory.remember(user: turn.user, words: turn.words, said: ran.error != nil ? "(that failed)" : next != nil ? "(stopped)" : reply.said, lines: turn.lines)
        return next
    }

    /// What was said last, for a task in the user's own words: "in Spanish, please" means nothing without it.
    private var lately: String { String(memory.lately.joined(separator: "\n").suffix(6000)) }

    /// What his hands said last is the answer.
    private func answer(with last: String, _ turn: Turn, _ llm: any LLMClient, _ reply: Reply) async throws {
        reply.say(try await isDoubtful(last, turn, llm) ? ClaimsCheck.doubt(last, steps: turn.steps) : last, after: " ")
    }

    /// Whether he says he has done what he has not. What streams is on the screen before anybody could look.
    private func isDoubtful(_ last: String, _ turn: Turn, _ llm: any LLMClient) async throws -> Bool {
        guard !turn.streams else { return false }
        let doubtful = await ClaimsCheck.unsupported(last, record: turn.lines, earlier: memory.ran, asked: turn.words, around: turn.now, llm: llm)
        try Task.checkCancellation()
        return doubtful
    }

    /// The rounds of one turn: ask, run what the model asks for, ask again.
    private func converse(_ turn: Turn, _ llm: any LLMClient, _ reply: Reply) async throws {
        var messages = memory.history + [.user(turn.user + (turn.report.map(ChatTools.done) ?? ""))]
        var failed = ""   // the latest tool's error, if it failed
        var unsaid = ""   // the newest words written beside a later tool call
        var looked = false
        for round in 1...Brain.rounds {
            var request = request(turn, messages, round: round)
            let early = round == 1 && turn.report == nil ? takeEarly(turn, request) : nil
            // What it was asked is what its answer goes on from.
            if let early { (messages, request.messages) = (early.request.messages, early.request.messages) }
            func ask(_ early: Early? = nil) async throws -> LLMReply {
                turn.streams ? try await streamed(request, llm, reply, early) : try await llm.complete(request)
            }
            let answer: LLMReply, asked = clock()
            do {
                answer = try await ask(early)
            } catch let error as LLMError where error.provider == .local && error.status == 400 && round == 1 && !memory.history.isEmpty {
                // Most likely the conversation does not fit its context. Not every server says so in a form to go by
                // (LM Studio has words for it, and changes them), so he asks again without it: an answer is the proof.
                var afresh = memory
                afresh.startAfresh()
                messages = afresh.history + [.user(turn.user)]
                request.messages = messages
                answer = try await ask()
                memory = afresh
            }
            try Task.checkCancellation()
            if answer.stop == .refusal { throw Refused() }
            // Its tools' shape was never met. Asking again can help: the hands' next step does, here the user decides.
            if answer.stop == .misshapen { throw LLMError.misshapen(.claude) }
            Log.info("chat: round \(round) took \(Int((clock().timeIntervalSince(asked) * 1000).rounded())) ms")
            let calls = round < Brain.rounds && answer.stop == .toolUse ? answer.turn.toolCalls : []
            let text = answer.text.trimmingCharacters(in: .whitespacesAndNewlines)

            if !turn.streams {
                if !calls.isEmpty {
                    // Words before the first tool are a plan, and are shown as they are: nothing
                    // has run that they could misreport. Later ones wait, in case no answer follows.
                    if round == 1 { reply.say(text) } else if !text.isEmpty { unsaid = text }
                } else if case let last = text.isEmpty ? unsaid : text, !last.isEmpty {
                    reply.say(try await !isDoubtful(last, turn, llm) ? last : failed.isEmpty ? ClaimsCheck.doubt(last, steps: turn.steps) : Brain.couldNotFinish(failed),
                              after: " ")
                }
            }
            guard !calls.isEmpty, let hands else {
                if reply.said.isEmpty {
                    reply.say(!failed.isEmpty ? Brain.couldNotFinish(failed)
                        : !turn.steps.isEmpty ? tr("What I did: \(turn.steps.suffix(5).joined(separator: ", ")).",
                                                   "Что я сделал: \(turn.steps.suffix(5).joined(separator: ", ")).")
                        : tr("I don't have an answer for that one.", "На это у меня нет ответа."))
                }
                return
            }

            var results: [LLMToolResult] = []
            for call in calls {
                // Some models ask for several at once however they are told: a stop ends them all.
                try Task.checkCancellation()
                guard results.count < Brain.callsAtOnce else { results.append(ChatTools.tooMany(call)); continue }
                handsAtWork = true
                let ran = await ChatTools.run(call, asked: turn.words, before: ChatTools.isAll(call, of: turn.words) ? lately : "", with: hands, saying: reply.aloud)
                handsAtWork = false
                results.append(ran.result)
                // It is the model that wants a picture of the screen, whatever the user has said: they are told, once a turn.
                if call.name == ChatTools.lookAtScreen.name, ran.error == nil, !looked {
                    looked = true
                    reply.tell(tr("Looking at the screen…", "Смотрю на экран…") + "\n")
                }
                turn.lines.append(ran.line)
                turn.steps += ran.steps
                failed = ran.error ?? ""
                // Not only this task: neither the next call nor another one the model would make now.
                if ran.halted { throw Halted() }
                // The model would only say once more how it ended, and the user would wait for that as long as for a step.
                // However it has put the task, his hands had the user's own words beside it and were told to answer all of them:
                // only of the coding agents and of what stands in `me.md` they know nothing.
                if calls.count == 1, call.name == ChatTools.useComputer.name, let outcome = ran.outcome, outcome.state == .done {
                    let last = outcome.notes.last
                    let why = !outcome.added.isEmpty ? "the user spoke meanwhile" : last == nil ? "his hands said nothing"
                        : !ChatTools.isAll(call, of: turn.words) && InstantCommand.isForChat(turn.words, me: turn.me) ? "a question, or what only the chat knows" : nil
                    if why == nil, let last { return try await self.answer(with: last, turn, llm, reply) }
                    Log.info("chat: his hands are done, and the model is asked once more: \(why ?? "")")
                }
            }
            try Task.checkCancellation()
            messages += [.assistant(answer.turn), .toolResults(results)]
        }
    }

    /// Asks with the text shown as it arrives, in order, on the main actor.
    /// - Parameter early: the same question, asked before. What has come of its answer shows at once.
    private func streamed(_ request: LLMRequest, _ llm: any LLMClient, _ reply: Reply, _ early: Early? = nil) async throws -> LLMReply {
        let (mine, feed) = AsyncStream<String>.makeStream(), pieces = early?.pieces ?? mine
        let showing = Task {
            var first = true
            for await piece in pieces {
                // Between rounds: a space, and only once there is something to put it before.
                if first { reply.say(piece, after: " ") } else { reply.say(piece) }
                first = false
            }
        }
        let outcome: Result<LLMReply, Error>
        do {
            if let early {
                outcome = .success(try await withTaskCancellationHandler { try await early.reply.value } onCancel: { early.reply.cancel() })
            } else { outcome = .success(try await llm.complete(request) { feed.yield($0) }) }
        } catch {
            outcome = .failure(error)
        }
        // Everything that arrived is on screen before the turn goes on (or ends).
        feed.finish()
        await showing.value
        return try outcome.get()
    }

    private static func couldNotFinish(_ error: String) -> String {
        tr("I couldn't finish that. \(error)", "Не получилось довести до конца. \(error)")
    }

    private struct Refused: Error {}
    private struct Halted: Error {}
}

/// One turn's bookkeeping, shared by the loop and by whatever ends it.
@MainActor
private final class Turn {
    let words: String
    let now: String
    /// The user's turn as the model reads it: the note, then the words.
    let user: String
    let system: String
    /// What the user wrote about themselves.
    let me: String
    let tools: [LLMTool]
    let streams: Bool
    /// What ran this turn, for the record.
    var lines: [String] = []
    /// What his hands did this turn.
    var steps: [String] = []
    /// What they say of it, where the chat's model is asked only after them.
    var report: String?

    init(words: String, now: String, system: String, me: String, tools: [LLMTool], streams: Bool) {
        self.words = words; self.now = now; self.system = system; self.me = me; self.tools = tools; self.streams = streams
        user = "<now>\n\(now)\n</now>\n\n\(words)"
    }
}

/// What has been shown of a reply.
@MainActor
private final class Reply {
    /// His own words so far: what is remembered as what he said.
    private(set) var said = ""
    /// The user has cut it short.
    var stopped = false
    private var shown = ""
    private let show: @MainActor (String) -> Void
    private let silently: @MainActor (String) -> Void
    /// Only for the ear: it stands elsewhere on the screen already.
    let aloud: @MainActor (String) -> Void

    init(_ show: @escaping @MainActor (String) -> Void, silently: @escaping @MainActor (String) -> Void, aloud: @escaping @MainActor (String) -> Void) {
        self.show = show; self.silently = silently; self.aloud = aloud
    }

    /// His words, which have been heard already.
    func write(_ sentence: String) {
        said += sentence
        shown += sentence
        silently(sentence)
    }

    /// His words. `after`: put this before them unless they start the reply or follow white space.
    func say(_ piece: String, after separator: String = "") {
        // A reply starts at its first word: white space alone would be an empty bubble.
        let piece = shown.isEmpty ? String(piece.drop(while: \.isWhitespace)) : piece
        guard !piece.isEmpty else { return }
        // Apart: the app's words may stand between his.
        func add(to text: inout String) -> String {
            let added = text.last?.isWhitespace == false && piece.first?.isWhitespace == false ? separator + piece : piece
            text += added
            return added
        }
        _ = add(to: &said)
        show(add(to: &shown))
    }

    /// The app's words (a failure, a refusal): shown on a line of their own, not remembered as his.
    func tell(_ sentence: String) {
        let piece = shown.isEmpty ? sentence : "\n" + sentence
        shown += piece
        show(piece)
    }
}

/// Where the chat shows: the island. Closures, so a test can watch a turn without one.
struct ChatSurface {
    var heard: @MainActor (String) -> Void
    var began: @MainActor () -> Void
    var append: @MainActor (String) -> Void
    /// True: the user has cut the reply short.
    var ended: @MainActor (Bool) -> Void
    var notice: @MainActor (String) -> Void
    var recent: @MainActor () -> [SessionActivity]
}

extension ChatSurface {
    @MainActor init(_ island: Island) {
        self.init(heard: { island.chatHeard($0) }, began: { island.chatReplyBegan() },
                  append: { island.chatReply(appending: $0) }, ended: { island.chatReplyEnded(stopped: $0) },
                  notice: { island.chatNotice($0) }, recent: { island.recentActivity() })
    }
}
