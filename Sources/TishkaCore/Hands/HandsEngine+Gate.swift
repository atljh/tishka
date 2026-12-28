import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// What an action would land on, as it was when it was judged.
struct HandsScene: Equatable {
    var target = HandsTarget()
    /// What a drag picks up.
    var source: HandsTarget?
    /// What has the keyboard, for a press that acts on that: a menu item, a paste, a click that may open the address in it.
    var focus: HandsTarget?
    /// The button that a Return would press.
    var button: HandsTarget?
    /// The app the task works in.
    var app: HandsApp?
    /// The window it is in, when that is not the front one.
    var behind: String?
    /// What a paste would put in, and whether he copied that himself in this task.
    var clip: HandsClipboard?
    var copied = false

    /// Everything it has to do with.
    var touched: [HandsTarget] {
        [target, source, focus, button, app.map { HandsTarget(app: $0.name, appID: $0.bundleID) }].compactMap { $0 }
    }

    /// The app something is in: its own, or where it names none, the one the task works in.
    func app(of target: HandsTarget?) -> HandsApp? { target?.app.map { HandsApp(name: $0, bundleID: target?.appID) } ?? app }

    /// A drag out of one app into another.
    var crossesApps: Bool {
        guard let source, let from = app(of: source), let to = app(of: target) else { return false }
        return !from.isSame(as: to)
    }
}

// The gate: the risk rules wired in front of every action, so that asking first never depends on
// the model remembering to. The model's own question is for what the rules cannot see: a yes to it
// answers nothing here, because the model chose its words, and a page can choose the model's.
extension HandsEngine {
    /// true: go ahead. false: the user said no. Throws `HandsError` when it must not run, ever or before a fresh look.
    func gate(_ action: HandsAction, _ run: HandsRun) async throws -> Bool {
        // The model was offered nothing else. Should that ever change, nothing else gets through here either.
        guard !run.showing || action.isLook else { throw HandsError("here you only show; the user presses") }
        // He points first, so that a question is about what the drop shows. Nothing waits for the drop: it follows his hand.
        lap("gate")
        let spot = self.spot(of: action, run)
        if let spot { desktop.point(at: spot) }
        if !action.isLook || spot != nil { try await yield(run) }   // only to move the pointer takes it out of their hand as well
        lap("yielded")
        let scene = try await look(action, run)
        lap("looked")
        if case .click(_, .left, _, _) = action { run.hit = RiskRules.pressedTitle(scene.target) } else { run.hit = nil }

        var verdict = try await judge(action, scene, run)
        var waited = false
        if case .decide(let description, let fallback) = verdict {
            verdict = run.checks ? await quickCheck(description, fallback, run) : .ask(fallback)
            waited = true
        }
        if case .refuse(let reason) = verdict { throw HandsError(reason, refused: true) }
        var app: HandsApp?
        if case .ask(let question) = verdict {
            guard try await ask(question, run) else { return false }
            (waited, app, run.allowed) = (true, run.app, true)
        }
        // Thinking and answering take time. What was judged must still be what is there.
        if waited {
            try await yield(run)   // the hand that pressed Allow is still on the mouse
            // They may have answered from another app. The yes was for this one.
            if let app, desktop.frontApp().map(app.isSame) != true {
                run.leaving = desktop.frontApp()
                _ = await desktop.activate(app)
            }
            if try await look(action, run) != scene { throw HandsError("the screen changed meanwhile; look again first") }
        }

        if case .typeInto(let id, let text, let place) = action {
            // An app can say that it moved the keyboard and not do it, and then the text goes wherever the keyboard was.
            try await desktop.focus(element: id, at: place)
            try await until(pauses.settle) { await self.desktop.hasKeyboard(element: id) }
            var now = try await look(.type(text), run)
            (now.behind, now.target.element) = (scene.behind, scene.target.element)
            guard await desktop.hasKeyboard(element: id), now == scene else { throw HandsError("the keyboard did not move to #\(id): click it, then use type") }
        }
        try checkpoint(run)   // a disk that has to wake up answers late which app would open a file
        run.copies = RiskRules.copies(action, scene.target)
        return true
    }

