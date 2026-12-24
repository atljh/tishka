import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// What an action would land on, as it was when it was judged.
struct HandsScene: Equatable {
    var target = HandsTarget()
    /// What a drag picks up.
    var source: HandsTarget?
    /// What a paste would put in.
    var clip: HandsClipboard?
}

// The gate: the risk rules wired in front of every action, so that asking first never depends on
// the model remembering to. The model's own question is for what the rules cannot see: a yes to it
// answers nothing here, because the model chose its words, and a page can choose the model's.
extension HandsEngine {
    /// true: go ahead. false: the user said no. Throws `HandsError` when it must not run, ever or before a fresh look.
    func gate(_ action: HandsAction, _ run: HandsRun) async throws -> Bool {
        run.opening = nil
        run.quitting = nil
        // He points first. Then a question is about what the drop shows, and nothing lies between the last look and the press.
        if let spot = self.spot(of: action, run) { await desktop.point(at: spot) }
        let scene = try await look(action, run)
        let target = scene.target
        if case .click(_, .left, _, _) = action { run.hit = RiskRules.pressedTitle(target) } else { run.hit = nil }

        let prompt = target.appID ?? target.app ?? ""
        var verdict = try await judge(action, scene, typed[prompt] ?? "", run)
        var waited = false
        if case .decide(let description, let fallback) = verdict {
            // No model is called about what the user said himself: he is asked.
            verdict = run.own ? .ask(fallback) : try await quickCheck(description, fallback, run)
            waited = true
        }
        if case .refuse(let reason) = verdict { throw HandsError(reason, refused: true) }
        if case .ask(let question) = verdict {
            guard try await ask(question, run) else { return false }
            waited = true
        }
        // Thinking and answering take time. What was judged must still be what is there.
        if waited, try await look(action, run) != scene { throw HandsError("the screen changed meanwhile; look again first") }

        if case .typeInto(let id, let text) = action {
            // An app can say that it moved the keyboard and not do it, and then the text goes wherever the keyboard was.
            try await desktop.perform(.focus(element: id))
            try await pause(pauses.settle)
            guard try await look(.type(text), run).target == target else { throw HandsError("the keyboard did not move to #\(id): click it, then use type") }
        }
        try checkpoint(run)

        // The line at the prompt, as it will be once this has run.
        var entered = action
        if TerminalRules.pastes(action, target: target) == .clipboard, let text = scene.clip?.text, !text.isEmpty {
            entered = .type(String(repeating: String(text.prefix(HandsLimits.questionCharacters + 1)), count: action.times))
        }
        typed[prompt] = TerminalRules.typedAfter(typed[prompt] ?? "", entered, target: target)
        return true
    }

    /// What the rules say about it, before anyone is asked.
    private func judge(_ action: HandsAction, _ scene: HandsScene, _ typed: String, _ run: HandsRun) async throws -> Verdict {
        switch action {
        case .open(let text):
            let place = try await locate(text)
            run.opening = place
            switch place {
            case .url(let url): return run.own ? .allow : OpenRules.link(url)
            case .path(let path): return await offMain { [home] in OpenRules.check(path: path, home: home) }
            }
        case .quitApp(let name):
            // Asked under the app's real name. One that is not open needs no question, and neither does the user's own word.
            run.quitting = running(name)
            return run.own ? .allow : run.quitting.map { RiskRules.check(.quitApp($0.name), target: nil) } ?? .allow
        default:
            break
        }
        for target in [scene.target, scene.source].compactMap({ $0 }) where NeverRead.matches(name: target.app, bundleID: target.appID) {
            // Nothing of a password manager is ever read, so nobody could tell what this would press.
            return .refuse(tr("I don't touch password managers, so you need to do that yourself.", "Я не трогаю менеджеры паролей: сделайте это сами."))
        }
        var verdict = RiskRules.check(action, target: scene.target, source: scene.source, typed: typed, own: run.own)

        // A paste is judged by what the clipboard really holds, or by whose it is.
        if let kind = TerminalRules.pastes(action, target: scene.target) {
            let his = !run.own && scene.clip?.change == run.clipboard
            switch (verdict, TerminalRules.checkPaste(kind, target: scene.target, clip: scene.clip?.text ?? "", times: action.times, his: his)) {
            case (.refuse, _), (_, .allow), (.ask, .decide): break
            case (.ask(let first), .ask(let paste)) where kind != .maybe: verdict = .ask(first + " " + paste)
            case (_, let paste): verdict = paste
            }
        }

        // A window behind the front one always asks, and is named: he may not see it at all.
        if let element = self.element(of: action, run), run.list.windows.indices.contains(element.window), !run.list.windows[element.window].front {
            let window = run.list.windows[element.window]
            let name = window.app + (window.title.isEmpty ? "" : " · \(window.title.jsonQuoted)")
            let place = " " + tr("That is behind the front window, in \(name).", "Это позади переднего окна, в \(name).")
            switch verdict {
            case .refuse: break
            case .ask(let question), .decide(_, let question): verdict = .ask(question + place)
            case .allow:
                let what = RiskRules.what(scene.target)
                if case .typeInto(_, let text) = action {
                    verdict = .ask(tr("Type \(text.jsonQuoted) into \(what)?", "Напечатать \(text.jsonQuoted) в \(what)?") + place)
                } else {
                    verdict = .ask(tr("Click \(what)?", "Нажать \(what)?") + place)
                }
            }
        }
        return verdict
    }

