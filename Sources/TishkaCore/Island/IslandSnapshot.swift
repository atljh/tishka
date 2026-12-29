import Foundation

// Everything the island shows, as one plain value.
//
// `Island` (the logic) turns events and time into an `IslandSnapshot`; a platform shell draws it
// and sends `IslandAction`s back. A view never decides anything: it renders what is here. That
// keeps every rule testable without a screen, and lets fixtures stand in for the live model.

public struct IslandSnapshot: Sendable, Equatable {
    // MARK: The mascot
    public var mood = Mood.idle
    /// What he was doing before, for the cross-fade.
    public var previousMood = Mood.idle
    /// When `mood` began.
    public var moodSince = Date.distantPast

    // MARK: The bar
    /// The one line beside the notch. nil: nothing to say, the island is at its smallest.
    public var line: StatusLine?
    /// The orange dot shows: Tishka listens hands-free or takes dictation. How loud is `Island.level`,
    /// kept out of the snapshot because it changes many times a second.
    public var mic = false

    // MARK: The panel (the island grown downwards)
    /// The question on top, if any session waits for the user. It opens the panel by itself.
    public var question: Question?
    /// How many sessions wait, the shown one included.
    public var waitingCount = 0
    /// What Tishka's hands are doing. Hidden by the view while a question is up.
    public var work: WorkStatus?
    public var chat: ChatSnapshot?
    /// What is being dictated, as far as it has been read.
    public var dictation: DictationSnapshot?
    /// The pointer is on the island, or a talk shortcut was just used: the list of tiles and the hint show.
    public var revealed = false
    /// Sessions and cards, already ranked and capped. Drawn only when `revealed`.
    public var tiles: [Tile] = []
    /// One line for the panel's header when nothing else claims it: "2 working · 1 needs you", "All quiet".
    /// Whoever is counted in the row of the others (`Tile.Kind.others`) is not counted here as well.
    public var summary = ""
    /// Hands-free listening is on (the hint row says how to stop it).
    public var handsFree = false
    /// He is reading a reply aloud: his light follows his voice, and the chat stays open until he is done.
    public var speaking = false
    /// The camera check before a call: a mirrored preview under the island, for a few seconds.
    public var mirror = false

    public init() {}

    /// What is typed now reaches him: he is not at a reply, or his hands are at work, or ask, and it is for them.
    public var takesWords: Bool { chat?.replying != true || work != nil || question?.awaited != nil }

    /// The island is more than a bar.
    public var isOpen: Bool { question != nil || work != nil || chat != nil || dictation != nil || revealed }
}

/// The line in the bar, right of the notch.
public struct StatusLine: Sendable, Equatable {
    public enum Kind: String, Sendable {
        case message     // said for a few seconds
        case lasting     // stays between messages: a meeting, the focus timer, the song
        case dictating   // "Dictating 0:07"
        case asleep      // "zzz"
    }
    public var kind: Kind
    public var icon: LineIcon
    public var tint: Tint
    public var text: String
    public var meta: String?
    public init(kind: Kind, icon: LineIcon, tint: Tint, text: String, meta: String? = nil) {
        self.kind = kind; self.icon = icon; self.tint = tint; self.text = text; self.meta = meta
    }
}

/// A session waiting for the user.
public struct Question: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// A coding session asks in its terminal: one button, "Open".
        case open
        /// Hands asks before something consequential. The countdown runs from `asked` to `deadline`, wherever the card
        /// comes from and however late it shows. `answered`: the buttons are gone, hands has not moved on yet.
        case confirm(asked: Date, deadline: Date, answered: Bool)
        /// Hands needs permissions: the checklist, and "Open Settings".
        case setup(SetupState)
        /// Hands says something that is answered on screen: no button.
        case notice
    }
    public var session: String
    /// "fix the login · api", "api" for a session without a name, "Claude Code" for one without a project, "On your Mac" for hands.
    public var title: String
    public var text: String
    public var kind: Kind
    public init(session: String, title: String, text: String, kind: Kind) {
        self.session = session; self.title = title; self.text = text; self.kind = kind
    }
    /// Since when his hands have been waiting for a yes or a no. nil: there is none to give here.
    public var awaited: Date? {
        if case .confirm(let asked, _, answered: false) = kind { return asked }
        return nil
    }
}