    /// What the rules say about it, before anyone is asked.
    private func judge(_ action: HandsAction, _ scene: HandsScene, _ run: HandsRun) async throws -> Verdict {
        switch action {
        case .open(let text):
            let place = try await locate(text)
            run.opening = place
            switch place {
            case .url(let url): return run.own ? .allow : OpenRules.link(url)
            case .path(let path):
                let opener = await desktop.opener(of: path)
                return await offMain { [home] in OpenRules.check(path: path, home: home, opener: opener) }
            }
        case .quitApp(let name):
            // Asked under the app's real name. One that is not open needs no question, and neither does the user's own word.
            run.quitting = running(name)
            return run.own ? .allow : run.quitting.map { .ask(tr("Quit \($0.name)?", "Закрыть \($0.name)?")) } ?? .allow
        default:
            return RiskRules.check(action, scene, own: run.own)
        }
    }

    /// What it would land on right now. Throws when the keyboard, or the app in front, is not what this step was thought out for.
    private func look(_ action: HandsAction, _ run: HandsRun) async throws -> HandsScene {
        var scene = HandsScene(app: run.app)
        switch action {
        // An instant "open Safari" or "quit Mail" works in no app, so none can be the wrong one.
        case .open where run.app == nil, .quitApp where run.app == nil: return scene
        default: break
        }
        if action.usesKeyboard, !(await desktop.freeKeyboard()) { throw keyboardKept }
        try inFront(run)
        var seen: HandsTarget?
        switch action {
        case .click(let at, _, _, _): seen = try await rest(at)
        case .drag(let at, _, _): try await hover(at)
        default: break
        }
        // Behind the hover, the focus and the question, which are not its doing, and before what is judged is looked at.
        if run.closes { (run.sight, seen) = (await sight(), nil) }   // that takes a while

        switch action {
        case .pressElement(let id), .typeInto(let id, _, _):
            guard var now = await desktop.inspect(element: id) else { throw HandsError("#\(id) is not there any more; look again first") }
            // Once in some thousands of presses an app leaves out the name it has just told him.
            if now.name == nil, element(of: action, run)?.name != nil {
                try await until(pauses.hover) {
                    if let again = await self.desktop.inspect(element: id) { now = again }
                    return now.name != nil
                }
            }
            scene.target = now
            // He may not see a window behind the front one at all, so a question names it. What has the keyboard is in none of
            // those: a name that is being changed in the Finder is a window of its own.
            if let element = element(of: action, run), run.list.windows.indices.contains(element.window), case let window = run.list.windows[element.window],
               !window.front, !window.menuBar, !(await desktop.hasKeyboard(element: id)) {
                scene.behind = window.app + (window.title.isEmpty ? "" : " · \(window.title.jsonQuoted)")
            }
        case .click(let at, _, _, _):
            if seen == nil { seen = await desktop.inspect(at: at) }
            lap("target")
            scene.target = seen ?? HandsTarget()
            // A nameless part of what was to be pressed (`clickSpot`) goes by the name of the whole.
            if scene.target.name == nil, let id = run.clicksFor { scene.target.name = await desktop.inspect(element: id)?.name }
        case .drag(let from, let to, _):
            scene.target = await desktop.inspect(at: to) ?? HandsTarget()
            scene.source = await desktop.inspect(at: from) ?? HandsTarget()
        case .type, .key, .holdKey:
            if let menu = await desktop.openMenu() { scene.target = menu } else { scene.target = await desktop.inspect(at: nil) ?? HandsTarget() }
            run.keyboard = scene.target
        default:
            return scene
        }
        let pastes = RiskRules.pastes(action, scene.target)
        if !action.usesKeyboard, scene.source == nil {
            // A paste and a menu item act on what has the keyboard, and a click may open the address that stands there.
            scene.focus = await desktop.inspect(at: nil) ?? HandsTarget()
            run.keyboard = scene.focus
            if !pastes, scene.target.role != "AXMenuItem", !RiskRules.mayOpen(scene) { scene.focus = nil }
        }
        // In a box of several lines, or in a menu, a Return is not the window's business.
        if action.pressesReturn, !["AXTextArea", "AXMenuItem"].contains(scene.target.role) { scene.button = await desktop.defaultButton() }
        // Only a Return or a shortcut sends what stands there.
        if action.combo == nil, !action.pressesReturn { scene.target.value = nil; scene.source?.value = nil }
        if pastes {
            // Its text only where a question shows it: reading it is something the system may tell the user about.
            var clip = await desktop.clipboard(reading: scene.touched.contains { RiskRules.place($0) != nil })
            // One more than a question holds is enough to refuse it.
            clip.text = clip.text.map { String(String.UnicodeScalarView($0.unicodeScalars.prefix(HandsLimits.questionScalars + 1))) }
            scene.copied = clip.isText && clip.change == run.copied
            scene.clip = clip
        }
        try inFront(run)   // looking takes a second when an app hangs, and that is when people go elsewhere
        return scene
    }

