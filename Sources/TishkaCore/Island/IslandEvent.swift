import Foundation

/// What Tishka is doing. Drives the mascot and the tint of the status line.
public enum Mood: String, Sendable, CaseIterable {
    case idle, listening, working, needsYou, done, failed, sleep, dance
}

/// Session ids that are not Claude Code sessions.
public enum SessionID {
    /// Tishka's own hands (computer use). Always shown, even with coding sessions switched off.
    public static let hands = "hands"
    /// Nudges from the Mac itself (battery, water, a meeting). Never gets a tile.
    public static let ambient = "ambient"
    /// No session: the row that stands for those that want nothing (`Tile.Kind.others`).
    public static let others = "others"
    /// A coding agent found by the process scan rather than through hooks. `key` tells two of them
    /// apart and must not be a path (ids are kept on disk): a short hash of the working directory.
    public static func agent(_ name: String, key: String) -> String { "agent:\(name):\(key)" }
    public static func isAgent(_ id: String) -> Bool { id.hasPrefix("agent:") }
}

/// The small glyph that leads a status line.
public enum LineIcon: String, Sendable, CaseIterable {
    case dot, bolt, clock, glass, figure, moon, note, timer, mic
    case search, pencil, check, exclamation, xmark
}

/// Colours by meaning. The shell owns the actual values.
public enum Tint: String, Sendable, CaseIterable {
    case neutral      // grey: idle, asleep, secondary
    case accent       // blue: default
    case working      // cyan
    case listening    // orange
    case done         // green
    case attention    // yellow: a question
    case failed       // red
    case focus        // purple
    case music        // pink
    case meeting      // light blue
}

/// Something a session has to show for itself beyond its state.
public struct Badge: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable { case pr, tests, build }
    public var kind: Kind
    /// "PR #42 ready", "Tests failed", "Build failed", "Deploy failed".
    public var text: String
    public var url: String?
    public init(kind: Kind, text: String, url: String? = nil) { self.kind = kind; self.text = text; self.url = url }
}

public enum BadgeChange: Sendable, Equatable {
    case set(Badge)
    /// Tests or a build passed again: a failure badge goes, a PR badge stays.
    case clearFailures
}

/// Which permissions Tishka's hands still need.
public struct SetupState: Sendable, Equatable {
    public var accessibility: Bool
    public var screen: Bool
    /// The button of System Settings that lets him use the whole Mac, by its name there. Nil where flipping a switch is all there is to do.
    public var wholeMac: String?
    public init(accessibility: Bool, screen: Bool, wholeMac: String? = nil) {
        self.accessibility = accessibility; self.screen = screen; self.wholeMac = wholeMac
    }
}

/// "May I?" from Tishka's hands.
public struct ConfirmRequest: Sendable, Equatable {
    public var id: String
    /// When no answer counts as Cancel. The countdown bar shows exactly this.
    public var deadline: Date
    public init(id: String, deadline: Date) { self.id = id; self.deadline = deadline }
}

