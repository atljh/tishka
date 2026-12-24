import Foundation

/// A system permission Tishka may need. The platform shell reads and requests them.
public enum Permission: String, Sendable, CaseIterable {
    case microphone, speech, accessibility, screen, calendar, camera
    /// Apple events to the music player.
    case automation
}

/// Where a permission stands. The menu's four kinds of row.
public enum PermissionStatus: String, Sendable {
    case granted
    /// Refused or switched off: only System Settings can change it now.
    case denied
    /// Never asked: the system prompt can still appear.
    case notDetermined
    /// This build cannot ask at all: it runs outside the app bundle, without the usage text the system insists on.
    case unavailable
}

/// Everything the menu shows, as one value. The wiring fills it in at the moment the menu is
/// about to open, and `buildMenu` reads nothing else: no clock, no settings store, no system.
public struct MenuState: Sendable, Equatable {
    /// Whether Claude Code's settings carry Tishka's hooks.
    public enum Hooks: String, Sendable {
        case notConnected, connected
        /// Ours, but written by an older version: connecting again refreshes them.
        case outdated
        /// The settings file could not be read, so nobody knows.
        case unreadable
    }

    /// The microphone, as the mute row needs to know it.
    public enum Mic: String, Sendable {
        case live, muted
        /// The input device has no mute to switch (or there is no input device).
        case cannotMute
    }

    /// The song a player has, playing or paused.
    public struct Track: Sendable, Equatable {
        public var name: String
        public var artist: String
        public var playing: Bool
        public init(name: String, artist: String, playing: Bool) { self.name = name; self.artist = artist; self.playing = playing }
    }

    /// Whether Tishka starts when the user logs in.
    public enum AtLogin: String, Sendable {
        case off, on
        /// Registered, but the user still has to allow it in System Settings.
        case needsApproval
        /// Not running from an app bundle: there is nothing to register.
        case unavailable
    }

    /// Shown on the Quit row.
    public var version = AppInfo.version
    /// The moment the menu opens: "12 min left" is counted from here.
    public var now = Date()
    /// Not connected, the menu leads with the row that connects.
    public var hooks = Hooks.notConnected
    /// Hands-free listening is on.
    public var handsFree = false
    /// The system's input device, for every app.
    public var mic = Mic.live
    /// The song a player has; nil when there is none.
    public var track: Track?
    /// When the running focus session ends; nil when none runs.
    public var focusEndsAt: Date?
    /// The settings as they are when the menu opens: every tick and every choice is read from here.
    public var settings = Settings()
    /// A permission missing here counts as never asked. Automation is the exception: macOS answers about it
    /// only while a player runs, so without an entry its row is left out.
    public var permissions: [Permission: PermissionStatus] = [:]
    /// The brain that answers right now (what "auto" resolved to). nil: none can, or, while `brains` is empty, nobody has said yet.
    public var brain: LLMProviderID?
    /// What each brain could do when it was last asked; `problem` says why one cannot answer. A brain missing here
    /// gets a plain description instead. Asking takes time (a local server is asked over HTTP), so the menu cannot
    /// do it while opening: keep the last answers, and ask again at launch, after a settings change, after
    /// `openKeys` and each time the menu opens.
    public var brains: [LLMCapabilities] = []
    /// The island is on screen (the user has not hidden it).
    public var islandVisible = true
    /// What System Settings says about launching at login, not what the settings file wishes.
    public var loginItem = AtLogin.unavailable
    /// How many displays are attached.
    public var displayCount = 1
    /// One of them is the Mac's own.
    public var hasBuiltInDisplay = true
    /// Global hot keys the system would not give us: the menu says so instead of showing them.
    public var refusedHotKeys: Set<HotKey> = []

    public init() {}
}
