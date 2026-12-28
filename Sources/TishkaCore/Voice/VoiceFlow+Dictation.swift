import Foundation

// Hold a key anywhere, talk, let go: the text lands at the caret.
//
// The key going down starts nothing visible. The microphone opens once it has stayed down for
// `Dictation.micDelay`, and "Dictating" shows once the hold passes `Dictation.holdThreshold`, so a
// tap of the Globe key is just a tap. Letting go ends "Dictating" at once; turning the recording
// into text, tidying it and typing it happen after, in the order the dictations were spoken.
//
// Two quick taps, and it goes on without the key (`Hold.latched`) until the next press of it. Esc drops a dictation,
// also one that is over and not typed yet.
extension VoiceFlow {
    struct Hold {
        enum Stage {
            /// It may still be a tap of the key.
            case pressed
            /// The microphone is wanted.
            case armed
            /// "Dictating" is on the island.
            case dictating
            /// It was refused, or has come to its end, and the key is still down. Until that is let go of
            /// nobody listens: what is being said is meant for the caret, a password perhaps.
            case over
        }

        /// What was in front when the key went down: the text is styled for it and typed into it.
        var app: FrontApp?
        var since: Date
        /// The key event's own time stamp: events can arrive late, the stamps do not.
        var pressedAt: TimeInterval
        var stage = Stage.pressed
        /// Tapped twice: the key is up, and the dictation goes on until it is pressed again.
        var latched = false
        /// When the recogniser last read a new word of it.
        var wordsAt = Date.distantPast
        /// Why this hold cannot become a dictation; said once it is clearly not a tap.
        var problem: VoiceProblem?
    }

    var dictating: Bool { hold?.stage == .armed || hold?.stage == .dictating }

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
        guard let hold else { return }   // cancelled by another key
        let tap = !hold.latched && time - hold.pressedAt <= Dictation.holdThreshold
        let second = tap && hold.stage != .over && lastTap.map { hold.pressedAt - $0 <= Dictation.doubleTap } == true
        lastTap = tap && !second ? time : nil
        if second { return latch() }
        if !tap {   // else nothing was shown, and nothing is typed
            if let current = recording, current.owner == .dictation {
                dictationEnded(current)
            } else if hold.stage == .pressed {   // the clock is late: whoever was listening has heard what was meant for the caret
                holdIsOver()
                reconcile()
                if let problem = hold.problem { refuse(problem) }
            }
        }
        endHold()
        reconcile()
    }

    /// The second of two quick taps: from here on the key is not needed.
    private func latch() {
        hold?.latched = true
        hold?.wordsAt = effects.now()
        arm()
        show()
        if hold != nil { effects.dictated("", true) }   // else it was refused
        reconcile()
    }

    /// Another key went down while the dictation key was held: it was a shortcut, not a dictation, and not the end of one either.
    public func keyCancelled() {
        lastTap = nil
        if hold?.latched != true { keyChanged() }
    }

    /// Another key dictates from now on, or none: what is being dictated is dropped.
    public func keyChanged() {
        guard hold != nil else { return }
        endHold()
        reconcile()
    }

    /// Esc: drop what is being dictated; with nothing being said, what was dictated and is not typed yet.
    public func cancelDictation() {
        guard hold == nil else { return keyChanged() }
        untyped.values.forEach { $0.cancel() }
        untyped = [:]
        typing = nil   // the next one does not wait for a model that is still tidying this one
        reconcile()
    }

    /// The user pressed a key or clicked: what is dictated next does not continue the last dictation.
    public func typed() {
        lastTyped = nil
        watchKeys()
    }

    /// The key has stayed down long enough to open the microphone.
    func arm() {
        guard hold?.stage == .pressed, hold?.problem == nil else { return }
        hold?.problem = effects.problem(.dictation)
        guard hold?.problem == nil else { return }
        hold?.stage = .armed
        refused = nil
        if mic != .open { quiet = 0 }   // nobody hears him yet, but he may well be talking to the caret
        endQuestion()   // dictation over a question
        silence()       // and over his own voice, which the microphone would write down too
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
        guard let hold, hold.stage == .pressed || hold.stage == .armed else { return }
        if let problem = hold.problem {
            holdIsOver()
            return refuse(problem)
        }
        self.hold?.stage = .dictating
        effects.setDictating(true)
        effects.reveal()
    }

    /// Nothing more comes of it. The key is still down, unless it was tapped: then there is no release to wait for.
    func holdIsOver() {
        if hold?.stage == .dictating { effects.setDictating(false) }
        hold?.stage = .over
        if hold?.latched == true { endHold() }
        endQuestion()
    }

    func endHold() {
        if hold?.stage == .dictating { effects.setDictating(false) }
        if hold?.stage == .over { quiet = 0 }   // nobody has listened: for all he knows the sentence is still going on
        hold = nil
        watchKeys()
    }

    /// The key was let go after a real hold, or pressed to end one without it; or the recording has reached its cap, or lost its microphone.
    func dictationEnded(_ current: Recording) {
        let app = hold?.app
        release(current)
        guard let session = current.session else { return }   // not one frame arrived
        untyped[current.id] = session
        typing = inTurn(after: typing, session) { [self] in
            await type($0, of: current, app: app)
            untyped[current.id] = nil
        }
    }

    private func type(_ result: Result<String, VoiceProblem>, of current: Recording, app: FrontApp?) async {
        guard untyped[current.id] != nil else { return }   // Esc
        let heard: String
        switch result {
        case .failure(let problem): return tell(problem)
        case .success(let text): heard = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !NoiseFilter.isNoise(heard) else {
            // The key was held and nobody talked: nothing happens. Talked, but no words came out: say so.
            if current.take.spoke { effects.chatNotice(tr("I didn't catch that.", "Не расслышал.")) }
            return
        }
        var text = heard
        if settings().dictationTidy {
            effects.status(tr("Writing…", "Пишу…"))
            text = await Dictation.tidy(heard, app: app, llm: llm, sleep: effects.sleep)
            guard untyped[current.id] != nil else { return }
        }
        if AppStyles.style(for: app) == .terminal { text = text.oneLine }
        if let last = lastTyped, last.app == app?.bundleID, effects.now().timeIntervalSince(last.at) < Dictation.joinWindow {
            text = Dictation.joined(text, after: last.text)
        }
        untyped[current.id] = nil   // too late for Esc: it is the app's again
        reconcile()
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
