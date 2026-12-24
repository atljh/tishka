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
            // The user comes first. The model wrote this about another app than the one he is in now.
            if let astray = self.astray(run) {
                note(Did(line: "\(astray), so nothing more of your reply ran: look again first", failed: true), "another app came to the front: nothing ran")
                break
            }
            let call: HandsCall
            do {
                call = try HandsAction.parse(name: raw.name, arguments: raw.arguments, screen: run.screen, elements: run.list.elements.count)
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
            ran = true
            let did = try await perform(call, run)
            // The answer to the model's own question is not for the quick check: its yes would speak for whatever comes next.
            if case .ask = call.action { note(did, nil) } else {
                note(did, HandsStepText.riskLine(tool: call.action.tool, action: call.action, failed: did.failed))
            }
            if did.failed || did.endsStep { break }
        }
        // While nothing ran, what he did in the step before can still be bringing its app forward.
        if ran { run.mayHaveSwitched = done.contains { $0.changed && !$0.failed } }
        return done
    }

    /// One validated action: through the gate, then onto the Mac.
    private func perform(_ call: HandsCall, _ run: HandsRun) async throws -> Did {
        let action = call.action
        doing(HandsDoing.phrase(action, element: element(of: action, run)), run)
        var did = Did(line: "\(call.label): ok")
        do {
            switch action {
            case .plan(let steps):
                run.plan = steps
                did.line = "wrote the plan"
            case .ask(let question):
                let allowed = try await ask(question, run)
                did.line = "asked \(question.jsonQuoted): the user \(allowed ? "allowed it" : "said no, do not do it")"
                did.endsStep = !allowed   // a no is a no for everything the model wrote after the question
            default:
                guard try await gate(action, run) else { throw HandsError("the user said no; do not try it another way") }
                try await execute(action, run, &did)
            }
        } catch let error as HandsError {
            did.failed = true
            did.line = "\(call.label): failed (\(error.message))"
            if error.refused { status(error.message) }
        }
        if !did.failed, did.changed {
            run.acted.append(HandsDoing.phrase(action, element: element(of: action, run)) + (run.hit.map { " " + $0.clipped(40).named } ?? ""))
        }
        return did
    }

    private func execute(_ action: HandsAction, _ run: HandsRun, _ did: inout Did) async throws {
        did.changed = !action.isLook
        switch action {
        case .plan, .ask, .screenshot:
            did.wantShot = true
        case .pressElement(let id):
            try await desktop.perform(.press(element: id))
            did.line = "pressed #\(id)"
        case .typeInto(let id, let text):
            try await desktop.perform(.type(text))   // the gate has given #n the keyboard
            did.line = "typed \(text.clipped(300).jsonQuoted) into #\(id)"
        case .open(let target):
            guard let place = run.opening else { throw HandsError("there is nothing to open") }
            let before = desktop.frontApp()
            if let app = try await desktop.open(place) {
                run.app = app
                run.left = before
            }
            try await pause(pauses.afterOpen)
            did.line = "opened \(target)"
        case .quitApp(let name):
            guard let app = run.quitting else {
                did.line = "\(name) isn't open"
                did.changed = false
                return
            }
            guard desktop.quit(app) else { throw HandsError("\(app.name) did not take the request to quit") }
            did.line = "quit \(app.name)"
        case .click(let at, let button, let count, let modifiers):
            try await desktop.perform(.click(at: at.map(run.pt) ?? desktop.pointer, button: button, count: count, modifiers: modifiers))
            did.pixels = at != nil
        case .move(let to):
            try await desktop.perform(.move(to: run.pt(to)))
            did.pixels = true
        case .drag(let from, let to, let modifiers):
            try await desktop.perform(.drag(from: run.pt(from), to: run.pt(to), modifiers: modifiers))
            did.pixels = true
        case .scroll(let at, let direction, let amount, let modifiers):
            try await desktop.perform(.scroll(at: at.map(run.pt) ?? desktop.pointer, direction: direction, amount: amount, modifiers: modifiers))
            did.pixels = at != nil
        case .type(let text):
            try await desktop.perform(.type(text))
        case .key(let combo, let repeats):
            try await desktop.perform(.key(combo, repeats: repeats))
        case .holdKey(let combo, let seconds):
            try await desktop.perform(.hold(combo, seconds: seconds))
        case .zoom(let px):
            did.zoom = try await capture(CGRect(origin: run.pt(px.origin), size: CGSize(width: Double(px.width) * run.scale, height: Double(px.height) * run.scale)))
        case .wait(let seconds):
            try await pause(seconds)
        }
    }

    /// The element of the list an action names.
    func element(of action: HandsAction, _ run: HandsRun) -> HandsElement? {
        switch action {
        case .pressElement(let id), .typeInto(let id, _): return run.list.elements.indices.contains(id - 1) ? run.list.elements[id - 1] : nil
        default: return nil
        }
    }

    /// The running app someone called `name`: "chrome" is Google Chrome.
    func running(_ name: String) -> HandsApp? {
        AppMatch.pick(name, among: desktop.runningApps().map { ($0.name, $0) })
    }
}