/// One thing that happened, already reduced to what may be shown. Raw hook input, prompts beyond
/// the short redacted title, file contents and command output never get this far.
///
/// Everything is optional: an event carries only what changed.
public struct IslandEvent: Sendable, Equatable {
    /// Whose event this is. nil: nobody's (a dance, a notice).
    public var session: String?
    /// nil: no change of mood.
    public var mood: Mood?
    /// One short line, redacted upstream: "editing Island.swift", "needs your OK: running swift test".
    /// nil with `.needsYou`: it waits, and nobody said for what (a question already known is not replaced by that).
    public var text: String?
    /// Small grey text after the line: "6 steps".
    public var meta: String?
    /// Overrides the icon the mood would give the line.
    public var icon: LineIcon?
    /// Which agent this is: "Claude Code", "Codex", "Cursor". Shown where the session has no title yet.
    public var agent: String?
    /// Folder name of the session's working directory (never the path). For hands: the app a task ended in.
    public var project: String?
    /// What the session is about: the start of the prompt (redacted, at most 60 characters).
    public var title: String?
    /// What Claude Code itself calls the session. It takes the place of any title.
    public var name: String?
    /// The app the session runs in, so "Open" can bring it forward: a bundle id, or the terminal's own name for
    /// itself (`$TERM_PROGRAM`) when the hook could not tell.
    public var app: String?
    /// The user sent a prompt: the "Working · 3m" clock restarts, a dismissed tile may come back, the session counts as seen.
    public var newTurn = false
    /// With `.failed`: the turn is over ("Stopped"), rather than one tool call that failed mid-turn.
    public var turnEnded = false
    /// The turn stopped short with nothing to report: the user interrupted it (Esc), or a scanned agent fell quiet.
    /// With `sessionEnded`: the user has closed the session themselves, and seen all there was to see.
    public var interrupted = false
    /// The session is gone: its tile goes too, unless it holds something you have not seen.
    public var sessionEnded = false
    /// Activity beside a pending question (a subagent still working while the session asks): it
    /// updates the tile, but does not mean the question was answered.
    public var keepsWaiting = false
    /// With `.done`: a Stop hook (`/goal` is one) has sent Claude back to work in this turn, and may do so again.
    public var mayGoOn = false
    public var badge: BadgeChange?
    /// A pull request was merged: its "PR ready" badge is done. `number` nil means the PR of this event's project.
    public var merged: MergedPR?
    /// Hands asks Allow / Cancel. Only with `mood == .needsYou`.
    public var confirm: ConfirmRequest?
    /// Hands needs permissions. Only with `mood == .needsYou`.
    public var setup: SetupState?

    public struct MergedPR: Sendable, Equatable {
        public var number: Int?
        public init(number: Int?) { self.number = number }
    }

    public init(session: String? = nil, mood: Mood? = nil, text: String? = nil, meta: String? = nil, icon: LineIcon? = nil,
                agent: String? = nil, project: String? = nil, title: String? = nil, name: String? = nil, app: String? = nil,
                newTurn: Bool = false, turnEnded: Bool = false, interrupted: Bool = false, sessionEnded: Bool = false,
                keepsWaiting: Bool = false, badge: BadgeChange? = nil, merged: MergedPR? = nil,
                confirm: ConfirmRequest? = nil, setup: SetupState? = nil) {
        self.session = session; self.mood = mood; self.text = text; self.meta = meta; self.icon = icon
        self.agent = agent; self.project = project; self.title = title; self.name = name; self.app = app
        self.newTurn = newTurn; self.turnEnded = turnEnded; self.interrupted = interrupted; self.sessionEnded = sessionEnded
        self.keepsWaiting = keepsWaiting; self.badge = badge; self.merged = merged
        self.confirm = confirm; self.setup = setup
    }
}

/// A tile that is not a session: a meeting, the focus timer, the song playing.
public struct Card: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable { case meeting, focus, music }
    /// "music", "focus", "meeting:<title>@<start>".
    public var id: String
    public var kind: Kind
    /// The event's title, "Focus" / "Held back", or the song.
    public var title: String
    /// A meeting's start, or when the focus session ends (nil: focus is over and this card lists what was held back).
    public var at: Date?
    /// A meeting's call link.
    public var url: String?
    /// Music: the artist.
    public var note: String?
    /// Music: false while paused.
    public var playing: Bool?
    /// Music: the player's name ("Spotify", "Music").
    public var player: String?
    /// Focus: the lines that were held back while focusing.
    public var held: [String]

    public init(id: String, kind: Kind, title: String, at: Date? = nil, url: String? = nil, note: String? = nil,
                playing: Bool? = nil, player: String? = nil, held: [String] = []) {
        self.id = id; self.kind = kind; self.title = title; self.at = at; self.url = url; self.note = note
        self.playing = playing; self.player = player; self.held = held
    }
}
