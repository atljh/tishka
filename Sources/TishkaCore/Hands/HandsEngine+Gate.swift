import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// What the gate says about an action that is about to run.
enum Gate: Equatable {
    enum Why { case declined, refused, stale }
    case go
    /// It does not run. `reason` is for the model's history.
    case no(String, Why)
}

// The gate: the risk rules wired in front of every action, so that asking first never depends on
// the model remembering to. Only the model's own question goes around it.
extension HandsEngine {
    func gate(_ call: HandsCall, _ run: HandsRun) async throws -> Gate {
        let action = call.action
        // An Allow covers the very next action and nothing after it, whatever becomes of that action.
        let said = run.grant
        run.grant = ""
        run.hit = nil
        run.opening = nil

        // What it lands on. With no information the rules still judge the action alone.
        let element = element(of: action, run)
        var behind: String?
        if let element, run.list.windows.indices.contains(element.window), !run.list.windows[element.window].front {
            let window = run.list.windows[element.window]
            behind = window.app + (window.title.isEmpty ? "" : " · \(window.title.jsonQuoted)")
        }
        let seen = element == nil ? await look(action, run) : nil
        var target = element.map { HandsTarget(role: $0.role, subrole: $0.subrole, name: $0.name) } ?? seen ?? HandsTarget()
        if target.app == nil {
            target.app = run.app?.name
            target.appID = run.app?.bundleID
        }
        if case .click(_, .left, _, _) = action { run.hit = RiskRules.pressedTitle(target) }

        // Keys go to whichever app is in front, and this step may have changed that.
        if case .typeInto = action, let front = await desktop.inspect(at: nil), let name = front.app, let app = run.app,
           !HandsApp(name: name, bundleID: front.appID).isSame(as: app) {
            return .no("\(name) is in front now, so that element is out of date; look again first", .stale)
        }
        try checkpoint(run)

        let prompt = target.appID ?? target.app ?? ""
        let typed = run.typed[prompt] ?? ""
        var verdict: Verdict
        if case .open(let text) = action {
            let place = try await locate(text)
            run.opening = place
            if case .path(let path) = place { verdict = OpenRules.check(path: path, home: home) } else { verdict = .allow }
        } else if case .quitApp(let name) = action {
            // Asked under the app's real name; an app that is not open needs no question.
            verdict = running(name).map { RiskRules.check(.quitApp($0.name), target: target) } ?? .allow
        } else {
            verdict = RiskRules.check(action, target: target, typed: typed)
        }

        // A paste into a terminal is judged by what the clipboard really holds. No earlier Allow answers it.
        let paste = TerminalRules.pastes(action, target: target)
        let clip = paste == .clipboard || paste == .maybe ? desktop.clipboard() : nil
        if let paste, case .ask(let question, _) = TerminalRules.checkPaste(paste, target: target, clip: clip?.text ?? "") {
            if case .ask(let first, _) = verdict, paste != .maybe { verdict = .ask(first + " " + question) } else if !verdict.refuses { verdict = .ask(question) }
        }

        if case .decide(let description, let fallback) = verdict {
            if run.instant {
                verdict = .ask(fallback)   // an instant command calls no model: it asks
            } else if let question = try await quickCheck(description, run, behind: behind) {
                // Covered only by an Allow that named everything risky about it. The question he falls back on never is.
                verdict = question.isEmpty ? .ask(fallback) : .ask(question, cover: .risks(in: question + " " + (target.name ?? "")))
            } else {
                verdict = .allow
            }
        }

        if case .refuse(let reason) = verdict {
            status(reason)
            return .no(reason, .refused)
        }

        // A window behind the front one always asks, and names the window: the model's own question cannot stand in.
        if let behind {
            let doing = HandsDoing.lowerFirst(HandsDoing.phrase(action, element: element))
            let question = tr("In \(behind), behind the front window: \(doing)?", "В окне \(behind), позади переднего: \(doing)?")
            if case .ask(let first, _) = verdict { verdict = .ask(first + " " + question) } else { verdict = .ask(question) }
        }

        if case .ask(let question, let cover) = verdict, said.isEmpty || cover?.accepts(said) != true {
            let allowed = await ask(question, until: run.deadline)
            try checkpoint(run)
            status(allowed ? thanks : declinedLine)
            guard allowed else {
                run.declined = true
                return .no("the user said no; do not try it another way", .declined)
            }
            run.declined = false
            // The answer can take two minutes. What was judged must still be what is there.
            if let clip, desktop.clipboard().change != clip.change {
                return .no("the clipboard changed while the user was deciding; look again", .stale)
            }
            if element == nil, await look(action, run) != seen {
                return .no("the screen changed while the user was deciding; look again", .stale)
            }
        }

        // The line at the prompt, as it will be once this has run.
        if paste == .clipboard, let text = clip?.text, !text.isEmpty {
            var times = 1
            if case .key(_, _, let repeats) = action { times = repeats }
            let pasted = text.utf16.count * times <= 20_000 ? String(repeating: text, count: times) : "[pasted \(text.count) characters ×\(times)]"
            run.typed[prompt] = TerminalRules.typedAfter(typed, .type(pasted), target: target)
        } else {
            run.typed[prompt] = TerminalRules.typedAfter(typed, action, target: target)
        }
        return .go
    }