    /// What it would land on right now. Throws when the keyboard, or the app in front, is not what this step was thought out for.
    private func look(_ action: HandsAction, _ run: HandsRun) async throws -> HandsScene {
        func known(_ target: HandsTarget?) -> HandsTarget {
            var target = target ?? HandsTarget()
            if target.app == nil {
                target.app = run.app?.name
                target.appID = run.app?.bundleID
            }
            return target
        }
        switch action {
        // An instant "open Safari" or "quit Mail" works in no app, so none can be the wrong one.
        case .open where run.app == nil, .quitApp where run.app == nil: return HandsScene()
        default: break
        }
        if action.usesKeyboard, !(await desktop.freeKeyboard()) { throw keyboardKept }
        try checkpoint(run)
        if let astray = self.astray(run) { throw HandsError("\(astray); look again first") }

        var scene = HandsScene()
        switch action {
        case .pressElement(let id), .typeInto(let id, _):
            guard let now = await desktop.inspect(element: id) else { throw HandsError("#\(id) is not there any more; look again first") }
            scene.target = known(now)
        case .click(let at, _, _, _):
            scene.target = known(await desktop.inspect(at: at.map(run.pt) ?? desktop.pointer))
        case .drag(let from, let to, _):
            scene.target = known(await desktop.inspect(at: run.pt(to)))   // judged by where it lets go
            scene.source = known(await desktop.inspect(at: run.pt(from)))
        case .type, .key, .holdKey:
            scene.target = known(await desktop.inspect(at: nil))
        default:
            return scene
        }
        if let paste = TerminalRules.pastes(action, target: scene.target), paste != .unknown {
            // Its text only where it counts as typed: reading it is something the system may tell the user about.
            scene.clip = TerminalRules.isPrompt(scene.target) ? desktop.clipboard() : HandsClipboard(text: "", change: desktop.clipboardChange)
        }
        return scene
    }

    /// Where on the screen it happens, in pt. nil: nowhere, or wherever the pointer already is.
    private func spot(of action: HandsAction, _ run: HandsRun) -> CGPoint? {
        switch action {
        case .click(let at, _, _, _), .scroll(let at, _, _, _): return at.map(run.pt)
        case .move(let to): return run.pt(to)
        case .drag(let from, _, _): return run.pt(from)
        default: return element(of: action, run)?.center
        }
    }

    /// Another app in front than the task's own: the user's doing, and he comes first.
    func astray(_ run: HandsRun) -> String? {
        let front = desktop.frontApp()
        if let front, let app = run.app, front.isSame(as: app) { return nil }
        if front == nil, run.app == nil { return nil }
        return "\(front?.name ?? "no app") is in front now, not \(run.app?.name ?? "the desktop")"
    }

    var keyboardKept: HandsError {
        HandsError(tr("One of my own windows still has the keyboard, so I pressed nothing.", "Клавиатура ещё у моего окна, поэтому я ничего не нажал."), refused: true)
    }

    /// Where an `open` really leads: a link, or a path with nothing left to resolve. The place that
    /// is judged is the place that is opened.
    private func locate(_ text: String) async throws -> OpenPlace {
        switch await offMain({ [home] in OpenRules.target(text, home: home) }) {
        case .url(let url): return .url(url)
        case .path(let path): return .path(path)
        case .app(let name):
            guard let path = await desktop.locateApp(name) else {
                throw HandsError(tr("I couldn't find an app called \(name.clipped(60)).", "Я не нашёл приложение «\(name.clipped(60))»."))
            }
            return .path(await offMain { [home] in OpenRules.real(path, home: home) })
        }
    }

    /// For what reads the disk: it can be asleep, or on a server far away.
    func offMain<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T { await Task.detached { work() }.value }

    // MARK: - Asking

    /// The only way a question reaches the user: whole, with everything in it to be seen, or not at all.
    /// He has two minutes, and never longer than the task. false: he said no, or nothing.
    /// - Parameter run: nil for a Mac command, which no task stands behind.
    func ask(_ question: String, _ run: HandsRun?) async throws -> Bool {
        let question = question.visible
        guard Island.Text.clamp(question, HandsLimits.questionCharacters) == question else { throw HandsError(RiskRules.tooLong, refused: true) }
        let deadline = min(run?.deadline ?? .distantFuture, clock.now.addingTimeInterval(HandsLimits.answerSeconds))
        let allowed = await questions.ask(until: deadline, clock: clock) { id in
            post(IslandEvent(session: SessionID.hands, mood: .needsYou, text: question, confirm: ConfirmRequest(id: id, deadline: deadline)))
        }
        if run?.own != false { closeCard() }   // a task's next status line closes it, or its last word does
        if let run { try checkpoint(run) }
        status(allowed ? tr("Thanks, going ahead", "Спасибо, продолжаю") : tr("OK, not doing that", "Хорошо, не буду"))
        return allowed
    }

    /// Allow, or a question. Whatever goes wrong means the question. Only a stop gets out of here as an error.
    private func quickCheck(_ description: String, _ fallback: String, _ run: HandsRun) async throws -> Verdict {
        let request = QuickCheck.request(description: description, task: run.task, app: run.app?.name ?? "none", recent: run.history.forQuickCheck())
        let reply = try? await llm.complete(request)
        try checkpoint(run)
        guard let reply, reply.stop == .end, let answer = QuickCheck.parse(reply.text) else { return .ask(fallback) }
        guard answer.consequential else { return .allow }
        // His own sentence says what will be done. The checker's only adds what it is for, where there is room.
        let both = answer.question.isEmpty ? fallback : fallback + " " + answer.question
        return .ask(both.visible.count <= HandsLimits.questionCharacters ? both : fallback)
    }
}
