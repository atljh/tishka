import Foundation
import Observation

/// The sounds the island may ask for (only when sound effects are on).
public enum Chime: String, Sendable, CaseIterable { case needsYou, done, failed }

/// What a coding session did lately, for the chat's "right now" note.
public struct SessionActivity: Sendable, Equatable {
    /// "Claude Code", "Codex"…
    public var agent: String
    public var project: String?
    /// "working", "waiting for you", "done", "stopped".
    public var state: String
    /// The last short line: "editing Island.swift".
    public var activity: String
    public var at: Date
    public init(agent: String, project: String?, state: String, activity: String, at: Date) {
        self.agent = agent; self.project = project; self.state = state; self.activity = activity; self.at = at
    }
}

/// What the island needs done in the world. The app wires these up; tests record them.
public struct IslandEffects {
    /// Bring the app a coding session runs in to the front (`app`: its bundle id, or a `$TERM_PROGRAM` name).
    public var focusSession: @MainActor (_ session: String, _ app: String?) -> Void = { _, _ in }
    /// Bring an app forward by name (where Tishka's last task ended).
    public var focusApp: @MainActor (_ name: String) -> Void = { _ in }
    /// A meeting link or a pull request. The island passes only http(s) links.
    public var openURL: @MainActor (String) -> Void = { _ in }
    /// Open the Settings pane of the first permission still missing.
    public var openPermissions: @MainActor (SetupState) -> Void = { _ in }
    /// The answer to a `ConfirmRequest`.
    public var answerConfirm: @MainActor (_ id: String, _ approved: Bool) -> Void = { _, _ in }
    public var stopHands: @MainActor () -> Void = {}
    /// Typed text, to the brain. It echoes what it accepts with `chatHeard`; the island does not.
    public var sendChat: @MainActor (String) -> Void = { _ in }
    /// Leave the reply where it is, and the work it had his hands do.
    public var stopReply: @MainActor () -> Void = {}
    /// Start a voice question; while one is being recorded, send it now.
    public var talk: @MainActor () -> Void = {}
    /// Stop listening to a voice question and stop speaking (the chat was tucked away, or the user began to type).
    public var cancelVoice: @MainActor () -> Void = {}
    public var stopHandsFree: @MainActor () -> Void = {}
    /// The user has opened the chat to write in, and it stays (true), or has closed it (false).
    public var session: @MainActor (Bool) -> Void = { _ in }
    /// In the chat: listen without hands from now on, or stop.
    public var switchVoice: @MainActor () -> Void = {}
    public var toggleMusic: @MainActor () -> Void = {}
    public var chime: @MainActor (Chime) -> Void = { _ in }
    /// Hold (true) or release (false) the global Allow / Cancel keys. Held only while a confirm is armed.
    public var holdConfirmKeys: @MainActor (Bool) -> Void = { _ in }
    public var showMenu: @MainActor () -> Void = {}
    /// Call `tick()` at this moment (nil: nothing is pending). Replaces any earlier request.
    public var schedule: @MainActor (Date?) -> Void = { _ in }
    public init() {}
}

/// The island's logic: events and time in, an `IslandSnapshot` out.
///
/// It owns every rule about what shows when: the mood, the status line, questions, tiles, the
/// chat's coming and going. It draws nothing and touches no system API, so it runs the same on
/// any platform and is tested without a screen. docs/DESIGN.md, "The island's rules", is the
/// specification of its behaviour.
///
/// Time: the island never starts timers. After anything changes it calls `effects.schedule` with
/// the moment it next needs `tick()`; the shell keeps one timer for that.
@MainActor @Observable
public final class Island {
    /// What to draw. Assigned only when something visible changed, so observers redraw only then.
    public private(set) var snapshot = IslandSnapshot()
    /// 0…1: how loud the microphone is, for the orange dot and the chat's mic button.
    public private(set) var level = 0.0
    /// When something last happened. The mascot moves for a while after it, then settles.
    public private(set) var stirredAt = Date.distantPast

    /// Once wired (and whenever they change) the island says again when it next needs `tick()`.
    @ObservationIgnored public var effects = IslandEffects() { didSet { tick() } }
    /// Show AI coding sessions at all: tiles, questions, moods, chimes. Hands and ambient always show.
    /// Nobody follows the sessions while this is off: back on, none of them asks or works until it says so.
    public var showSessions = true { didSet { if showSessions != oldValue { change { _ in core.show(sessions: showSessions) } } } }
    /// Sound effects.
    @ObservationIgnored public var sounds = false

