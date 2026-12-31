import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The app in front and what is in its windows, at one moment.
struct HandsSight: Equatable {
    var app: HandsApp?
    var windows: [HandsWindow] = [], elements: [HandsElement] = []
}

// Carrying out what the model asked for: validate, say what is happening, pass the gate, act.
extension HandsEngine {
    /// The tool calls of one reply, strictly in order. The first one that fails ends the step: the
    /// model wrote the rest without knowing that.
    func perform(_ calls: [LLMToolCall], _ run: HandsRun) async throws -> [Did] {
        var done: [Did] = []
        var noted = false, ran = false
        var last: HandsAction?   // what he has just done, as far as it may not show yet
        var latest: (action: HandsAction, before: HandsSight?)?   // the last thing he did, and how it looked before that
        // A wait that begins a reply is for what the model has not seen yet: it may have come while that was thinking.
        run.unwaited = HandsSight(app: desktop.frontApp(), windows: run.list.windows, elements: run.list.elements)
        run.turnsPage = false
        func note(_ did: Did, _ risk: String?) {
            run.history.did(step: run.step, did.line, risk: risk)   // at once: the quick check reads the step so far
            Log.info("hands: step \(run.step): \(risk ?? "asked the user")")   // a fixed line of ours, with nothing from the screen or the model
            done.append(did)
        }
        for (index, raw) in calls.enumerated() {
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
            if case .done(let result) = call.action {
                var shown = !ran   // of what he has asked or waited for in this reply the model has seen nothing yet
                if let latest { shown = try await shows(latest.action, since: latest.before) }
                var not = shown ? nil : "the screen does not show what you did last: look at it first"
                // That took up to a second. Another app in front is no reason: a link may have brought it there.
                if run.added.count > run.known || desktop.user.acts != run.acts { not = "the user said or did something: look again first" }
                if let not { note(Did(line: "done: not yet (\(not))", failed: true), "done: failed") } else { run.result = result }
                break
            }
            if let last { try await settle(after: last, before: call.action, run) }
            ran = true
            // What it looked like matters only for the last thing before "done".
            run.closes = !call.action.isLook && calls.dropFirst(index + 1).first { !HandsTools.looks.contains($0.name) }?.name == "done"
            run.sight = nil   // the gate takes it as it looks
            if run.closes, last != nil { try await pause(pauses.settle) }   // what the one before did is not to pass for its doing
            // What he waits for may have come by the time he begins to: he has to know how it looked before.
            let next = calls.indices.contains(index + 1) ? calls[index + 1].name : nil
            if !call.action.isLook {
                run.unwaited = next == "wait" ? await sight() : nil
                run.turnsPage = call.action.turnsPage || element(of: call.action, run)?.role == "AXLink"
            }
            let did = try await perform(call, run)
            if let began = run.began, did.changed {
                Log.info("hands: first action done \(milliseconds(since: began)) ms into the task")
                run.began = nil
            }
            last = did.changed ? did.action : nil
            if !call.action.isLook { latest = (did.action ?? call.action, did.changed ? run.sight : nil) }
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
    func perform(_ call: HandsCall, _ run: HandsRun) async throws -> Did {
        let element = element(of: call.action, run)
        var action = call.action
        doing(phrase(action, run), run)
        var did = Did(line: "\(call.label): ok")
        do {
            action = try await reachable(action, run)
            did.action = action
            if action != call.action, let element { did.line = "clicked \(HandsStepText.named(element))" }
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
            case .chess(let board): return try await chess(board, call, run)
            default:
                run.allowed = false
                guard try await gate(action, run) else {
                    did.declined = true
                    throw HandsError("the user said no; do not try it another way")
                }
                let before = run.copies ? await desktop.clipboard(reading: false).change : nil
                let push = (acts: desktop.user.acts, running: desktop.runningApps(), fresh: true)
                if !action.isLook { (run.push, run.clicks) = (nil, desktop.user.clicks) }
                try await execute(action, run, &did)
                if action != call.action { (did.wantShot, run.hit) = (false, run.hit ?? element?.label) }
                if run.allowed { did.line += " (asked first: the user said yes)" }
                if action.bringsForward { run.push = push }
                if let before {
                    var after = before
                    let picture = action.combo?.normalized == RiskRules.pictureKey
                    // It is copied, whoever stops him now.
                    try? await until(picture ? HandsLimits.coming : pauses.settle) {
                        after = await self.desktop.clipboard(reading: false).change
                        return after != before
                    }
                    if after != before { run.copied = after } else if picture {
                        throw HandsError("no picture of the screen came onto the clipboard")   // and what is on it is something else
                    }
                }
            }
            if did.changed { acted(action, run) }
        } catch let error as HandsError {
            if error.partly { acted(action, run, partly: true) }
            (did.failed, did.error) = (true, error)
            did.line = call.label + (element.map { " (\(HandsStepText.named($0)))" } ?? "") + ": failed (\(error.message))"
            if error.refused { status(error.message) }
        } catch {
            if did.changed { acted(action, run, partly: true) }   // he was stopped in the middle of it
            throw error
        }
        return did
    }

    /// A press as it reaches what it is meant for. What offers none gets a click: a label, the name of a row, a file, a page in
    /// Chrome. Some of them say that they were pressed when nothing has happened.
    func reachable(_ action: HandsAction, _ run: HandsRun) async throws -> HandsAction {
        run.clicksFor = nil
        guard case .pressElement(let id) = action, element(of: action, run)?.takesClicks == true, let at = try await desktop.clickSpot(of: id) else { return action }
        run.clicksFor = id
        return .click(at: at, button: .left, count: 1, modifiers: [])
    }

    /// What the last action did has to show before the next is judged: a space goes to the button that Tab has moved to, and
    /// not to the text it left. That takes milliseconds where it can be seen, and a quarter of a second where nobody can tell.
    func settle(after last: HandsAction, before next: HandsAction, _ run: HandsRun) async throws {
        let before = run.keyboard
        switch last {
        case .type(let text), .typeInto(_, let text, _):
            // Keys are taken in their order. Whatever comes another way could overtake the last of them.
            if case .type(let more) = next, !more.contains("\n") { return }
            guard let end = text.split(whereSeparator: \.isNewline).last.map({ String($0.suffix(20)) }) else { return try await pause(pauses.settle) }
            try await until(pauses.settle) {
                let now = await self.desktop.inspect(at: nil)?.value
                return now != before?.value && now?.contains(end) == true
            }
        case .key(let combo, _) where before?.isText == true && RiskRules.stays(combo) && next.usesKeyboard && !next.pressesReturn: return
        case .key, .holdKey, .click, .pressElement:
            // An element is asked again, and a click looks for itself. Only a key goes wherever the keyboard is by then.
            if !last.usesKeyboard, !next.usesKeyboard {
                // A click is still on its way: what is judged now may be what it takes away. The pointer needs longer to get elsewhere.
                guard case .click(let there, _, _, _) = last else { return }
                if case .click(let at, _, _, _) = next, at != there { return }
                return try await pause(pauses.click)
            }
            try await until(pauses.settle) {
                guard let now = await self.desktop.inspect(at: nil) else { return false }
                return now.element != before?.element || now.role != before?.role || now.name != before?.name
            }
        case .open: return   // that has waited already
        default: try await pause(pauses.settle)   // what was scrolled or dragged may still be moving
        }
    }

    /// How the screen looks right now, told as cheaply as can be. nil: nobody can tell.
    func sight() async -> HandsSight? {
        guard let app = desktop.frontApp() else { return HandsSight() }
        if NeverRead.matches(app) { return nil }
        let screen = await desktop.elements(of: app, .again)
        return screen.silent ? nil : HandsSight(app: app, windows: screen.windows, elements: screen.elements)
    }

    /// Until the screen has changed and then kept still, and never longer than the model asked for: how long a page takes it
    /// can only guess. Where nothing changes, or something always moves, that is the time.
    /// After what may turn a page only another title counts: the suggestions under an address close long before its server answers.
    // ponytail: a page that comes under the title of the last one takes the full time, and after any other action any change
    // will do. Whoever waits for longer than `settling` waits for something of its own, a download or a build, and a quiet
    // screen says nothing about that.
    /// - Returns: whether it has settled.
    private func wait(_ seconds: TimeInterval, since before: HandsSight?, _ run: HandsRun) async throws -> Bool {
        /// Another app in front may be the user's doing: that it came is seen, and what is in it is not read.
        func look() async -> HandsSight? {
            if let front = desktop.frontApp(), run.app?.isSame(as: front) != true { return HandsSight(app: front) }
            return await sight()
        }
        guard seconds <= HandsLimits.settling else {
            try await pause(seconds)
            return false
        }
        let end = clock.now.addingTimeInterval(seconds)
        var last = before, changed: Date?
        if last == nil { last = await look() }
        let title = last?.windows, turnsPage = run.turnsPage
        // Counted as well as timed: the clock may be set back.
        for _ in 0...Int(seconds / HandsLimits.comingPoll) {
            let left = end.timeIntervalSince(clock.now)
            if left <= 0 { return false }
            try await pause(min(left, HandsLimits.comingPoll))
            // Who does not answer is busy, and that is not still.
            guard let now = await look() else { changed = changed.map { _ in clock.now }; continue }
            if now != last {
                if last != nil { changed = clock.now }
                last = now
            } else if let changed, clock.now.timeIntervalSince(changed) >= HandsLimits.still, !turnsPage || now.windows != title { return true }
        }
        return false
    }

    /// Whether the last thing he did can be seen by now. Only then is a task over that the model has called done without
    /// another look; and not when an app has come up with a question of its own.
    // ponytail: any change to what the list says will do, a clock in the window too. What has to show only the model knew.
    private func shows(_ last: HandsAction, since before: HandsSight?) async throws -> Bool {
        guard let before else { return false }
        for _ in 0...Int(HandsLimits.showing / HandsLimits.comingPoll) {
            let there = if case .quitApp(let name) = last { running(name) == nil } else { await sight().map { $0 != before } == true }
            if there {
                if last.text != nil, !last.pressesReturn { return true }
                try await pause(pauses.settle)   // a question takes a moment to come up
                return await desktop.defaultButton() == nil
            }
            try await pause(HandsLimits.comingPoll)
        }
        return false
    }

    /// For the record of what he did, which is all that he and the chat know of it afterwards. So it says that he asked, or
    /// he confesses to having sent something without a word.
    private func acted(_ action: HandsAction, _ run: HandsRun, partly: Bool = false) {
        run.acted.append(phrase(action, run) + (run.hit.map { " " + $0.clipped(40).named } ?? "")
            + (run.allowed ? tr(" (asked first: the user said yes)", " (сначала спросил: пользователь ответил «да»)") : "") + (partly ? tr(" (cut short)", " (не до конца)") : ""))
    }

    private func execute(_ action: HandsAction, _ run: HandsRun, _ did: inout Did) async throws {
        did.changed = !action.isLook
        switch action {
        case .plan, .ask, .done, .show, .chess, .screenshot: did.wantShot = true
        case .click, .move, .drag, .scroll:
            try await desktop.perform(action, in: run.app)
            did.wantShot = true   // it went by a point on the last picture
        case .pressElement(let id):
            try await desktop.perform(action, in: run.app)
            did.line = "pressed \(element(of: action, run).map(HandsStepText.named) ?? "#\(id)")"
        case .typeInto, .type, .key, .holdKey:
            try await uncut(action, run) { [desktop] in try await desktop.perform(action, in: run.app) }
            if action.combo?.normalized == "cmd+a", try await isCorrected(run) {
                try await uncut(action, run) { [desktop] in try await desktop.perform(action, in: run.app) }
                try await until(pauses.settle) { await self.desktop.isAllSelected() != false }
            }
            if let text = action.text { run.typed = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last.map { String(String($0).oneLine.suffix(20)) } }
            if case .typeInto(let id, let text, _) = action { did.line = "typed \(text.clipped(300).jsonQuoted) into \(element(of: action, run).map(HandsStepText.named) ?? "#\(id)")" }
        case .open(let target):
            guard let place = run.opening else { throw HandsError("there is nothing to open") }
            try await open(place, run)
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
        case .wait(let seconds):
            let before = run.unwaited
            run.unwaited = nil   // the next wait is for something else
            let start = clock.now
            var settled = false
            try await uncut(action, run) { settled = try await self.wait(seconds, since: before, run) }
            Log.info("hands: waited \(milliseconds(since: start)) of \(Int(seconds * 1000)) ms, \(settled ? "the screen has settled" : "the full time")")
            did.wantShot = true   // whoever waits wants to see what came of it, and would ask for the picture with a request of its own
        }
    }

    /// Waits until ⌘A has selected the text. An app corrects the last word when the cursor leaves it, "hello" to "Hello", and then
    /// nothing is selected any more. true: it has done that, and has nothing left to correct when the key comes once more.
    private func isCorrected(_ run: HandsRun) async throws -> Bool {
        guard let before = run.keyboard, before.isText else { return false }
        var corrected = false
        try await until(pauses.settle) {
            if await self.desktop.isAllSelected() != false { return true }
            let now = await self.desktop.inspect(at: nil)
            corrected = now?.element == before.element && now?.value != before.value
            return corrected
        }
        return corrected
    }

    /// Opens it, and waits until there is something there to work with: the app in front, and something new in it that has the
    /// keyboard.
    private func open(_ place: OpenPlace, _ run: HandsRun) async throws {
        let before = desktop.frontApp(), focus = await desktop.inspect(at: nil), app = try await desktop.open(place)
        if let app { (run.app, run.left) = (app, before) }
        if run.goesNoFurther { return }
        // It is open, whoever stops him now. When a page's server answers nobody can tell.
        guard case .path(let path) = place, let app else { return _ = try? await pause(pauses.afterOpen) }
        if path.lowercased().hasSuffix(".app"), before?.isSame(as: app) == true { return }
        try? await until(pauses.afterOpen) {
            guard self.desktop.frontApp()?.isSame(as: app) == true, let now = await self.desktop.inspect(at: nil) else { return false }
            return now.role != nil && now != focus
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

    /// What he does, as the user reads of it.
    func phrase(_ action: HandsAction, _ run: HandsRun) -> String {
        let element = element(of: action, run), windows = run.list.windows
        return HandsDoing.phrase(action, element: element, window: element.flatMap { windows.indices.contains($0.window) ? windows[$0.window].title : nil } ?? "")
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
