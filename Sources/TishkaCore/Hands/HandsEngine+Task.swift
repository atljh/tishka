import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// A task the model carries out: permissions, then one fresh request per step.
extension HandsEngine {
    /// What the model that is chosen now can do.
    func hands() async -> LLMCapabilities { await ((llm as? LLMRouter)?.current() ?? llm).capabilities() }

    /// Which model it is from here to the end, and what that one can do.
    func choose(_ run: HandsRun) async -> LLMCapabilities {
        run.llm = await (llm as? LLMRouter)?.current() ?? llm
        let can = await run.llm.capabilities()
        // The small ones that fit on a Mac of one's own let a "Send" or a "Publish" pass now and then.
        run.checks = can.provider != .local
        return can
    }

    func model(_ run: HandsRun) async throws -> HandsOutcome {
        let can = await choose(run)
        if let problem = can.problem { throw HandsError(problem) }
        guard can.images, can.tools else {
            throw HandsError(tr("My hands need a model that sees the screen and can use tools: Claude, Gemini, or a local model with vision. Pick one in Settings.",
                                "Моим рукам нужна модель, которая видит экран и умеет пользоваться инструментами: Claude, Gemini или локальная модель со зрением. Выберите её в настройках."))
        }
        try await setup(run, needScreen: true)
        try await prepare(run)
        watch(run)
        status(tr("On it", "Приступаю"))
        try await fetchBoard(run)
        if let outcome = try await glance(run) { return outcome }
        (run.recalled, run.goesOn) = (false, nil)
        return try await loop(run)
    }

    /// From here on Esc twice stops him, and whatever the user does themselves cuts short what his hands are at.
    func watch(_ run: HandsRun) {
        desktop.begin(onStop: { [weak self] in self?.stop() }, onAct: { [weak run] in run?.cut?(true) })
        (run.acts, run.agreed) = (desktop.user.acts, 0)   // it counts anew
    }

    // MARK: - Permissions

    /// Waits, for four minutes at most, until the Mac lets him act (and look, when the task needs it).
    func setup(_ run: HandsRun, needScreen: Bool) async throws {
        // For an instant command nothing else follows the checklist, so it leaves by itself.
        var shown = false
        defer { if shown, run.own { closeCard() } }
        var state = desktop.permissions()
        func ready() -> Bool { state.accessibility && (state.screen || !needScreen) }
        if ready() { return }
        // An instant scroll or key needs no screenshot, so it never asks for Screen Recording.
        desktop.requestPermissions(needScreen ? state : SetupState(accessibility: state.accessibility, screen: true))
        func show() {
            shown = true
            let both = !state.accessibility && !state.screen && needScreen
            post(IslandEvent(session: SessionID.hands, mood: .needsYou,
                             text: both ? tr("I need two permissions to use your Mac", "Мне нужны два разрешения, чтобы работать на вашем Mac")
                                 : tr("I need one more permission to use your Mac", "Мне нужно ещё одно разрешение, чтобы работать на вашем Mac"),
                             setup: state))
        }
        show()
        let asked = clock.now, deadline = asked.addingTimeInterval(HandsLimits.setupSeconds)
        defer { Log.info("hands: waited \(milliseconds(since: asked)) ms for permissions") }
        while !ready() {
            try checkpoint(run)
            guard clock.now < deadline else {
                // A running app does not see a fresh Screen Recording grant: he has to be reopened.
                throw HandsError(state.accessibility
                    ? tr("Screen Recording is still off. If you just allowed it, quit and reopen \(AppInfo.name), then ask again.",
                         "Запись экрана всё ещё выключена. Если вы только что её разрешили, закройте и снова откройте \(AppInfo.name), а потом попросите ещё раз.")
                    : tr("I still can't use your Mac.", "Я всё ещё не могу управлять вашим Mac.") + " " + Permission.accessibility.allowIt)
            }
            // ponytail: polled, only while this checklist is up; macOS has no public notification for a grant.
            try await pause(HandsLimits.permissionPoll)
            let now = desktop.permissions()
            if now != state {
                state = now
                if !ready() { show() }
            }
        }
        run.deadline = clock.now.addingTimeInterval(HandsLimits.taskSeconds)   // what the user did for him is not the task's time
        if !run.own { post(IslandEvent(session: SessionID.hands, mood: .working, text: tr("All set, on it", "Всё готово, приступаю"), setup: state)) }
    }

    /// The screen's size as the model will see it, and the app the task starts in.
    func prepare(_ run: HandsRun) async throws {
        measure(run)
        run.acts = desktop.user.acts
        try await retarget(run)
    }