    /// - Parameters:
    ///   - now: the clock (tests pass their own).
    ///   - stateFile: where session tiles are kept across restarts; nil keeps nothing.
    public init(now: @escaping @MainActor () -> Date = { Date() }, stateFile: URL? = nil) {
        self.now = now
        self.stateFile = stateFile
        let time = now()
        if let stateFile {
            let kept = StateFile.load(stateFile, now: time)
            core.sessions = Sessions(kept.sessions)
            saved = kept.onDisk
        }
        core.stirredAt = time   // he has just appeared: awake, and worth a look
        stirredAt = time
        _ = core.advance(to: time)
        core.effects = []
        snapshot = core.snapshot(at: time).0
        working = core.anySessionWorking(at: time)
    }

    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let stateFile: URL?
    /// Everything the island knows. A plain value: the rules live in `Island/Logic`.
    @ObservationIgnored private var core = Core()
    /// What the state file holds (or will, once the write queued for it is through).
    @ObservationIgnored private var saved: [StateFile.Saved] = []
    @ObservationIgnored private var savedAt = Date.distantPast
    /// Counts the passes of `settle`, to notice one that began inside another.
    @ObservationIgnored private var pass = 0
    @ObservationIgnored private var scheduled: Date?
    /// Behind `anySessionWorking`, so that it can be observed.
    private var working = false

    // MARK: - From the features

    /// Something happened: a hook, a scanned agent, Tishka's hands, a nudge.
    public func post(_ event: IslandEvent) { change { core.post(event, now: $0) } }

    /// Add or update a meeting, the focus timer or the song. A dismissed card comes back when it changes.
    public func setCard(_ card: Card) { change { _ in core.cards.set(card) } }
    public func removeCard(_ id: String) { change { _ in core.cards.remove(id) } }
    /// Remove every card of a kind (the feature was switched off).
    public func removeCards(_ kind: Card.Kind) { change { _ in core.cards.remove(kind) } }

    /// What Tishka's hands are doing; nil when they stop.
    public func setWork(_ work: WorkStatus?) { change { core.setWork(work, now: $0) } }

    /// He shows the user something on the screen, or no longer: until then the island keeps out of its way.
    public func setPointing(_ on: Bool) { change { core.setPointing(on, now: $0) } }
    /// A task of his hands is under way, whether the island shows it or not.
    public var handsAtWork: Bool { core.work != nil }

    public func setHandsFree(_ on: Bool) { change { _ in core.handsFree = on } }
    /// He began, or stopped, reading a reply aloud. The chat does not fold while he does: the reply
    /// stays for its half minute from his last word.
    public func setSpeaking(_ on: Bool) { change { core.setSpeaking(on, now: $0) } }
    /// Hold-to-dictate began or ended: "Dictating 0:07" takes the status line.
    public func setDictating(_ on: Bool) { change { core.setDictating(on, now: $0) } }
    /// What has been dictated so far, under the bar until the dictation ends. `stays`: it goes on without the key.
    public func dictated(_ text: String, stays: Bool) { change { _ in core.dictated(text, stays: stays) } }
    /// The microphone's loudness, 0…1, while anything records.
    public func setLevel(_ level: Double) {
        let level = level.isFinite ? min(max(level, 0), 1) : 0
        if level != self.level { self.level = level }
    }

    /// Show the tiles for a while without the pointer (VoiceOver has asked for them).
    public func reveal(for seconds: TimeInterval = 5) { change { core.reveal.show(for: seconds, now: $0) } }

    /// The camera check before a call: show the mirror for a while.
    public func cameraCheck(for seconds: TimeInterval = 15) { change { core.cameraCheck(for: seconds, now: $0) } }

    // MARK: Chat (the brain and the voice write; the island decides when the chat shows and folds)

    /// Open the chat. `typing`: with the text field (the shell makes the panel key).
    public func openChat(typing: Bool) { change(stir: true) { _ in core.openChat(typing: typing) } }
    /// What the user said or typed: echoed above the reply, and the previous reply is cleared. Not
    /// while one is still on its way: end that turn first (`chatReplyEnded`).
    public func chatHeard(_ text: String) { change(stir: true) { _ in core.chat.heard(Text.clamp(text, Text.question)) } }
    /// A voice question is being recorded, or no longer.
    public func chatListening(_ on: Bool) { change(stir: true) { core.chatListening(on, now: $0) } }
    public func chatReplyBegan() { change(stir: true) { _ in core.chatReplyBegan() } }
    public func chatReply(appending text: String) { change { core.chatReply(appending: text, now: $0) } }
    /// The reply is complete, or the user has `stopped` it: the chat folds away a while later, unless the user is typing or talking.
    public func chatReplyEnded(stopped: Bool = false) { change { core.chatReplyEnded(stopped: stopped, now: $0) } }
    /// Said instead of a reply ("I didn't catch that."): shown briefly, then the chat folds. A reply
    /// whose words are on their way is left alone.
    public func chatNotice(_ text: String) {
        guard let text = Text.clamp(text, Text.question) else { return }
        change(stir: true) { core.chat.notice(text, now: $0) }
    }

    // MARK: - From the shell

    public func handle(_ action: IslandAction) { change { core.handle(action, now: $0) } }

    // MARK: - Time

    /// Apply everything that depends on the clock. Returns when it next needs calling (also sent to `effects.schedule`).
    @discardableResult public func tick() -> Date? { settle(at: now()) }

