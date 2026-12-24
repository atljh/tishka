import Foundation

// Hold a key anywhere, talk, let go: the text lands at the caret.
//
// The key going down starts nothing visible. The microphone opens once it has stayed down for
// `Dictation.micDelay`, and "Dictating" shows once the hold passes `Dictation.holdThreshold`, so a
// tap of the Globe key is just a tap. Letting go ends "Dictating" at once; turning the recording
// into text, tidying it and typing it happen after, in the order the dictations were spoken.
extension VoiceFlow {
    struct Hold {
        /// What was in front when the key went down: the text is styled for it and typed into it.
        var app: FrontApp?
        var since: Date
        /// The key event's own time stamp: events can arrive late, the stamps do not.
        var pressedAt: TimeInterval
        /// Why this hold cannot become a dictation; said once it is clearly not a tap.
        var problem: VoiceProblem?
        /// The microphone is wanted.
        var armed = false
        /// "Dictating" is on the island.
        var shown = false
    }

    /// The dictation key went down, by itself.
    /// - Parameters:
    ///   - app: the app in front at that moment.
    ///   - time: the key event's time stamp, in seconds on any steady clock.
    public func keyDown(app: FrontApp?, at time: TimeInterval) {
        guard settings().dictation, hold == nil else { return }
        hold = Hold(app: app, since: effects.now(), pressedAt: time)
        watchKeys()
        reconcile()
    }

    /// The title of the window that was in front when the key went down at `time`. It takes a
    /// moment to read, so it arrives after `keyDown`; in a browser it says what is being written.
    public func keyDown(at time: TimeInterval, windowTitle: String) {
        guard hold?.pressedAt == time else { return }   // that hold is over
        hold?.app?.windowTitle = windowTitle
    }

    /// The dictation key was released.
    public func keyUp(at time: TimeInterval) {
        guard let hold else { return }   // cancelled by another key, or already ended at the cap
        if time - hold.pressedAt <= Dictation.holdThreshold {   // a tap: nothing was shown, nothing is typed
            endHold()
        } else if let problem = hold.problem {
            endHold()
            refuse(problem)
        } else if let current = recording, current.owner == .dictation {
            return dictationEnded(current)
        } else {   // the microphone never opened in time: nothing was recorded
            endHold()
        }
        reconcile()
    }

    /// Another key went down while the dictation key was held: it was a shortcut, not a dictation.
    public func keyCancelled() {
        guard hold != nil else { return }
        endHold()
        reconcile()
    }

    /// The user pressed a key or clicked: what is dictated next does not continue the last dictation.
    public func typed() {
        lastTyped = nil
        watchKeys()
    }

    /// The key has stayed down long enough to open the microphone.
    func arm() {
        guard var hold, !hold.armed, hold.problem == nil else { return }
        hold.problem = effects.problem(.dictation)
        hold.armed = hold.problem == nil
        self.hold = hold
        guard hold.armed else { return }
        refused = nil
        if asking {   // dictation over a question
            conversing = false
            endQuestion()
        }
        silence()   // and over his own voice, which the microphone would write down too
    }

    /// Say why a hold did not become a dictation, but not the same thing twice in a row. Without
    /// Accessibility a shortcut held with the key (Fn and the arrows) cannot be told from a
    /// dictation, and nobody wants to hear about it at every page down.
    private func refuse(_ problem: VoiceProblem) {
        guard problem != refused else { return }
        refused = problem
        tell(problem)
    }

    /// The hold is past the threshold: it is a dictation, and the island says so.
    func show() {
        guard var hold, !hold.shown else { return }
        if let problem = hold.problem {
            endHold()
            return refuse(problem)
        }
        hold.shown = true
        self.hold = hold
        effects.setDictating(true)
        effects.reveal()
    }

    func endHold() {
        if hold?.shown == true { effects.setDictating(false) }
        hold = nil
        watchKeys()
    }

    /// The key was let go after a real hold, or the recording reached its cap with the key still down.
    func dictationEnded(_ current: Recording) {
        let app = hold?.app, spoke = current.take.spoke
        endHold()   // "Dictating" ends here; the release that follows a cap finds nothing left to end
        release(current)
        guard let session = current.session else { return reconcile() }   // not one frame arrived
        let before = typing
        typing = run { [self] in
            let result = await session.finish()
            await before?.value   // text lands in the order it was spoken
            await type(result, spoke: spoke, app: app)
        }
        reconcile()
    }

    private func type(_ result: Result<String, VoiceProblem>, spoke: Bool, app: FrontApp?) async {
        let heard: String
        switch result {
        case .failure(let problem): return tell(problem)
        case .success(let text): heard = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !NoiseFilter.isNoise(heard) else {
            // The key was held and nobody talked: nothing happens. Talked, but no words came out: say so.
            if spoke { effects.chatNotice(tr("I didn't catch that.", "Не расслышал.")) }
            return
        }
        var text = heard
        if settings().dictationTidy {
            effects.status(tr("Writing…", "Пишу…"))
            text = await Dictation.tidy(heard, app: app, llm: llm, sleep: effects.sleep)
        }
        if let last = lastTyped, last.app == app?.bundleID, effects.now().timeIntervalSince(last.at) < Dictation.joinWindow {
            text = Dictation.joined(text, after: last.text)
        }
        switch await effects.paste(text, app) {
        case nil:
            lastTyped = (text, app?.bundleID, effects.now())
            watchKeys()
        case .anotherApp?:   // nothing is lost: a line will do, not a card over what the user is doing by now
            effects.status(VoiceProblem.anotherApp.notice)
        case let problem?:
            Log.error("dictation: not typed (\(problem))")
            tell(problem)
        }
    }

    /// Ordinary keys and clicks matter only while the dictation key is down (a second key makes it
    /// a shortcut) and right after a dictation (typing or clicking ends the run of dictations that join up).
    private func watchKeys() { effects.watchKeys(hold != nil || lastTyped != nil) }
}