    /// Another display than last time has another scale; the same one keeps that of its last picture.
    func measure(_ run: HandsRun) {
        let size = desktop.screenSize
        guard size != run.display else { return }
        run.display = size
        run.scale = max(Double(max(size.width, size.height)) / Double(HandsLimits.screenshotSide), 0.01)
        run.screen = CGSize(width: (Double(size.width) / run.scale).rounded(), height: (Double(size.height) / run.scale).rounded())
    }

    /// The model gives its places on this picture.
    func fit(_ shot: HandsShot, _ run: HandsRun) {
        guard shot.size.width > 0, shot.size.height > 0 else { return }
        run.screen = shot.size
        run.scale = Double(max(desktop.screenSize.width, desktop.screenSize.height)) / Double(max(shot.size.width, shot.size.height))
    }

    /// While the user's hands are at the mouse or the keyboard his own are still, and for a moment after. So they are while
    /// the user writes to him, as the next key he sends would take the keyboard from them, and while a menu is open that they
    /// have opened: a click of his would close it, and a key would go into it.
    func yield(_ run: HandsRun) async throws {
        // While he shows it is the user who acts. He looks once they have done nothing more for a second: whoever types or
        // scrolls is not there yet, and what they opened may still be on its way.
        while run.showing, desktop.user.acts != run.acts {
            run.acts = desktop.user.acts
            run.deadline = clock.now.addingTimeInterval(HandsLimits.taskSeconds)
            try await pause(HandsLimits.userPause)
            try checkpoint(run)
        }
        func left() async -> TimeInterval? {
            let user = desktop.user
            if user.writing { return HandsLimits.userPause }
            if let last = user.last {
                let left = HandsLimits.userPause - clock.now.timeIntervalSince(last)
                if left > 0, left <= HandsLimits.userPause { return left }   // more than that: the clock was set back
            }
            guard user.clicks > run.clicks else { return nil }
            return await desktop.openMenu()?.element == nil ? nil : HandsLimits.frontPoll
        }
        guard !run.own, !run.showing, var seconds = await left() else { return }
        let line = run.line
        doing(tr("Waiting for you to finish", "Жду, пока вы закончите"), run)
        while true {
            try await pause(seconds)
            try checkpoint(run)
            guard let more = await left() else { break }
            seconds = more
        }
        doing(line, run)
    }

    /// Which app this step works in. The task's app stays the task's app: another one is followed only when it came forward
    /// right after something he did himself, or has started since, and the user's hands were still. If they have gone
    /// elsewhere they are asked before he takes them back.
    // ponytail: a swipe to another full-screen app right after he pressed something is no click and passes for his own doing.
    func retarget(_ run: HandsRun) async throws {
        let front = desktop.frontApp()
        if run.showing { return run.app = front }   // he follows the user
        // Still the app he opened the new one from: that one is on its way, and `activate` waits for it.
        let slow = run.left.map { front?.isSame(as: $0) ?? true } ?? false
        if let front, let push = run.push, push.acts == desktop.user.acts, !slow, push.fresh || !push.running.contains(where: front.isSame) { run.app = front }
        if run.app == nil { run.app = front }
        run.left = nil
        guard let app = run.app else { return }
        func open() throws -> HandsApp {
            guard let there = desktop.runningApps().first(where: app.isSame) else {
                throw HandsError(tr("\(app.name) closed, so I stopped.", "Приложение \(app.name) закрылось, поэтому я остановился."))
            }
            return there
        }
        if let front, !slow, ![app, run.leaving].contains(where: { $0?.isSame(as: front) == true }) {
            _ = try open()
            let there = RiskRules.shown(front), question = there == "macOS"
                ? tr("macOS is asking you something. Go back to \(app.name) and carry on?", "macOS о чём-то спрашивает вас. Вернуться в \(app.name) и продолжить?")
                : tr("You are in \(there) now. Go back to \(app.name) and carry on?", "Вы сейчас в \(there). Вернуться в \(app.name) и продолжить?")
            let said = run.added.count, back: Bool
            do {
                back = try await ask(question, run, unless: { [desktop] in desktop.frontApp()?.isSame(as: app) == true })
            } catch is HandsError where run.added.count > said {
                return run.app = desktop.frontApp() ?? front   // typed, as a voice has only a no here: he goes on from where they are
            }
            guard back else {
                run.unheard = run.added.count > said   // what they said beside the no is for the chat
                stopped = !run.unheard
                halt(run, .left)
                throw CancellationError()
            }
            run.leaving = front
        }
        // An app that only would not come forward gets another try in the next step, and until then nothing is pressed: what
        // is in front is the user's.
        if await desktop.activate(app) { run.leaving = nil } else { run.app = try open() }   // it may have been started anew
    }

    // MARK: - The loop

