import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Tishka's hands without the Mac: instant commands, the task loop, the gate and its questions.
/// The Mac side hands it a desktop to act on and the island to report to; tests hand it fakes and
/// run whole tasks.
///
/// One task at a time. Everything the model returns is validated, and every action passes the
/// gate, before anything happens.
@MainActor public final class HandsEngine {
    let llm: any LLMClient
    let desktop: any HandsDesktop
    let mac: any MacSystem
    let clock: any HandsClock
    let home: String
    let pauses: HandsPauses
    let work: @MainActor (WorkStatus?) -> Void
    let post: @MainActor (IslandEvent) -> Void
    let questions = HandsQuestions()
    var run: HandsRun?
    /// Why nobody is at the Mac right now.
    private var absences: Set<Absence> = []
    /// He was told to stop since the last task was asked for, whatever he was at: the task, or a question of a Mac command.
    var stopped = false
    /// A sentence of commands that he could not finish by their names. The model that is asked next goes on from there.
    private var half: HandsRun?
    /// What the model was asked while the user was still talking.
    var early: HandsEarly?
    /// The last look taken for that, and all before it. One that was dropped may still be going on.
    var looking: Task<Void, Never>?

    /// Music transport for "pause the music": takes "play", "pause", "next" or "previous" and
    /// returns the name of the track that is on afterwards, nil when nothing is playing.
    /// Not set: he says he cannot control music yet.
    public var musicControl: (@MainActor (String, MusicPlayer?) async -> String?)?

    /// The board he was last asked about.
    var chessMemory: ChessMemory?

    /// A chess engine: takes what `ChessBoard.script` says and returns the line of its answer. Throws `HandsError`. nil: there is none.
    public var chessEngine: (@Sendable (String) async throws -> String)?

    /// - Parameters:
    ///   - work: what he is doing right now, for the island's working view; nil when a task is over.
    ///   - post: everything else the island shows: status lines, questions, the permission checklist, how it ended.
    ///   - home: the user's home folder, for "open Downloads" and for judging paths.
    public init(llm: any LLMClient, desktop: any HandsDesktop, mac: any MacSystem,
                work: @escaping @MainActor (WorkStatus?) -> Void, post: @escaping @MainActor (IslandEvent) -> Void,
                clock: any HandsClock = SystemHandsClock(), home: String = NSHomeDirectory(), pauses: HandsPauses = HandsPauses()) {
        self.llm = llm; self.desktop = desktop; self.mac = mac; self.work = work; self.post = post
        self.clock = clock; self.home = home; self.pauses = pauses
    }

    /// A task is running.
    public var isBusy: Bool { run != nil }

    /// Things done at once, without a model, in the user's own words. Returns what to answer him, or nil
    /// when `text` is not one of them (or names something only a model can work out). The island hears
    /// nothing of it but a question or a permission it takes.
    public func instant(_ text: String) async -> HandsReply? {
        half = nil
        if let command = MacCommand.match(text) { return await runMac(command, own: true).reply }
        guard let commands = InstantCommand.steps(text), let steps = await resolve(commands) else { return nil }
        if let obstacle { return HandsReply(obstacle) }
        var run: HandsRun?
        let outcome = await lifecycle(text.trimmingCharacters(in: .whitespacesAndNewlines), asked: text, own: true) {
            run = $0
            return try await self.instantly(steps, $0)
        }
        // A model that sees the screen may know what is meant.
        if outcome.lost, await hands().hasHands {
            half = run
            return nil
        }
        return HandsReply(outcome.error ?? outcome.notes.last ?? tr("Done.", "Готово."), isSeen: outcome.state == .done && !outcome.actions.isEmpty)
    }

    /// Whether a sentence begins with opening something that is called just that on this Mac. Then it is for his hands,
    /// whatever comes after.
    public func opens(_ text: String) async -> Bool {
        guard let first = InstantCommand.opening(text) else { return false }
        return await resolve(first, byName: true) != nil
    }

