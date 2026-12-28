import AppKit
import Observation
import TishkaCore

/// Talking to Tishka, and dictating anywhere.
///
/// Every decision is `VoiceFlow`'s (TishkaCore): who has the microphone, when a question is
/// sent, when hands-free listens again. This class gives it the Mac: the microphone, Apple's
/// speech recognition and synthesis, the dictation key, the pasteboard, and the island to show
/// it all on. A click that needs the microphone or the recogniser asks for it; what is still missing
/// is said on the island.
@MainActor @Observable public final class Voice {
    /// Hands-free listening is on.
    public private(set) var handsFree = false
    /// He is reading a reply out loud right now. The island is told the same.
    public private(set) var speaking = false
    /// Gets a sentence that is still being said, as soon as it is known what it begins with.
    @ObservationIgnored public var ahead: @MainActor (String) -> Void = { _ in }
    /// `Brain.early`.
    @ObservationIgnored public var early: @MainActor (String) -> Void = { _ in }

    /// Take Esc from every app, or give it back. A press belongs to `cancelDictation()`.
    @ObservationIgnored public var holdEscape: @MainActor (Bool) -> Void = { _ in }

    @ObservationIgnored private let island: Island
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored let flow: VoiceFlow
    @ObservationIgnored private let capture = AudioCapture()
    @ObservationIgnored private let speaker = Speaker()
    @ObservationIgnored private let keys = KeyMonitor()
    @ObservationIgnored private let paster = Paster()
    @ObservationIgnored private let transcriber: Transcriber
    @ObservationIgnored private let presence = PresenceWatch()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var watchingIsland = false
    /// The browser in front when the dictation key went down, and the key event's time stamp.
    @ObservationIgnored private var browser: (pid: pid_t, time: TimeInterval)?
    @ObservationIgnored private var started = false

    /// Touches no microphone, key or recogniser yet: those start with the first `talk()`,
    /// `toggleHandsFree()` or `start()`.
    /// - Parameters:
    ///   - chat: where voice questions go; its reply is what gets read out loud.
    ///   - llm: tidies dictations (the fast tier).
    public init(island: Island, settings: SettingsStore, chat: any ChatPort, llm: any LLMClient) {
        self.island = island
        self.settings = settings
        transcriber = Transcriber(settings: settings)
        flow = VoiceFlow(settings: { settings.value }, llm: llm,
                         thresholds: Endpointer.Thresholds(environment: ProcessInfo.processInfo.environment))

        var effects = VoiceEffects()
        effects.setHandsFree = { [weak self] on in
            island.setHandsFree(on)
            self?.handsFree = on
            self?.watchIsland()
        }
        effects.setDictating = { [weak self] on in
            island.setDictating(on)
            if on { self?.readPage() }
        }
        effects.dictated = { island.dictated($0, stays: $1) }
        effects.holdEscape = { [weak self] in self?.holdEscape($0) }
        effects.setLevel = { island.setLevel($0) }
        effects.chatListening = { island.chatListening($0) }
        effects.chatHeard = { island.chatHeard($0) }
        effects.chatNotice = { island.chatNotice($0) }
        effects.status = { island.post(IslandEvent(text: $0, icon: .pencil)) }
        effects.reveal = { island.reveal() }
        effects.chatOpen = { island.snapshot.chat != nil }
        effects.setSpeaking = { [weak self] on in
            island.setSpeaking(on)
            self?.speaking = on
        }
        effects.confirmPending = {
            if case .confirm(_, _, answered: false)? = island.snapshot.question?.kind { return true }
            return false
        }
        effects.cancelConfirm = { island.handle(.answer(false)) }
        effects.handsAtWork = { island.handsAtWork }
        effects.chatBusy = { chat.isBusy }
        effects.interject = { chat.interject($0) }
        effects.ahead = { [weak self] in self?.ahead($0) }
        effects.early = { [weak self] in self?.early($0) }
        effects.send = { [speaker] text, onText, onEnd in
            if settings.value.speak { speaker.prepare() }   // the reply is at least a moment away
            chat.send(text, onText: onText, onEnd: onEnd)
        }
        effects.problem = { [paster] use in
            VoiceAccess.microphone() ?? VoiceAccess.speech()
                ?? (use == .dictation && !paster.typesIntoOwnField ? VoiceAccess.typing() : nil)
        }
        effects.allow = {
            await Permissions.allow($0)
            return Permissions.status($0) == .granted
        }
        effects.openMic = { [capture] in await capture.open() }
        effects.closeMic = { [capture] in capture.close() }
        effects.transcribe = { [transcriber] in transcriber.session(onPartial: $0) }
        effects.say = { [speaker] in
            let value = settings.value
            speaker.say($0, chosen: value.voice, fallback: Transcriber.language(value.voiceLanguage))
        }
        effects.stopSpeaking = { [speaker] in speaker.stop() }
        effects.paste = { [paster] in await paster.paste($0, into: $1) }
        effects.watchKeys = { [keys] in keys.watchKeys($0) }
        effects.untouched = { IdleProbe.seconds }
        effects.schedule = { [weak self] in self?.schedule($0) }
        flow.effects = effects

        capture.onFrame = { [flow] frame, rms in flow.frame(frame, rms: rms) }
        capture.onLost = { [flow] in flow.micLost() }
        speaker.onEnd = { [flow] in flow.speechEnded() }
        keys.onDown = { [weak self, flow] time in
            let front = Frontmost.app()
            self?.browser = front.flatMap { AppStyles.isBrowser($0.app.bundleID) ? ($0.pid, time) : nil }
            flow.keyDown(app: front?.app, at: time)
        }
        keys.onUp = { [flow] in flow.keyUp(at: $0) }
        keys.onCancel = { [flow] in flow.keyCancelled() }
        keys.onTyped = { [flow] in flow.typed() }
    }