/// Tishka's hands at work.
public struct WorkStatus: Sendable, Equatable {
    /// What he is doing right now, in plain words: "Pressing “Search” in Contacts".
    public var doing: String
    public var task: String
    /// 0: not counting yet.
    public var step: Int
    public init(doing: String, task: String, step: Int) { self.doing = doing; self.task = task; self.step = step }
}

public struct DictationSnapshot: Sendable, Equatable {
    /// The last of it; it may still change.
    public var text: String
    /// It goes on without the key, so the island says how to end it.
    public var stays: Bool
    public init(text: String, stays: Bool) { self.text = text; self.stays = stays }
}

public struct ChatSnapshot: Sendable, Equatable {
    /// What the user said or typed, echoed above the reply.
    public var heard: String?
    /// The reply so far.
    public var reply = ""
    public var replying = false
    /// The user cut the last reply short: what waits in the field for its end stays there.
    public var stopped = false
    /// Said instead of a reply: "I didn't catch that."
    public var notice: String?
    /// The text field shows (opened to type rather than to talk).
    public var typing = false
    /// A voice question is being recorded (its loudness is `Island.level`).
    public var listening = false
    public init() {}
}

/// One row under the island: a coding session, Tishka's last task, a meeting, the focus timer, the song.
public struct Tile: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable {
        case approval      // hands waits for Allow / Cancel
        case waiting       // a session waits for the user
        case task          // hands, finished: the last task, named by the app it ended in
        case pr            // a pull request is ready
        case testsFailed
        case buildFailed
        case working
        case done
        case stopped       // the turn ended in an error
        case idle          // at rest, with nothing to report
        case others        // the sessions that want nothing, in one row: a click unfolds them, or folds them again
        case meeting
        case focus         // the timer runs
        case heldBack      // focus is over: what was kept quiet
        case music
    }
    public enum Mark: Sendable, Equatable {
        /// The project's colour, 0…360.
        case dot(hue: Double)
        case icon(TileIcon)
    }
    /// A session id or a card id.
    public var id: String
    public var kind: Kind
    public var mark: Mark
    /// Colours the mark's icon and the status text.
    public var tint: Tint
    public var title: String
    /// The project, when the title is something else (what the user asked).
    public var subtitle: String?
    /// "Working · 3m", "Needs you", "Done · not seen", "PR #42 ready", "In 5 min", "Playing · M83".
    public var status: String
    /// What the session is doing right now: "editing Island.swift".
    public var activity: String?
    /// Outlined: it wants attention (waiting, failed).
    public var emphasized = false
    /// Has an ×. A question still waiting has none: putting it away would not answer it.
    public var dismissible = true

    public init(id: String, kind: Kind, mark: Mark, tint: Tint, title: String, subtitle: String? = nil, status: String,
                activity: String? = nil, emphasized: Bool = false, dismissible: Bool = true) {
        self.id = id; self.kind = kind; self.mark = mark; self.tint = tint; self.title = title; self.subtitle = subtitle
        self.status = status; self.activity = activity; self.emphasized = emphasized; self.dismissible = dismissible
    }
}

public enum TileIcon: String, Sendable, CaseIterable {
    case shield, question, cursor, pullRequest, failed, hammer, calendar, moon, play, pause, folded, unfolded
}

/// What the user did to the island. The shell sends these; `Island` decides what they mean.
public enum IslandAction: Sendable, Equatable {
    /// The pointer came onto, or left, the island.
    case hover(Bool)
    /// A click on the bar: open the chat to type to Tishka (or tuck it away again).
    case tapBar
    /// A click on a tile: open that session, join that meeting, play or pause that song.
    case openTile(String)
    case dismissTile(String)
    /// The question's button, or a click on its text: "Open" or "Open Settings".
    case openQuestion
    /// Allow (true) or Cancel (false), from a button or a key; the voice only cancels.
    case answer(Bool)
    /// "Stop" in the working view.
    case stopWork
    case sendChat(String)
    /// "Stop" in the chat, while he answers.
    case stopReply
    /// The user is typing in the chat field (true on the first key, false when the field empties).
    case typing(Bool)
    /// The chat's mic button: ask one question by voice (or, while recording, send it now).
    case talk
    /// Tuck the chat away (its chevron).
    case closeChat
    /// Esc, while the chat has the keyboard: tuck it away too, but not over the work of his hands.
    case escape
    /// ⌘D in the chat: listen without hands, or write.
    case switchVoice
    /// A click on the orange dot.
    case stopHandsFree
    /// A right-click anywhere on the island.
    case menu
}