    /// The pointer goes there before he looks: a row that shows its buttons only then has "Delete" under it by the time of the click.
    private func hover(_ at: CGPoint) async throws {
        if desktop.hover(at: at) { try await pause(pauses.hover) }
    }

    /// The same before a click. Over a control that shows nothing more under the pointer it is brief, if that is still the same
    /// one once the pointer has got to the app.
    /// - Returns: what lies there now, if he has just looked.
    private func rest(_ at: CGPoint) async throws -> HandsTarget? {
        lap("freed")
        let before = desktop.isPointer(at: at) ? nil : await desktop.inspect(at: at)
        lap("before")
        guard desktop.hover(at: at) else { return nil }
        let moved = clock.now
        func pause(until rested: TimeInterval) async throws { try await self.pause(min(rested, rested - clock.now.timeIntervalSince(moved))) }
        // Something else may come up anywhere but there: a row shows its buttons only under the pointer, a tab its ×, an item
        // its submenu, and a page anything: "Following" becomes "Unfollow".
        if let before, before.element != nil, RiskRules.plainControls.contains(before.role ?? ""), !(await desktop.isInPage(at: at)) {
            lap("no page")
            try await pause(until: pauses.click)
            lap("rested")
            let now = await desktop.inspect(at: at)
            lap(now == before ? "same" : "other")
            if now == before { return now }
        }
        try await pause(until: pauses.hover)
        return nil
    }

    /// Throws when the task is over, or when the user has gone to another app than the one this step was thought out for,
    /// or has said something more.
    private func inFront(_ run: HandsRun) throws {
        try checkpoint(run)
        if let astray = self.astray(run, since: max(run.acts, run.agreed)) { throw HandsError("\(astray); look again first") }
    }

    /// Where on the screen it happens, in pt. nil: nowhere, or wherever the pointer already is.
    private func spot(of action: HandsAction, _ run: HandsRun) -> CGPoint? {
        switch action {
        case .click(let at, _, _, _), .move(let at), .drag(let at, _, _): return at
        case .scroll(let at, _, _, _): return at
        default: return element(of: action, run).flatMap { $0.frame == .zero ? nil : $0.center }   // in a menu that is closed
        }
    }

