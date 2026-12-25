import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Carrying out what the model asked for: validate, say what is happening, pass the gate, act.
extension HandsEngine {
    /// The tool calls of one reply, strictly in order. The first one that fails ends the step: the
    /// model wrote the rest without knowing that.
    func perform(_ calls: [LLMToolCall], _ run: HandsRun) async throws -> [Did] {
        var done: [Did] = []
        var noted = false, ran = false
        func note(_ did: Did, _ risk: String?) {
            run.history.did(step: run.step, did.line, risk: risk)   // at once: the quick check reads the step so far
            done.append(did)
        }
        for raw in calls {
            try checkpoint(run)
            // The user comes first. The model wrote this without knowing what they have said or done since.
            if let astray = self.astray(run, since: run.acts) {
                note(Did(line: "\(astray), so nothing more of your reply ran: look again first", failed: true), "the user said or did something: nothing ran")
                break
            }
            let call: HandsCall
            do {
                call = try HandsAction.parse(name: raw.name, arguments: raw.arguments, screen: run.screen, scale: run.scale, elements: run.list.elements.count,
                                             tools: run.tools)
            } catch let rejection as HandsRejection {
                note(Did(line: "\(rejection.label): failed (\(rejection.reason))", failed: true),
                     HandsStepText.riskLine(tool: rejection.tool, action: nil, failed: true))
                break
            }
            if !call.say.isEmpty {
                if !noted { run.history.note(step: run.step, call.say) }
                noted = true
                self.note(call.say, run)
            }
            // What the one before did has to show first: a space goes to the button that Tab has moved to, not to the text it left.
            if done.last?.changed == true { try await pause(pauses.settle) }
            ran = true
            let did = try await perform(call, run)
            // The answer to the model's own question is not for the quick check: its yes would speak for whatever comes next.
            if case .ask = call.action { note(did, nil) } else {
                note(did, HandsStepText.riskLine(tool: call.tool, action: call.action, failed: did.failed))
            }
            if did.failed || did.endsStep { break }
        }
        if ran, !done.contains(where: { $0.changed || $0.failed }) { run.push?.fresh = false }
        return done
    }

    /// One validated action: through the gate, then onto the Mac.
    private func perform(_ call: HandsCall, _ run: HandsRun) async throws -> Did {
        let element = element(of: call.action, run)
        var action = call.action
        doing(HandsDoing.phrase(action, element: element), run)
        var did = Did(line: "\(call.label): ok")
        do {
            // A label, the name of a row: it takes a click, and some say that they were pressed when nothing has happened.
            if case .pressElement(let id) = action, let element, element.role == "AXStaticText" || element.isField, let at = try await desktop.clickSpot(of: id) {
                action = .click(at: at, button: .left, count: 1, modifiers: [])
                did.line = "clicked \(HandsStepText.named(element))"
            }
            switch action {
            case .plan(let steps):
                run.plan = steps
                did.line = "wrote the plan"
            case .ask(let question):
                let allowed = try await ask(question, run)
                did.line = "asked \(question.jsonQuoted): the user \(allowed ? "allowed it" : "said no, do not do it")"
                did.endsStep = !allowed   // a no is a no for everything the model wrote after the question
            case .show(let spot, let text, let last):
                did.line = "\(call.label): \(try await show(spot, text, last: last, run))"
                (did.wantShot, did.endsStep) = (true, true)   // the rest was thought out for the screen as it was
            default:
                run.allowed = false
                guard try await gate(action, run) else { throw HandsError("the user said no; do not try it another way") }
                let before = run.copies ? await desktop.clipboard(reading: false).change : nil
                let push = (acts: desktop.user.acts, running: desktop.runningApps(), fresh: true)
                if !action.isLook { (run.push, run.clicks) = (nil, desktop.user.clicks) }
                try await execute(action, run, &did)
                if action != call.action { (did.wantShot, run.hit) = (false, run.hit ?? element?.label) }
                if run.allowed { did.line += " (asked first: the user said yes)" }
                if action.bringsForward { run.push = push }
                if let before {
                    try? await pause(pauses.settle)   // it is copied, whoever stops him now
                    let after = await desktop.clipboard(reading: false).change
                    if after != before { run.copied = after }
                }
            }
            if did.changed { acted(action, run) }
        } catch let error as HandsError {
            if error.partly { acted(action, run, partly: true) }
            did.failed = true
            did.line = call.label + (element.map { " (\(HandsStepText.named($0)))" } ?? "") + ": failed (\(error.message))"
            if error.refused { status(error.message) }
        } catch {
            if did.changed { acted(action, run, partly: true) }   // he was stopped in the middle of it
            throw error
        }
        return did
    }

