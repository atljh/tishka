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

    /// Music transport for "pause the music": takes "play", "pause", "next" or "previous" and
    /// returns the name of the track that is on afterwards, nil when nothing is playing.
    /// Not set: he says he cannot control music yet.
    public var musicControl: (@MainActor (String) async -> String?)?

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

    /// `instant`, with a word on whether the answer quotes the screen.
    public func reply(to text: String) async -> HandsReply? {
        let quotes = MacCommand.match(text) == .screenCode
        return await instant(text).map { HandsReply($0, quotesScreen: quotes) }
    }

    /// Things done at once, without a model. Returns the line to answer with, or nil when `text`
    /// is not one of them (or names something only a model can work out).
    public func instant(_ text: String) async -> String? {
        if let command = MacCommand.match(text) { return await runMac(command).reply }
        guard let quick = InstantCommand.match(text), let command = await resolve(quick) else { return nil }
        guard run == nil, !questions.isPending else { return busy }
        let outcome = await lifecycle(text.trimmingCharacters(in: .whitespacesAndNewlines)) { run in
            run.instant = true
            return try await self.instantly(command, run)
        }
        return outcome.error ?? outcome.notes.last ?? tr("Done.", "Готово.")
    }

    /// Do something on the Mac, step by step, with a model that sees the screen. Never throws:
    /// whatever happens comes back as the outcome, and the island has been told already.
    public func run(task: String) async -> HandsOutcome {
        let task = String(task.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
        guard run == nil, !questions.isPending else { return HandsOutcome(state: .failed, error: busy) }
        guard !task.isEmpty else {
            return HandsOutcome(state: .failed, error: tr("Tell me what to do on your Mac.", "Скажите, что сделать на вашем Mac."))
        }
        if let command = MacCommand.match(task) {
            let (reply, ok) = await runMac(command)
            return ok ? HandsOutcome(state: .done, notes: [reply]) : HandsOutcome(state: .failed, error: reply)
        }
        return await lifecycle(task) { run in
            if let quick = InstantCommand.match(task), let command = await self.resolve(quick) {
                run.instant = true
                return try await self.instantly(command, run)
            }
            return try await self.model(run)
        }
    }

    /// The screen right now, as a JPEG. nil: not allowed to look.
    public func screenshot() async -> Data? {
        guard desktop.permissions().screen else { return nil }
        return try? await desktop.screenshot(region: nil, longEdge: HandsLimits.screenshotLongEdge).jpeg
    }

    /// Stop at once: the request to the model, a wait, a held key and a pending question all end here.
    public func stop() {
        if let run { halt(run, .user) } else { questions.cancel() }
    }

    /// The user's answer to a question. false: that question is not waiting any more.
    @discardableResult public func answer(confirm id: String, approved: Bool) -> Bool {
        questions.resolve(id, approved)
    }

    // MARK: - One task from start to end

    /// Runs `body` as the one task in progress. The first thing the island hears is "Getting
    /// ready", the last is that the work is over, on every way out.
    private func lifecycle(_ task: String, _ body: @escaping @MainActor (HandsRun) async throws -> HandsOutcome) async -> HandsOutcome {
        let run = HandsRun(task: task, deadline: clock.now.addingTimeInterval(HandsLimits.taskSeconds))
        self.run = run
        work(WorkStatus(doing: tr("Getting ready", "Готовлюсь"), task: task, step: 0))
        // Its own task, so that Stop can cancel whatever it is waiting for.
        let job = Task { await self.outcome(of: run, body) }
        run.job = job
        let timer = Task { [clock] in
            try? await clock.sleep(until: run.deadline)
            if !Task.isCancelled { self.halt(run, .time) }
        }
        let outcome = await withTaskCancellationHandler { await job.value } onCancel: {
            Task { @MainActor in self.halt(run, .user) }
        }
        timer.cancel()
        desktop.end()
        self.run = nil
        work(nil)
        announce(outcome, run)
        Log.info("hands: task \(outcome.state.rawValue) after \(run.step) steps")
        return outcome
    }

    private func outcome(of run: HandsRun, _ body: @MainActor (HandsRun) async throws -> HandsOutcome) async -> HandsOutcome {
        do {
            return try await body(run)
        } catch {
            if run.stop == nil, error is CancellationError || Task.isCancelled { run.stop = .user }
            switch run.stop {
            case .time: return ended(run, .stopped, tr("I stopped after 5 minutes.", "Я остановился через 5 минут."))
            case .user: return ended(run, .stopped, tr("You stopped me.", "Вы меня остановили."))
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
        guard self.run === run, run.stop == nil else { return }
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
        if outcome.state == .done {
            event.mood = .done
            if run.instant { event.icon = .bolt }
        } else if run.stop == .user || (run.instant && run.declined) {
            event.interrupted = true   // the user's own doing: nothing failed
        } else {
            event.mood = .failed
            event.turnEnded = true
        }
        post(event)
    }

    /// A status line while he works: on the island, and beside the drop.
    func status(_ text: String) {
        post(IslandEvent(session: SessionID.hands, mood: .working, text: line(text)))
        desktop.say(line(text))
    }

    /// Text that may come from a model or from the screen, as the island shows it.
    private func line(_ text: String) -> String { text.oneLine.clipped(HandsLimits.statusCharacters) }

    var busy: String {
        run != nil
            ? tr("My hands are busy with another task. Press Esc twice to stop it.", "Мои руки заняты другой задачей. Нажмите Esc дважды, чтобы остановить её.")
            : tr("I'm still waiting for your answer to my last question.", "Я ещё жду вашего ответа на прошлый вопрос.")
    }
}

/// What one task remembers while it runs.
@MainActor final class HandsRun {
    enum Stop { case user, time }

    let task: String
    /// Five minutes from the start, questions and setup included.
    let deadline: Date
    var job: Task<HandsOutcome, Never>?
    var stop: Stop?
    /// An instant command: no model is ever called for it, not even for the quick check.
    var instant = false
    /// The user said no to it.
    var declined = false

    /// The app the task works in. It changes only when he opens or brings forward another one.
    var app: HandsApp?
    /// The last step did something, so a new app in front is his own doing.
    var mayHaveSwitched = false
    /// pt per px.
    var scale = 1.0
    /// The screenshot's size, in px: the model's coordinates live in it.
    var screen = CGSize.zero
    var list = HandsScreen()

    var step = 0
    var plan = ""
    var history = HandsHistory()
    var notes: [String] = []
    var acted: [String] = []

    /// The model's own question the user just allowed. Spent by the next action, whatever it is.
    var grant = ""
    /// What is typed and not yet run at each app's prompt, by bundle id (else name). Never sent anywhere.
    var typed: [String: String] = [:]
    /// Where the `open` being judged really leads.
    var opening: OpenPlace?
    /// The title of the control a click landed on, for the record.
    var hit: String?

    init(task: String, deadline: Date) { self.task = task; self.deadline = deadline }
}
