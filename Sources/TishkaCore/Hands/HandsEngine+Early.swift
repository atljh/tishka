import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The first question to the model about a task that is still being said: asked in the pause after what may be its last word.
@MainActor final class HandsEarly {
    /// What the screen was, and what the model was asked about it.
    struct View {
        var app: HandsApp
        var scale: Double, screen: CGSize, display: CGSize
        var text: String
        var shot: HandsShot
        /// Its answer is on its way.
        var reply: Task<LLMReply, any Error>
    }
    let words: [String], said: String, before: String
    var view: Task<View?, Never>?
    var expires: Task<Void, Never>?
    /// The question went out, so it costs something. And an app was woken to be looked at.
    var asked = false, woke = false

    init(_ said: String, before: String) { self.said = said; self.before = before; words = NoiseFilter.words(said) }

    func cancel() {
        expires?.cancel()
        guard let view else { return }
        view.cancel()
        Task { await view.value?.reply.cancel() }
    }
}

// A model takes seconds to answer, and the pause that ends a sentence takes one. He spends it asking: he looks at the screen as
// the first step would and sends the same request, and touches nothing. If the sentence goes on, or the screen is another one by
// the time it is over, the answer is dropped. What it asks for goes through the gate like that of any other step.
extension HandsEngine {
    /// Only for what is a model's beyond doubt, needs no permission first and begins with nothing that he opens by himself.
    /// - Parameter before: what was said last in the chat, as `run` gets it.
    public func early(_ text: String, before: String) async {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard run == nil, obstacle == nil, !said.isEmpty, early?.words != NoiseFilter.words(said), MacCommand.match(said) == nil else { return }
        forgetEarly("the sentence went on")
        let early = HandsEarly(said, before: before), last = looking
        self.early = early
        let view = Task {
            await last?.value
            return Task.isCancelled ? nil : await self.view(early)
        }
        early.view = view
        looking = Task { _ = await view.value }
        early.expires = Task { [clock] in
            try? await clock.sleep(until: clock.now.addingTimeInterval(HandsLimits.earlySeconds))
            guard !Task.isCancelled, self.early === early else { return }
            self.forgetEarly("too old")
        }
        _ = await view.value
    }

    /// Nobody has use for it any more.
    func forgetEarly(_ why: String) {
        guard let early else { return }
        self.early = nil
        early.cancel()
        if early.asked { Log.info("hands: early question dropped, \(why)") }
        // What he woke to look at it goes back to sleep, but not under a task that has begun since.
        Task {
            _ = await early.view?.value
            if early.woke, self.run == nil, self.early == nil { self.desktop.end() }
        }
    }

    private func view(_ early: HandsEarly) async -> HandsEarly.View? {
        let can = await hands(), state = desktop.permissions()
        guard can.hasHands, can.provider.takesEarly, state.accessibility, state.screen, let app = desktop.frontApp(), !NeverRead.matches(app) else { return nil }
        // "Close all the tabs" only reads like the name of an app.
        if let commands = InstantCommand.steps(early.said), await resolve(commands) != nil { return nil }
        if let commands = InstantCommand.opening(early.said), await resolve(commands, byName: true) != nil { return nil }
        let run = HandsRun(task: early.said, asked: early.said, own: false, saying: nil, deadline: clock.now, llm: llm)
        _ = await choose(run)
        run.before = early.before
        run.app = app
        measure(run)
        guard !Task.isCancelled else { return nil }
        run.list = await desktop.elements(of: app, .windows)
        early.woke = run.list.woken
        // Where the list says little it is the picture that counts, and nobody can tell whether that is still the same.
        guard !Task.isCancelled, !run.list.silent, !run.list.woken, run.list.elements.count >= HandsLimits.fewElements, desktop.frontApp() == app,
              let shot = try? await desktop.screenshot(region: nil, side: HandsLimits.screenshotSide), !Task.isCancelled else { return nil }
        fit(run, to: shot)
        let text = stepText(run, picture: true), request = stepRequest(run, text, shot)
        early.asked = true
        Log.info("hands: early question asked")
        return HandsEarly.View(app: app, scale: run.scale, screen: run.screen, display: run.display, text: text, shot: shot,
                               reply: Task { [llm = run.llm] in try await llm.complete(request) })
    }

    /// What was asked early for the first step of this task, if it was the same words about the same screen. He has just
    /// looked at that again, which is what the numbers in the answer count on.
    func takeEarly(_ run: HandsRun) async -> HandsEarly.View? {
        guard let early else { return nil }
        guard !run.showing, early.words == NoiseFilter.words(run.task), early.words == NoiseFilter.words(run.asked), early.before == run.before,
              let view = await early.view?.value, let app = run.app, app == view.app, run.display == view.display else {
            forgetEarly("another app or other words")
            return nil
        }
        let own = (run.scale, run.screen)
        (run.scale, run.screen) = (view.scale, view.screen)
        // The commas may have come only with the last word. The minute may have passed, too: then it is asked again.
        guard stepText(run, picture: true, said: early.said) == view.text else {
            (run.scale, run.screen) = own
            forgetEarly("the screen has changed")
            return nil
        }
        early.expires?.cancel()
        self.early = nil
        Log.info("hands: early question used")
        return view
    }

    // MARK: - What the model is shown

    /// Points on the screenshot, and what they are on the screen.
    func fit(_ run: HandsRun, to shot: HandsShot) {
        guard shot.size.width > 0, shot.size.height > 0 else { return }
        run.screen = shot.size
        run.scale = Double(max(desktop.screenSize.width, desktop.screenSize.height)) / Double(max(shot.size.width, shot.size.height))
    }

    /// - Parameter said: the task as it was heard before its end.
    func stepText(_ run: HandsRun, picture: Bool, said: String? = nil) -> String {
        let secretive = run.app.map(NeverRead.matches) == true
        let table = secretive ? "(none: you never see a password manager, on a screenshot neither)" : HandsStepText.table(run.list, scale: run.scale)
        return HandsStepText.block(task: said ?? run.task, asked: said ?? run.asked, before: run.before, added: run.added, plan: run.plan, history: run.history,
                                   app: run.app?.name ?? "none", screen: run.screen, time: NowNote.time(at: clock.now), table: table, screenshot: picture)
    }

    /// - Parameters:
    ///   - begun: the first look at a task takes more thought than what follows.
    ///   - plans: some small models would plan for ever: whoever has written a plan twice running can only act on it.
    func stepRequest(_ run: HandsRun, _ text: String, _ shot: HandsShot?, zoom: HandsShot? = nil, begun: Bool = false, plans: Int = 0) -> LLMRequest {
        var parts: [LLMPart] = [.text(text)]
        if let shot { parts.append(.jpeg(shot.jpeg)) }
        if let zoom {
            parts += [.text("The zoomed view you asked for, to read from. Points are given on the screenshot of the whole screen, never on this one:"),
                      .jpeg(zoom.jpeg)]
        }
        var request = LLMRequest(tier: .strong, system: run.showing ? HandsTools.guide : HandsTools.system, messages: [.user(parts)],
                                 tools: plans > 1 ? run.tools.filter { $0.name != "plan" } : run.tools, maxTokens: HandsLimits.replyTokens)
        request.effort = begun ? .low : .medium
        request.cacheSystem = true
        return request
    }
}