    private func loop(_ run: HandsRun) async throws -> HandsOutcome {
        var needShot = true
        var seen: HandsApp?
        var zoom: HandsShot?
        var circles = CircleDetector()
        var plans = 0   // steps in a row that wrote a plan and did nothing else
        var begun = false   // the first look at a task takes more thought than what follows
        for step in run.step + 1...HandsLimits.steps {
            try checkpoint(run)
            run.step = step
            let start = clock.now
            try await yield(run)
            try await retarget(run)
            try checkpoint(run)
            let free = clock.now   // until here he may have waited for the user's hands
            run.acts = desktop.user.acts
            measure(run)
            let secretive = run.app.map(NeverRead.matches) == true
            run.list = HandsScreen()
            if let app = run.app, !secretive {
                run.list = await desktop.elements(of: app, run.showing ? .toShow : .windows)
                for _ in 0..<HandsLimits.wakeLooks where run.list.woken {
                    try await pause(HandsLimits.comingPoll)
                    run.list = await desktop.elements(of: app, run.showing ? .toShow : .windows)
                }
                // Another one than before may only be starting, and this one be busy with what it was just told. A step of the
                // model's takes longer than waiting for that.
                let new = seen.map { !$0.isSame(as: app) } ?? false
                for _ in 0..<(new ? HandsLimits.startLooks : seen == nil ? 0 : HandsLimits.busyLooks) where run.list.silent || new && run.list.windowless {
                    try await pause(HandsLimits.frontPoll)
                    run.list = await desktop.elements(of: app, run.showing ? .toShow : .windows)
                }
            }
            seen = run.app
            let listed = clock.now
            run.title = run.list.windows.first { $0.front && !$0.menuBar }?.title
            if run.showing || run.list.elements.count < HandsLimits.fewElements { needShot = true }
            // What he has typed can be read nowhere, so a picture has to tell whether it got there.
            if let typed = run.typed, !typed.isEmpty, !run.list.elements.contains(where: { $0.value?.contains(typed) == true }) { needShot = true }
            run.typed = nil
            let app = run.app?.name ?? "none", shown = run.app.map(RiskRules.shown) ?? app
            doing(tr("Looking at \(shown)", "Смотрю на \(shown)"), run)

            // Every step is a new conversation of one message. No old screenshot and no tool result
            // is ever sent again: the plan and the history lines carry the task forward.
            let early = step == 1 ? await takeEarly(run) : nil
            var shot = early?.shot
            if needShot, shot == nil {
                let taken = try await capture(nil)
                fit(taken, run)
                shot = taken
            }
            run.known = run.added.count
            let text = stepText(run, picture: shot != nil)
            // The same step on another screen gets somewhere: a long page is read that way.
            // ponytail: a picture as long as the last one is the same picture; a blinking cursor makes it another, and then the steps run out.
            let saw = run.list.elements.count < HandsLimits.fewElements ? "\(shot?.jpeg.count ?? 0) bytes" : HandsStepText.table(run.list, scale: run.scale)
            let request = stepRequest(run, text, shot, zoom: zoom, begun: begun, plans: plans)
            let looked = clock.now
            guard let reply = try await think(request, run, early?.reply) else { continue }   // the user said more: the same step again, with it
            let thought = clock.now
            begun = true
            let tools = reply.turn.toolCalls.map { name in HandsTools.all.contains { $0.name == name.name } ? name.name : "?" }.joined(separator: " ")

            let did: [Did]
            switch reply.stop {
            case .refusal:
                return ended(run, .refused, tr("I declined that one.", "От этого я отказался."))
            case .maxTokens, .other:
                // Cut off, or ended some odd way: a call may be half written, so none of them runs.
                did = [Did(line: "(your reply was cut off before it ended, so nothing ran: write less)", failed: true)]
                run.history.did(step: step, did[0].line, risk: "a reply was cut off: nothing ran")
            case .end, .toolUse:
                let said = keep(reply.text.trimmingCharacters(in: .whitespacesAndNewlines), run)
                if reply.turn.toolCalls.isEmpty { return finish(run, said: said) }
                did = try await perform(reply.turn.toolCalls, run)
                if run.shown { return finish(run, said: true) }
                if run.missed == HandsLimits.passedBy {
                    return ended(run, .stopped, tr("You went on without me, so I stopped.", "Вы пошли дальше без меня, поэтому я остановился."))
                }
            }

            Log.info("hands: step \(step): waited \(milliseconds(since: start) - milliseconds(since: free)) ms, read \(milliseconds(since: free) - milliseconds(since: listed)) ms, picture \(milliseconds(since: listed) - milliseconds(since: looked)) ms, model \(milliseconds(since: looked) - milliseconds(since: thought)) ms, \(did.count) actions \(milliseconds(since: thought)) ms (\(tools))")
            if let result = run.result { return finish(run, said: keep(result, run)) }
            plans = did.allSatisfy { $0.line == "wrote the plan" } ? plans + 1 : 0
            zoom = did.compactMap(\.zoom).first
            needShot = did.contains { $0.failed || $0.wantShot }
            // Once the user has done something it is another screen, and the same step again is no circle.
            if desktop.user.acts == run.acts, circles.add(did.map(\.line).joined(separator: "|") + "\n" + saw) {
                return ended(run, .stopped, tr("I was going in circles, so I stopped.", "Я ходил по кругу, поэтому остановился."))
            }
            // What came of it may still be on its way, a menu under the pointer too: not after a wait, nor where he has only looked.
            if !(did.last { !$0.isStill || $0.isWait }?.isWait ?? true) { try await pause(pauses.settle) }
        }
        return ended(run, .stopped, tr("I stopped after \(HandsLimits.steps) steps.", "Я остановился после \(HandsLimits.steps) шагов."))
    }