    /// Whether it asks for a move at the chessboard that is in front of them, in whatever words: to be shown (true) or made.
    /// There "next move?" and "solve it" can mean nothing else.
    public func chess(_ text: String) async -> Bool? {
        guard run == nil else { return nil }   // the numbers of a task's list are not to change under it
        guard let request = ChessRequest(text) ?? ChessRequest(atBoard: text) else {
            if ChessRequest.isAbout(text) { Log.info("hands: chess: the chat gets it: more than a move is asked for") }
            return nil
        }
        guard let front = desktop.frontApp(), await isAtBoard(front) else {
            Log.info("hands: chess: the chat gets it: no tab with a board is in front")
            return nil
        }
        return request == .show
    }

    /// Do something on the Mac, step by step, with a model that sees the screen. Never throws:
    /// whatever happens comes back as the outcome, and the island has been told already.
    /// - Parameters:
    ///   - asked: the user's own words. The task is a model's, and a model reads what others wrote.
    ///   - before: what was said last in the chat, when the task is the user's words too and may speak of it.
    public func run(task: String, asked: String, before: String = "") async -> HandsOutcome {
        await run(task, asked: asked, before: before, saying: nil)
    }

    /// Shows the user where something is, or the way to it: a ring round one control at a time, and he waits until they
    /// have pressed it. He presses nothing himself. It ends like a task does.
    /// - Parameter saying: gets the words beside each ring as it comes up, to read them aloud.
    public func show(task: String, asked: String, saying: @escaping @MainActor (String) -> Void = { _ in }) async -> HandsOutcome {
        await run(task, asked: asked, saying: saying)
    }

    private func run(_ task: String, asked: String, before: String = "", saying: (@MainActor (String) -> Void)?) async -> HandsOutcome {
        stopped = false
        var outcome = await attempt(task, asked: asked, before: before, saying: saying)
        outcome.halted = stopped
        return outcome
    }

    /// Something the user says while he works. It counts from now on: what the model is thinking out, what he asks and what
    /// is left to do of the last reply were thought out without it, and are dropped.
    /// - Returns: false when no model is at a task, so that it was not for his hands.
    public func hear(_ words: String) -> Bool {
        let words = words.oneLine.clipped(HandsLimits.addedCharacters)
        guard let run, !run.own, !run.instant, run.stop == nil, !words.isEmpty else { return false }
        run.added.append(words)
        run.cut?(false)
        questions.takeBack()
        if run.showing { run.deadline = clock.now.addingTimeInterval(HandsLimits.taskSeconds) }
        // Before the first step it would take the place of the card with the permissions he waits for.
        if run.step > 0 { status(tr("Got it", "Понял")) }
        return true
    }

