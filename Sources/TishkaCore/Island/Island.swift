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
    /// Typed text, to the brain.
    public var sendChat: @MainActor (String) -> Void = { _ in }
    /// Start a voice question; while one is being recorded, send it now.
    public var talk: @MainActor () -> Void = {}
    /// Stop listening to a voice question and stop speaking (the chat was tucked away).
    public var cancelVoice: @MainActor () -> Void = {}
    public var stopHandsFree: @MainActor () -> Void = {}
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

    @ObservationIgnored public var effects = IslandEffects()
    /// Show AI coding sessions at all: tiles, questions, moods, chimes. Hands and ambient always show.
    public var showSessions = true { didSet { if showSessions != oldValue { tick() } } }
    /// Sound effects.
    @ObservationIgnored public var sounds = false

    /// - Parameters:
    ///   - now: the clock (tests pass their own).
    ///   - stateFile: where session tiles are kept across restarts; nil keeps nothing.
    public init(now: @escaping @MainActor () -> Date = { Date() }, stateFile: URL? = nil) {
        self.now = now
        self.stateFile = stateFile
    }

    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let stateFile: URL?

    // MARK: - From the features

    /// Something happened: a hook, a scanned agent, Tishka's hands, a nudge.
    public func post(_ event: IslandEvent) {}

    /// Add or update a meeting, the focus timer or the song. A dismissed card comes back when it changes.
    public func setCard(_ card: Card) {}
    public func removeCard(_ id: String) {}
    /// Remove every card of a kind (the feature was switched off).
    public func removeCards(_ kind: Card.Kind) {}

    /// What Tishka's hands are doing; nil when they stop.
    public func setWork(_ work: WorkStatus?) {}

    public func setHandsFree(_ on: Bool) {}
    /// Hold-to-dictate began or ended: "Dictating 0:07" takes the status line.
    public func setDictating(_ on: Bool) {}
    /// The microphone's loudness, 0…1, while anything records.
    public func setLevel(_ level: Double) {}

    /// Show the tiles for a while without the pointer (a shortcut was used).
    public func reveal(for seconds: TimeInterval = 5) {}

    /// The camera check before a call: show the mirror for a while.
    public func cameraCheck(for seconds: TimeInterval = 15) {}

    // MARK: Chat (the brain and the voice write; the island decides when the chat shows and folds)

    /// Open the chat. `typing`: with the text field (the shell makes the panel key).
    public func openChat(typing: Bool) {}
    /// What the user said or typed: echoed above the reply, and the previous reply is cleared.
    public func chatHeard(_ text: String) {}
    /// A voice question is being recorded, or no longer.
    public func chatListening(_ on: Bool) {}
    public func chatReplyBegan() {}
    public func chatReply(appending text: String) {}
    /// The reply is complete: the chat folds away a while later, unless the user is typing or talking.
    public func chatReplyEnded() {}
    /// Said instead of a reply ("I didn't catch that."): shown briefly, then the chat folds.
    public func chatNotice(_ text: String) {}
    public func closeChat() {}

    // MARK: - From the shell

    public func handle(_ action: IslandAction) {}

    // MARK: - Time

    /// Apply everything that depends on the clock. Returns when it next needs calling (also sent to `effects.schedule`).
    @discardableResult public func tick() -> Date? { nil }

    // MARK: - For the other features

    /// What the coding sessions did lately, most recent first.
    public func recentActivity(within seconds: TimeInterval = 1800, limit: Int = 3) -> [SessionActivity] { [] }

    /// A coding session is working right now (the Mac should stay awake).
    public var anySessionWorking: Bool { false }
}