    /// For the record of what he did, which is all that he and the chat know of it afterwards. So it says that he asked, or
    /// he confesses to having sent something without a word.
    private func acted(_ action: HandsAction, _ run: HandsRun, partly: Bool = false) {
        run.acted.append(HandsDoing.phrase(action, element: element(of: action, run)) + (run.hit.map { " " + $0.clipped(40).named } ?? "")
            + (run.allowed ? tr(" (asked first: the user said yes)", " (сначала спросил: пользователь ответил «да»)") : "") + (partly ? tr(" (cut short)", " (не до конца)") : ""))
    }

    private func execute(_ action: HandsAction, _ run: HandsRun, _ did: inout Did) async throws {
        did.changed = !action.isLook
        switch action {
        case .plan, .ask, .show, .screenshot: did.wantShot = true
        case .click, .move, .drag, .scroll:
            try await desktop.perform(action, in: run.app)
            did.wantShot = true   // it went by a point on the last picture
        case .pressElement(let id):
            try await desktop.perform(action, in: run.app)
            did.line = "pressed \(element(of: action, run).map(HandsStepText.named) ?? "#\(id)")"
        case .typeInto, .type, .key, .holdKey:
            try await uncut(action, run) { [desktop] in try await desktop.perform(action, in: run.app) }
            if let text = action.text { run.typed = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last.map { String(String($0).oneLine.suffix(20)) } }
            if case .typeInto(let id, let text, _) = action { did.line = "typed \(text.clipped(300).jsonQuoted) into \(element(of: action, run).map(HandsStepText.named) ?? "#\(id)")" }
        case .open(let target):
            guard let place = run.opening else { throw HandsError("there is nothing to open") }
            let before = desktop.frontApp()
            if let app = try await desktop.open(place) {
                run.app = app
                run.left = before
            }
            try? await pause(pauses.afterOpen)   // it is open, whoever stops him now
            did.line = "opened \(target)"
        case .quitApp(let name):
            guard let app = run.quitting else {
                did.line = "\(name) isn't open"
                did.changed = false
                return
            }
            guard desktop.quit(app) else { throw HandsError("\(app.name) did not take the request to quit") }
            if run.app?.isSame(as: app) == true { run.app = nil }   // done with it: the task goes on in whatever comes forward
            did.line = "quit \(app.name)"
        case .zoom(let region): did.zoom = try await capture(region)
        case .wait(let seconds): try await uncut(action, run) { try await self.pause(seconds) }
        }
    }

    /// Carries out what takes a while, or throws because the user came in between.
    private func uncut(_ action: HandsAction, _ run: HandsRun, _ work: @escaping @MainActor () async throws -> Void) async throws {
        let acts = desktop.user.acts
        do { try await lasting(run, hands: !action.isLook, work).get() } catch is CancellationError {
            try checkpoint(run)
            throw HandsError("\(astray(run, since: acts) ?? "the user came in between"), so it was cut short; look again first", partly: !action.isLook)
        }
    }

    /// The element of the list an action names.
    func element(of action: HandsAction, _ run: HandsRun) -> HandsElement? {
        switch action {
        case .pressElement(let id), .typeInto(let id, _, _): return run.list.elements.indices.contains(id - 1) ? run.list.elements[id - 1] : nil
        default: return nil
        }
    }

    /// The running app someone called `name`: "chrome" is Google Chrome.
    func running(_ name: String) -> HandsApp? {
        AppMatch.pick(name, among: desktop.runningApps().map { ($0.name, $0) }, whole: true)
    }
}