    private func attempt(_ task: String, asked: String, before: String, saying: (@MainActor (String) -> Void)?) async -> HandsOutcome {
        let task = String(task.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
        if let obstacle { return HandsOutcome(state: .failed, error: obstacle) }
        guard !task.isEmpty else {
            return HandsOutcome(state: .failed, error: tr("Tell me what to do on your Mac.", "Скажите, что сделать на вашем Mac."))
        }
        // "Show me how to lock the screen" locks nothing.
        if let saying { return await lifecycle(task, asked: asked, own: false, saying: saying, model) }
        if let command = MacCommand.match(task) {
            let (reply, ok) = await runMac(command, own: false)
            return ok ? HandsOutcome(state: .done, notes: [reply.text]) : HandsOutcome(state: .failed, error: reply.text)
        }
        let half = half?.asked == asked ? half : nil
        self.half = nil
        return await lifecycle(task, asked: asked, own: false) { run in
            run.before = before
            var steps: [InstantStep]?, whole = false
            if half == nil, let commands = InstantCommand.steps(task) { steps = await self.resolve(commands); whole = steps != nil }
            // "Open Pages and center the text" only reads like commands, and Pages is there all the same.
            if half == nil, steps == nil, let commands = InstantCommand.opening(task) { steps = await self.resolve(commands, byName: true) }
            // What is done of it already is not done twice.
            if let half { (run.history, run.acted) = (half.history, half.acted) } else if let steps {
                let can = await self.choose(run)
                run.instant = whole
                if whole {
                    do { return try await self.instantly(steps, run) } catch let error where !run.lost || !can.hasHands { throw error } catch {}
                } else if can.hasHands {   // what it begins with is open before a model has read the rest
                    try await self.setup(run, needScreen: true)
                    do { _ = try await self.instantly(steps, run, goesOn: true) } catch is HandsError {}
                }
                (run.instant, run.lost, run.goesNoFurther) = (false, false, false)
            }
            return try await self.model(run)   // where the rest is not what it is called, it takes somebody who sees it
        }
    }

    /// The screen right now, as a JPEG. Without the permission it is asked for, and the error says so.
    public func screenshot() async throws -> Data {
        guard desktop.permissions().screen else { throw cannotSee() }
        return try await capture(nil).jpeg
    }

    /// Stop at once: the request to the model, a wait, a held key and a pending question all end here.
    /// - Parameter away: nobody is at the Mac any more (the screen locked or went dark), so it was not his choice.
    public func stop(away: Bool = false) {
        stopped = true
        forgetEarly("stopped")
        if let run { halt(run, away ? .away : .user) } else { questions.cancel() }
    }

    /// The screen locked or went dark, the Mac sleeps, another user is on; or that is over. Until all of it is, no task
    /// begins, whoever asks for one.
    public func absence(_ why: Absence, _ away: Bool) {
        guard away else { return _ = absences.remove(why) }
        absences.insert(why)
        stop(away: true)
    }

    /// The user's answer to a question. false: that question is not waiting any more.
    @discardableResult public func answer(_ id: String, approved: Bool) -> Bool {
        questions.resolve(id, approved)
    }

    // MARK: - One task from start to end

    /// Runs `body` as the one task in progress. The first thing the island hears is "Getting
    /// ready", the last is that the work is over, on every way out.
    private func lifecycle(_ task: String, asked: String, own: Bool, saying: (@MainActor (String) -> Void)? = nil,
                           _ body: @escaping @MainActor (HandsRun) async throws -> HandsOutcome) async -> HandsOutcome {
        let begun = clock.now
        let run = HandsRun(task: task, asked: asked, own: own, saying: saying, deadline: begun.addingTimeInterval(HandsLimits.taskSeconds), llm: llm)
        run.began = begun
        self.run = run
        doing(tr("Getting ready", "Готовлюсь"), run)
        // Its own task, so that Stop can cancel whatever it is waiting for. Once it is over, so is everything about it.
        let job = Task {
            // Two looks at once would mix up the numbers of the elements. One at another sentence is cut short.
            if let early = self.early, early.words != NoiseFilter.words(task) { self.forgetEarly("the sentence went on") }
            await self.looking?.value
            var outcome = await self.outcome(of: run, body)
            self.forgetEarly("it took no model")
            (outcome.added, outcome.lost, outcome.unheard) = (run.added, run.lost, run.unheard)
            self.desktop.end()
            self.run = nil
            if !own {
                self.work(nil)
                self.announce(outcome, run)
            }
            return outcome
        }
        run.job = job
        let timer = Task { [clock] in
            // It can move. Slept through once it is over, whatever the clock says by then: it may have been set back.
            var slept: Date?
            while !Task.isCancelled, slept != run.deadline {
                slept = run.deadline
                try? await clock.sleep(until: run.deadline)
            }
            if !Task.isCancelled { self.halt(run, .time) }
        }
        let outcome = await withTaskCancellationHandler { await job.value } onCancel: {
            Task { @MainActor in self.halt(run, .user) }
        }
        timer.cancel()
        Log.info("hands: \(own ? "command" : "task") \(outcome.state.rawValue) in \(milliseconds(since: begun)) ms, \(run.step) steps")
        return outcome
    }

    private func outcome(of run: HandsRun, _ body: @MainActor (HandsRun) async throws -> HandsOutcome) async -> HandsOutcome {
        do {
            try checkpoint(run)   // the island may have stopped it from inside the very first event
            return try await body(run)
        } catch {
            if run.stop == nil, error is CancellationError || Task.isCancelled { run.stop = .user }
            switch run.stop {
            case .time where run.showing:
                return ended(run, .stopped, tr("Nothing happened for 5 minutes, so I stopped.", "Пять минут ничего не происходило, поэтому я остановился."))
            case .time: return ended(run, .stopped, tr("I stopped after 5 minutes.", "Я остановился через 5 минут."))
            case .user: return ended(run, .stopped, tr("You stopped me.", "Вы меня остановили."))
            case .away: return ended(run, .stopped, tr("I stopped because the screen locked or went dark.", "Я остановился: экран заблокировался или погас."))
            case .left: return ended(run, .stopped, tr("I stopped because you went to another app.", "Я остановился: вы перешли в другое приложение."))
            case nil: break
            }
            let why = (error as? HandsError)?.message ?? (error as? LLMError)?.message
                ?? tr("Something went wrong with my hands.", "С моими руками что-то пошло не так.")
            Log.error("hands: task failed (\((error as? LLMError).map { "model: \($0.kind.rawValue)" } ?? String(describing: type(of: error))))")
            // Nothing done yet: the caller words it. Otherwise say what was done before it broke.
            guard !run.acted.isEmpty else { return HandsOutcome(state: .failed, notes: run.notes.suffix(6), app: run.app?.name, error: why) }
            let before = run.acted.suffix(5).joined(separator: ", ")
            return ended(run, .stopped, tr("\(why) Before that I did: \(before).", "\(why) До этого я успел: \(before)."))
        }
    }

    func halt(_ run: HandsRun, _ reason: HandsRun.Stop) {
        guard run.stop == nil else { return }
        run.stop = reason
        run.job?.cancel()
    }

    /// Throws when the task was stopped or has run out of time. Called before anything that acts.
    func checkpoint(_ run: HandsRun) throws {
        if run.stop == nil, clock.now >= run.deadline { run.stop = .time }
        if run.stop != nil || Task.isCancelled { throw CancellationError() }
    }

    /// Waits `seconds` from this moment, and ends early by throwing when the task is stopped.
    func pause(_ seconds: TimeInterval) async throws {
        if seconds > 0 { try await clock.sleep(until: clock.now.addingTimeInterval(seconds)) }
    }

    /// Waits until `done`, for `most` seconds at the longest: what he did shows after a few milliseconds nearly everywhere,
    /// and he goes on as soon as it does.
    // ponytail: polled, only in the moment between two things he does; Accessibility could tell by itself, app by app and attribute by attribute.
    func until(_ most: TimeInterval, _ done: @MainActor () async -> Bool) async throws {
        let end = clock.now.addingTimeInterval(most)
        // Counted as well as timed: the clock may be set back.
        for _ in 0...Int((most / HandsLimits.glance).rounded(.up)) {
            if await done() || clock.now >= end { return }
            try await pause(HandsLimits.glance)
        }
    }

    func milliseconds(since start: Date) -> Int { Int((clock.now.timeIntervalSince(start) * 1000).rounded()) }

    /// What takes a while ends with the user's next word: it was begun without it. What his hands are at, a long text or a
    /// held key, ends with whatever theirs do as well.
    func lasting<T: Sendable>(_ run: HandsRun, hands: Bool = false, _ work: @escaping @MainActor () async throws -> T) async -> Result<T, any Error> {
        let task = Task { try await work() }
        run.cut = { byHand in if hands || !byHand { task.cancel() } }
        defer { run.cut = nil }
        return await withTaskCancellationHandler { await task.result } onCancel: { task.cancel() }
    }

    /// An outcome that ends on `sentence`.
    func ended(_ run: HandsRun, _ state: HandsOutcome.State, _ sentence: String) -> HandsOutcome {
        HandsOutcome(state: state, actions: run.acted.suffix(10), notes: (run.notes + [sentence]).suffix(6), app: run.app?.name)
    }

    /// The last word on a task, for the island.
    private func announce(_ outcome: HandsOutcome, _ run: HandsRun) {
        let word: String
        switch outcome.state {
        case .done: word = tr("Done", "Готово")
        case .stopped: word = tr("Stopped", "Остановился")
        case .refused: word = tr("Declined", "Отказался")
        case .failed: word = tr("My hands didn't work", "Руки не сработали")
        }
        var event = IslandEvent(session: SessionID.hands, text: line(outcome.error ?? outcome.notes.last ?? word), project: outcome.app)
        if run.step > 0 {
            event.meta = tr("\(run.step) \(run.step == 1 ? "step" : "steps")", "\(run.step) \(L10n.plural(run.step, "шаг", "шага", "шагов"))")
        }
        if outcome.state == .done, !run.showing {
            event.mood = .done
            if run.instant { event.icon = .bolt }
        } else if outcome.state == .done || [.user, .away, .left].contains(run.stop) || ((run.instant || run.showing) && outcome.state == .stopped) {
            event.interrupted = true   // the user's own doing: nothing failed
        } else {
            event.mood = .failed
            event.turnEnded = true
        }
        post(event)
    }

    /// What he is doing right now, for the working view.
    func doing(_ what: String, _ run: HandsRun) {
        run.line = what
        if !run.own { work(WorkStatus(doing: what, task: run.task, step: run.step)) }
    }

    /// A question or a checklist that nothing else follows leaves the island without a word.
    func closeCard() { post(IslandEvent(session: SessionID.hands, interrupted: true)) }

    /// A status line while he works: on the island, and beside the drop.
    func status(_ text: String) {
        guard run?.own == false else { return }   // the reply to an instant command says it all
        post(IslandEvent(session: SessionID.hands, mood: .working, text: line(text)))
        desktop.say(line(text))
    }

    /// Text that may come from a model or from the screen, as the island shows it.
    private func line(_ text: String) -> String { text.oneLine.clipped(HandsLimits.statusCharacters) }

    /// Why nothing new can begin now.
    var obstacle: String? {
        if !absences.isEmpty {
            return tr("Your screen is locked or dark, so I'm not touching anything.", "Экран заблокирован или погас, поэтому я ничего не трогаю.")
        }
        if questions.isPending { return tr("I'm still waiting for your answer to my last question.", "Я ещё жду вашего ответа на прошлый вопрос.") }
        return run == nil ? nil
            : tr("My hands are busy with another task. Press Esc twice to stop it.", "Мои руки заняты другой задачей. Нажмите Esc дважды, чтобы остановить её.")
    }
}

/// What one task remembers while it runs.
@MainActor final class HandsRun {
    enum Stop { case user, time, away, left }