    /// The user has said or done something since he looked, or another app than the task's own is in front, which is their
    /// doing too.
    /// - Parameter acts: how much they had done by then.
    func astray(_ run: HandsRun, since acts: Int) -> String? {
        if run.added.count > run.known { return "the user said something more" }
        if desktop.user.acts != acts { return "the user clicked or typed" }
        if desktop.screenSize != run.display { return "the display changed" }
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
    func locate(_ text: String) async throws -> OpenPlace {
        func real(_ path: String) async -> OpenPlace { .path(await offMain { [home] in OpenRules.real(path, home: home) }) }
        switch await offMain({ [home] in OpenRules.target(text, home: home) }) {
        case .url(let url):
            // Somebody has an app called "draw.io".
            if !text.contains("/"), let path = await desktop.locateApp(text), AppMatch.isCalled(text, path) { return await real(path) }
            return .url(url)
        case .path(let path): return .path(path)
        case .app(let name):
            switch await place(of: name) {
            case .path(let path): return await real(path)
            case let site?: return site
            case nil: throw HandsError(tr("I couldn't find an app called \(name.clipped(60)).", "Я не нашёл приложение «\(name.clipped(60))»."))
            }
        }
    }

    /// Where the app of that name is, or the page of System Settings, or the site that everybody calls by it. The app comes
    /// before a site only if it is called just that: "Google" is not Google Chrome.
    func place(of name: String) async -> OpenPlace? {
        if let page = OpenRules.settings(name) { return .url(page) }
        let path = await desktop.locateApp(name)
        if let site = OpenRules.sites[AppMatch.flat(name)], path.map({ AppMatch.isCalled(name, $0) }) != true { return .url(site) }
        return path.map { .path($0) }
    }

    // MARK: - Asking

    /// The only way a question reaches the user: whole, with everything in it to be seen, or not at all.
    /// He has two minutes, and never longer than the task. false: he said no, or nothing. Throws when he said something else.
    /// - Parameters:
    ///   - run: nil for a Mac command, which no task stands behind.
    ///   - settled: the user has done what it asks about, which is a yes.
    func ask(_ question: String, _ run: HandsRun?, unless settled: (@MainActor () -> Bool)? = nil) async throws -> Bool {
        guard question.fitsAQuestion else { throw HandsError(RiskRules.tooLong, refused: true) }
        let question = question.visible
        run?.push = nil   // who comes forward while the user thinks about it is theirs
        let deadline = min(run?.deadline ?? .distantFuture, clock.now.addingTimeInterval(HandsLimits.answerSeconds)), before = desktop.user
        var watch: Task<Void, any Error>?
        let answer = await questions.ask(until: deadline, clock: clock) { id in
            post(IslandEvent(session: SessionID.hands, mood: .needsYou, text: question, confirm: ConfirmRequest(id: id, deadline: deadline)))
            // ponytail: polled, only while this question is up.
            watch = settled.map { settled in
                Task { [clock, questions] in
                    while !settled() { try await clock.sleep(until: clock.now.addingTimeInterval(HandsLimits.frontPoll)) }
                    questions.resolve(id, true)
                }
            }
        }
        watch?.cancel()
        if run?.own != false { closeCard() }   // a task's next status line closes it, or its last word does
        if let run { try checkpoint(run) }
        guard let allowed = answer else { throw HandsError("the user said something more; look again first") }
        if allowed {
            let acts = desktop.user.acts - before.acts
            run?.agreed = desktop.user.acts
            // A yes by keys has changed nothing on the screen: what he thought out for after it still holds.
            if acts <= 2, acts == desktop.user.signs - before.signs { run?.acts += acts }
        }
        status(allowed ? tr("Thanks, going ahead", "Спасибо, продолжаю") : tr("OK, not doing that", "Хорошо, не буду"))
        return allowed
    }

    /// Allow, or a question. Whatever goes wrong means the question.
    private func quickCheck(_ description: String, _ fallback: String, _ run: HandsRun) async -> Verdict {
        let request = QuickCheck.request(description: description, asked: ([run.asked] + run.added).joined(separator: "\n"), task: run.task, app: run.app?.name ?? "none",
                                         window: run.list.windows.first(where: \.front)?.title ?? "", recent: run.history.forQuickCheck)
        let reply = try? await run.llm.complete(request)
        guard let reply, reply.stop == .end, QuickCheck.parse(reply.text) == false else { return .ask(fallback) }
        return .allow
    }
}