    /// What a click would hit, or what the keys would go to. nil: nothing is known, or the action has no target.
    private func look(_ action: HandsAction, _ run: HandsRun) async -> HandsTarget? {
        func pt(_ px: CGPoint) -> CGPoint { CGPoint(x: Double(px.x) * run.scale, y: Double(px.y) * run.scale) }
        switch action {
        case .click(let at, _, _, _): return await desktop.inspect(at: at.map(pt) ?? desktop.pointer)
        case .drag(_, let to, _): return await desktop.inspect(at: pt(to))   // judged by where it lets go
        case .type, .key, .holdKey: return await desktop.inspect(at: nil)
        default: return nil
        }
    }

    /// Where an `open` really leads: a link, or a path with nothing left to resolve. The place that
    /// is judged is the place that is opened.
    func locate(_ text: String) async throws -> OpenPlace {
        switch OpenRules.target(text, home: home) {
        case .url(let url): return .url(url)
        case .path(let path): return .path(path)
        case .app(let name):
            guard let path = await desktop.locateApp(name) else {
                throw HandsError(tr("I couldn't find an app called \(name.clipped(60)).", "Я не нашёл приложение «\(name.clipped(60))»."))
            }
            return .path(OpenRules.real(path, home: home))
        }
    }

    /// Allow or Cancel, for at most two minutes and never past `limit`. The card closes with the status that follows.
    func ask(_ question: String, until limit: Date) async -> Bool {
        let deadline = min(limit, clock.now.addingTimeInterval(HandsLimits.answerSeconds))
        return await questions.ask(until: deadline, clock: clock) { id in
            post(IslandEvent(session: SessionID.hands, mood: .needsYou, text: question, confirm: ConfirmRequest(id: id, deadline: deadline)))
        }
    }

    /// nil: not consequential. A question to ask otherwise; empty when the check could not tell.
    /// Whatever goes wrong means "ask". Only a stop gets out of here as an error.
    private func quickCheck(_ description: String, _ run: HandsRun, behind: String?) async throws -> String? {
        let request = QuickCheck.request(description: description, task: run.task, app: run.app?.name ?? "none", behind: behind,
                                         recent: run.history.forQuickCheck())
        let reply = try? await llm.complete(request)
        try checkpoint(run)
        guard let reply, reply.stop == .end, let answer = QuickCheck.parse(reply.text) else { return "" }
        return answer.consequential ? answer.question : nil
    }
}

private extension Verdict {
    var refuses: Bool { if case .refuse = self { return true }; return false }
}