    let task: String
    /// What the user said, in their own words; and what was said last before that, where the task may speak of it.
    let asked: String
    var before = ""
    /// "Done" comes right after the action at hand; and how the screen looked before that.
    var closes = false, sight: HandsSight?
    /// What they have said since, and how much of it the model knew when it last answered.
    var added: [String] = [], known = 0
    /// The last of it came beside a no that ended the task, and no model has read it.
    var unheard = false
    /// Ends what he is at, because the user has said something or, `byHand`, done something.
    var cut: ((_ byHand: Bool) -> Void)?
    /// The user said it himself: the answer goes back to where he asked, and what he asked for in so many words needs no question.
    let own: Bool
    /// He shows the user where to press, says it here, and presses nothing.
    let saying: (@MainActor (String) -> Void)?
    var showing: Bool { saying != nil }
    /// Five minutes from the start, questions and setup included. While he shows: from the last thing the user did or said.
    var deadline: Date
    /// When it came, for the log; until he has done the first thing for it.
    var began: Date?
    /// How it looked before what he did last, when a wait follows that.
    var unwaited: HandsSight?
    /// That may have asked a server for another page.
    var turnsPage = false
    /// One provider, with its model and address, from the first step to the last.
    var llm: any LLMClient
    /// Whether its fast model may let a thing through that the rules cannot judge.
    var checks: Bool
    /// The action that is about to run copies something, and the clipboard's change count right after the last one that did.
    /// Anything else on the clipboard is the user's, a password perhaps.
    var copies = false
    var copied: Int?
    var job: Task<HandsOutcome, Never>?
    var stop: Stop?
    /// A command that takes no model to work out.
    var instant = false
    /// What he was to press or to write in is not there by that name, or there are several.
    var lost = false
    /// He is at the last step of such a command: nothing comes after it that would have to wait for it.
    var goesNoFurther = false

