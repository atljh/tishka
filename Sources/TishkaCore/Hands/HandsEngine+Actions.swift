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
        var noted = false
        for raw in calls {
            try checkpoint(run)
            let call: HandsCall
            do {
                call = try HandsAction.parse(name: raw.name, arguments: raw.arguments, screen: run.screen, elements: run.list.elements.count)
            } catch let rejection as HandsRejection {
                run.grant = ""   // an Allow is spent on the next thing the model tries, whatever comes of it
                let did = Did(line: "\(rejection.label): failed (\(rejection.reason))",
                              risk: HandsStepText.riskLine(tool: rejection.tool, action: nil, failed: true), failed: true)
                run.history.did(step: run.step, did.line, risk: did.risk)
                done.append(did)
                break
            }
            if !call.say.isEmpty {
                if !noted { run.history.note(step: run.step, call.say) }
                noted = true
                note(call.say, run)
            }
            let did = try await perform(call, run)
            run.history.did(step: run.step, did.line, risk: did.risk)   // at once: the quick check reads the step so far
            done.append(did)
            if did.failed || did.endsStep { break }
        }
        return done
    }

    /// One validated action: through the gate, then onto the Mac.
    func perform(_ call: HandsCall, _ run: HandsRun) async throws -> Did {
        let action = call.action
        work(WorkStatus(doing: HandsDoing.phrase(action, element: element(of: action, run)), task: run.task, step: run.step))
        var did = Did(line: "\(call.label): ok", risk: "")
        switch action {
        case .plan(let steps):
            run.plan = steps
            did.line = "wrote the plan"
        case .ask(let question):
            let allowed = await ask(question, until: run.deadline)
            try checkpoint(run)
            run.grant = allowed ? question : ""
            status(allowed ? thanks : declinedLine)
            did.line = "asked \(question.jsonQuoted): the user \(allowed ? "allowed it" : "said no, do not do it")"
            did.risk = HandsStepText.riskLine(tool: action.tool, action: action, failed: false, allowed: allowed)
            did.endsStep = !allowed   // a no is a no for everything the model wrote after the question
            return did
        default:
            do {
                switch try await gate(call, run) {
                case .go: try await execute(action, run, &did)
                case .no(let reason, let why):
                    did.declined = why == .declined
                    if why == .refused { did.refused = reason }
                    throw HandsError(reason)
                }
            } catch let error as HandsError {
                did.failed = true
                did.line = "\(call.label): failed (\(error.message))"
            }
        }
        if !did.failed, did.changed {
            run.acted.append(HandsDoing.phrase(action, element: element(of: action, run)) + (run.hit.map { tr(" “\($0.clipped(40))”", " «\($0.clipped(40))»") } ?? ""))
        }
        did.risk = HandsStepText.riskLine(tool: action.tool, action: action, failed: did.failed)
        return did
    }

    private func execute(_ action: HandsAction, _ run: HandsRun, _ did: inout Did) async throws {
        func pt(_ px: CGPoint) -> CGPoint { CGPoint(x: Double(px.x) * run.scale, y: Double(px.y) * run.scale) }
        did.changed = !action.isLook
        switch action {
        case .plan, .ask, .screenshot:
            did.wantShot = action == .screenshot
        case .pressElement(let id):
            try await desktop.perform(.press(element: id))
            did.line = "pressed #\(id)"
        case .typeInto(let id, let text):
            try await desktop.perform(.focus(element: id))
            try await desktop.perform(.type(text))
            did.line = "typed \(text.clipped(300).jsonQuoted) into #\(id)"
        case .open(let target):
            guard let place = run.opening else { throw HandsError("there is nothing to open") }
            if let app = try await desktop.open(place) { run.app = app }
            try await pause(pauses.afterOpen)
            did.line = "opened \(target)"
        case .quitApp(let name):
            guard let app = running(name) else {
                did.line = "\(name) isn't open"
                did.changed = false
                return
            }
            guard desktop.quit(app) else { throw HandsError("\(app.name) did not take the request to quit") }
            did.line = "quit \(app.name)"
        case .click(let at, let button, let count, let modifiers):
            try await desktop.perform(.click(at: at.map(pt) ?? desktop.pointer, button: button, count: count, modifiers: modifiers))
            did.pixels = at != nil
        case .move(let to):
            try await desktop.perform(.move(to: pt(to)))
            did.pixels = true
        case .drag(let from, let to, let modifiers):
            try await desktop.perform(.drag(from: pt(from), to: pt(to), modifiers: modifiers))
            did.pixels = true
        case .scroll(let at, let direction, let amount, let modifiers):
            try await desktop.perform(.scroll(at: at.map(pt) ?? desktop.pointer, direction: direction, amount: amount, modifiers: modifiers))
            did.pixels = at != nil
        case .type(let text):
            try await desktop.perform(.type(text))
        case .key(let combo, _, let repeats):
            try await desktop.perform(.key(combo, repeats: repeats))
        case .holdKey(let combo, _, let seconds):
            try await desktop.perform(.hold(combo, seconds: seconds))
        case .zoom(let px):
            did.zoom = try await capture(CGRect(origin: pt(px.origin), size: CGSize(width: Double(px.width) * run.scale, height: Double(px.height) * run.scale)))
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

    var thanks: String { tr("Thanks, going ahead", "Спасибо, продолжаю") }
    var declinedLine: String { tr("OK, not doing that", "Хорошо, не буду") }
}