    /// The model's reply. nil: the user has said something more meanwhile, so it is no answer to what they want now.
    /// - Parameter early: the answer to the same question that is on its way already. Should it fail, the question is asked again.
    func think(_ request: LLMRequest, _ run: HandsRun, _ early: Task<LLMReply, any Error>? = nil) async throws -> LLMReply? {
        let reply = await lasting(run) { [llm = run.llm] in
            if let early, let reply = try? await withTaskCancellationHandler(operation: { try await early.value }, onCancel: { early.cancel() }) { return reply }
            try Task.checkCancellation()
            return try await llm.complete(request)
        }
        try checkpoint(run)
        return run.added.count > run.known ? nil : try reply.get()
    }

    /// The model stopped calling tools: what it said last is the result. Without a word from it he tells what he did, for the
    /// words before that are what he was about to do.
    func finish(_ run: HandsRun, said: Bool) -> HandsOutcome {
        if said { return HandsOutcome(state: .done, actions: run.acted.suffix(10), notes: run.notes.suffix(6), app: run.app?.name) }
        guard !run.acted.isEmpty else {
            return ended(run, .stopped, tr("I didn't do anything on your Mac for that one.", "В этот раз я ничего не сделал на вашем Mac."))
        }
        let did = run.acted.suffix(5).joined(separator: ", ")
        return ended(run, .done, tr("What I did: \(did).", "Что я сделал: \(did)."))
    }

    /// Text beside the tool calls, or behind the last of them: a plan, or a sentence for the status line.
    /// - Returns: whether there is one for the user.
    @discardableResult private func keep(_ text: String, _ run: HandsRun) -> Bool {
        guard !text.isEmpty else { return false }
        if let (plan, said) = HandsStepText.plan(in: text) {
            run.plan = plan.clipped(2000)
            if !said.isEmpty { note(said, run) }
            return !said.isEmpty
        }
        run.history.note(step: run.step, text)
        note(text, run)
        return true
    }

    /// Something the model said for the user: kept as a note, shown as the status.
    func note(_ text: String, _ run: HandsRun) {
        let text = text.clipped(2000)
        if run.notes.last != text { run.notes.append(text) }
        status(text)
    }

    /// A screenshot, or the sentence that says why there is none.
    func capture(_ region: CGRect?) async throws -> HandsShot {
        do {
            return try await desktop.screenshot(region: region, side: HandsLimits.screenshotSide)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard !desktop.permissions().screen else {
                throw HandsError(tr("I couldn't take a picture of your screen.", "Мне не удалось сделать снимок экрана."))
            }
            throw cannotSee()
        }
    }

    /// Asks the system for Screen Recording, which opens its page of System Settings, and says so. A running app does not
    /// see a fresh grant: he has to be reopened.
    func cannotSee() -> HandsError {
        desktop.requestPermissions(SetupState(accessibility: true, screen: false))
        return HandsError(tr("I can't see your screen. I have opened System Settings: allow \(AppInfo.name) there, then quit and reopen me.",
                             "Я не вижу экран. Я открыл Системные настройки: разрешите там \(AppInfo.name), а потом закройте и снова откройте меня."))
    }
}

/// What became of one action of a step.
struct Did {
    /// For the model's history.
    var line: String
    var failed = false
    /// The next step needs a fresh screenshot.
    var wantShot = false
    var zoom: HandsShot?
    /// It did something to the Mac (a look, a question or an app that was not open did not).
    var changed = false
    /// What it was in the end: a press may have become a click.
    var action: HandsAction?
    /// The user said no to the model's own question: nothing else of this reply runs.
    var endsStep = false
    /// They said no to the gate's; and what else went wrong.
    var declined = false, error: HandsError?
    /// It has moved nothing on the screen, and brings nothing up there.
    var isStill: Bool {
        switch action {
        case .plan, .screenshot, .zoom, .wait: !failed
        default: false
        }
    }
    var isWait: Bool { if case .wait = action { !failed } else { false } }
}