    /// The app the task works in. It changes only when he opens or brings forward another one.
    var app: HandsApp?
    /// The last thing he did, if it can bring another app forward: how much the user had done by then, which apps ran, and
    /// whether no step has gone by since in which he only looked.
    var push: (acts: Int, running: [HandsApp], fresh: Bool)?
    /// The app that was in front when he opened another. While it still is, the new one is only slow.
    var left: HandsApp?
    /// pt per px.
    var scale = 1.0
    /// The screenshot's size, in px: the model's coordinates live in it.
    var screen = CGSize.zero
    /// The display's size when he last looked, in pt.
    var display = CGSize.zero
    var list = HandsScreen()

    /// How much the user had done when he last looked, which is how old his view of the screen is; and when they last said
    /// yes: they may have gone through the letter first that is about to be sent.
    var acts = 0, agreed = 0
    /// How many times they had clicked when he himself last did something. A menu that is open after another click is theirs.
    var clicks = 0
    /// The app the user is in and has agreed to leave.
    var leaving: HandsApp?

    var step = 0
    /// What the working view says.
    var line = ""
    var plan = ""
    var history = HandsHistory()
    var notes: [String] = []
    var acted: [String] = []

    /// Where the `open` being judged really leads, and which app the `quit_app` means. What was asked about is what happens.
    var opening: OpenPlace?
    var quitting: HandsApp?
    /// What had the keyboard when he last looked, before he did anything.
    var keyboard: HandsTarget?
    /// The element whose press the click stands in for.
    var clicksFor: Int?
    /// For the record: the title of the control a click landed on, and whether the user was asked about it and said yes.
    var hit: String?, allowed = false
    /// The end of what he typed since he last looked. Empty after a Return, which may have sent it off.
    var typed: String?
    /// The last thing there was to show is on the screen; and how many rings in a row the user has passed by.
    var shown = false, missed = 0
    /// The title of the window with the chessboard he looks at; and the board, once an engine has found a move there.
    var title: String?, played: ChessBoard?
    /// He brings the tab with the board forward: the one press there is while he shows.
    var fetches = false, fetched = false
    /// He knew that board, and no model has read it.
    var recalled = false
    /// The page itself has told the position, and tells what becomes of a move.
    var paged: ChessPage?
    /// Whether the user's own words ask for more than one move at chess. nil: they leave it to the model.
    var goesOn: Bool?
    /// The last word on the task, once the model has called it done.
    var result: String?

    init(task: String, asked: String, own: Bool, saying: (@MainActor (String) -> Void)?, deadline: Date, llm: any LLMClient) {
        self.task = task; self.asked = asked; self.own = own; self.saying = saying; self.deadline = deadline; self.llm = llm
        checks = !own   // no model is called about what the user said himself
    }
}