    /// Put on disk now what the state file does not have yet: he is about to quit. Waits for it.
    public func flush() {
        guard let stateFile else { return }
        let time = now()
        saved = StateFile.queue.sync { StateFile.load(stateFile, now: time).onDisk }   // the last write may have failed
        savedAt = .distantPast
        settle(at: time)
        StateFile.queue.sync {}
    }

    // MARK: - For the other features

    /// What the coding sessions did lately, most recent first.
    public func recentActivity(within seconds: TimeInterval = 1800, limit: Int = 3) -> [SessionActivity] {
        guard showSessions, limit > 0 else { return [] }
        let time = now(), since = time.addingTimeInterval(-seconds)
        return core.sessions.all.reversed().lazy.filter { !$0.isHands && $0.last >= since }.prefix(limit).map { session in
            let state: String
            switch session.state(at: time) {
            case .working: state = "working"
            case .waiting: state = "waiting for you"
            case .done: state = "done"
            case .failed: state = "stopped"
            case .idle: state = "idle"
            }
            return SessionActivity(agent: session.agent ?? "Claude Code", project: session.project, state: state,
                                   activity: session.activity, at: session.last)
        }
    }

    /// The sessions as rows, whether or not the tiles are out: for the menu. And what they come to in one line.
    public var sessions: (tiles: [Tile], summary: String) {
        let time = now(), shown = core.shown
        return (Tiles.rows(sessions: shown, cards: [], now: time).tiles,
                Tiles.summary(shown, waiting: Sessions.waiting(shown, now: time).count, now: time))
    }

    /// A coding session is working right now (the Mac should stay awake).
    public var anySessionWorking: Bool { working }

    // MARK: - How it runs

    /// One input: change the state, then let everything that follows from it happen.
    private func change(stir: Bool = false, _ body: (Date) -> Void) {
        let time = now()
        body(time)
        if stir { core.stirredAt = time }
        settle(at: time)
    }

    /// Bring everything up to `time`: what is due, what shows, what to save, what to do in the
    /// world, and when to look again. The only place that assigns `snapshot`.
    @discardableResult private func settle(at time: Date) -> Date? {
        pass &+= 1
        let mine = pass
        var soon = Soonest(now: time)
        soon.add(core.advance(to: time))
        let (fresh, refresh) = core.snapshot(at: time)
        soon.add(refresh)
        soon.add(save(at: time))
        if fresh != snapshot { snapshot = fresh }
        if core.stirredAt != stirredAt { stirredAt = core.stirredAt }
        let atWork = core.anySessionWorking(at: time)
        if atWork != working { working = atWork }

        let todo = core.effects
        core.effects = []
        for effect in todo { perform(effect) }
        // An effect may come straight back in (hands answering a confirm, the brain echoing a
        // question). That pass saw the newer state and has named the next deadline already.
        guard pass == mine else { return scheduled }
        scheduled = soon.date
        effects.schedule(soon.date)
        return soon.date
    }

    /// Keep the tiles on disk: at most every two seconds, and once more after the last change. Another
    /// order alone is not one: sessions that take turns would have the file rewritten all the time.
    private func save(at time: Date) -> Date? {
        guard let stateFile else { return nil }
        let wanted = StateFile.saved(core.sessions.all)
        guard wanted.count != saved.count || !wanted.allSatisfy(saved.contains) else { return nil }
        let earliest = savedAt.addingTimeInterval(StateFile.atMostEvery)
        guard time >= earliest || time < savedAt else { return earliest }   // before it: the clock was set back
        saved = wanted
        savedAt = time
        StateFile.save(wanted, to: stateFile)
        return nil
    }

    private func perform(_ effect: Effect) {
        switch effect {
        case .focusSession(let session, let app): effects.focusSession(session, app)
        case .focusApp(let name): effects.focusApp(name)
        case .openURL(let link): effects.openURL(link)
        case .openPermissions(let state): effects.openPermissions(state)
        case .answerConfirm(let id, let approved): effects.answerConfirm(id, approved)
        case .sendChat(let text): effects.sendChat(text)
        case .stopReply: effects.stopReply()
        case .chime(let chime): if sounds { effects.chime(chime) }
        // As it is by now: words sent in the same pass may have come back in and taken the question off.
        case .holdConfirmKeys: effects.holdConfirmKeys(core.card.keysHeld)
        case .stopHands: effects.stopHands()
        case .talk: effects.talk()
        case .cancelVoice: effects.cancelVoice()
        case .stopHandsFree: effects.stopHandsFree()
        case .session(let on): effects.session(on)
        case .switchVoice: effects.switchVoice()
        case .toggleMusic: effects.toggleMusic()
        case .showMenu: effects.showMenu()
        }
    }
}

extension Island {
    /// A session over SSH or in the background has no window on this computer, and an app may have quit since. He says so
    /// then: a click that nothing answers looks broken.
    public func answerClick(found: Bool) {
        guard !found else { return }
        post(IslandEvent(text: tr("Can't find its window", "Окно не найдено"), icon: .search))
    }
}