    /// Begin watching the dictation key, follow its settings, and stop listening whenever nobody
    /// is at the Mac. Call once, at launch.
    public func start() {
        guard !started else { return }
        started = true
        watchKey()
        presence.start { [weak self] _, away in self?.away(away) }
        settings.observe { [weak self] old, new in
            guard let self else { return }
            if old.dictation != new.dictation || old.dictationKey != new.dictationKey {
                self.flow.keyChanged()
                self.watchKey()
            }
            if old.speak, !new.speak { self.flow.silence() }
        }
    }

    /// The microphone button: ask one question by voice; while one is being recorded, send it now.
    /// The reply is read out loud when `Settings.speak` is on.
    public func talk() { flow.talk() }

    /// Stop listening to a question and stop talking (the chat was tucked away, or the user types).
    public func cancel() { flow.cancel() }

    /// Esc: what is being dictated, or is not typed yet, is dropped.
    public func cancelDictation() { flow.cancelDictation() }

    /// Hands-free on or off: he listens, sends what he hears, waits for the answer, listens again.
    public func toggleHandsFree() { flow.toggleHandsFree() }

    /// The screen was locked or went dark, the Mac fell asleep, another user took over; or that is
    /// over. A timer stands still while the Mac sleeps, so the clock is looked at again at once.
    func away(_ on: Bool) {
        guard on else { return flow.tick() }
        keys.forget()
        flow.leave()
    }

    /// In a browser the page decides how to write. Its title is read only now that the hold is
    /// a dictation: a tap of the key asks nothing of anyone.
    private func readPage() {
        guard let browser else { return }
        Task { @MainActor [flow] in
            if let title = await Frontmost.windowTitle(pid: browser.pid) { flow.keyDown(at: browser.time, windowTitle: title) }
        }
    }

    private func watchKey() {
        let value = settings.value
        if value.dictation { keys.start(key: HoldKey.Key(setting: value.dictationKey)) } else { keys.stop() }
    }

    /// One timer, and only while the flow waits for a moment: a hold becoming a dictation, the
    /// minute hands-free gives a reply, the longest a reply can take to read.
    private func schedule(_ date: Date?) {
        timer?.invalidate()
        timer = date.map { date in
            let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.flow.tick() }
            }
            timer.tolerance = 0.01
            RunLoop.main.add(timer, forMode: .common)
            return timer
        }
    }

    /// While hands-free waits for a reply it listens only if Tishka's hands are at work, or ask "May I?".
    /// The island knows when they are; it is watched only then.
    private func watchIsland() {
        guard handsFree, !watchingIsland else { return }
        watchingIsland = true
        withObservationTracking { _ = island.snapshot } onChange: { [weak self] in
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.watchingIsland = false
                    self.flow.refresh()
                    self.watchIsland()
                }
            }
        }
    }
}
