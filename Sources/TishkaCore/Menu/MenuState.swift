import Foundation

/// A system permission Tishka may need. The platform shell reads and requests them.
public enum Permission: String, Sendable, CaseIterable {
    case microphone, speech, accessibility, screen, calendar, camera
    /// Apple events to the music player.
    case automation

    /// As its row in the menu calls it.
    public var name: String {
        switch self {
        case .microphone: return tr("Microphone", "Микрофон")
        case .speech: return tr("Speech recognition", "Распознавание речи")
        case .accessibility: return tr("Use your Mac (mouse and keyboard)", "Управление Mac (мышь и клавиатура)")
        case .screen: return tr("See your screen", "Видеть экран")
        case .calendar: return tr("Calendar (meetings)", "Календарь (встречи)")
        case .camera: return tr("Camera (check before calls)", "Камера (проверка перед звонком)")
        case .automation: return tr("Control the music player", "Управление плеером")
        }
    }

    /// Where a click grants it. System Settings renames its own pages with the years.
    var allowIt: String {
        tr("Allow it in my menu: Permissions › \(name).", "Разрешите это в моём меню: Разрешения › \(name).")
    }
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
    /// How things stand between Claude Code and him.
    public enum Hooks: Sendable, Equatable {
        case notConnected, connected
        /// Ours, but written by an older version: connecting again refreshes them.
        case outdated
        /// They are in its settings, and nothing comes of it: why.
        case silent(String)
        /// Its settings file could not be read, so nobody knows: why.
        case unreadable(String)

        /// Read from its settings files. They are small: a menu that is about to open can wait for them.
        /// - Parameters:
        ///   - managed: the organization's settings, if there may be any.
        ///   - claudeVersion: what `claude --version` said; nil when that is not known.
        ///   - deaf: why his own side does not listen; nil when it does.
        public init(settings: URL = Paths.claudeUserSettings, managed: URL? = Paths.claudeManagedSettings, socket: URL = Paths.socket,
                    claudeVersion: String?, deaf: String?) {
            let mine = HooksInstaller.status(file: settings, socket: socket, claudeVersion: claudeVersion)
            let theirs = managed.map { HooksInstaller.status(file: $0, socket: socket) }
            switch mine.state {
            case .noFile, .notInstalled:
                self = .notConnected
            case .unreadable(let why):
                self = .unreadable(why)
            case .installed, .outdated:
                if let deaf {
                    self = .silent(deaf)
                } else if mine.disableAllHooks || theirs?.disableAllHooks == true {
                    let file = Paths.shown((mine.disableAllHooks ? settings : managed ?? settings).path)
                    self = .silent(tr("All hooks are switched off in \(file) (disableAllHooks).", "Все хуки выключены в \(file) (disableAllHooks)."))
                } else if theirs?.allowManagedHooksOnly == true {
                    self = .silent(tr("Your organization allows only its own hooks.", "Организация разрешает только свои хуки."))
                } else {
                    self = mine.state == .installed ? .connected : .outdated
                }
            }
        }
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
    /// Unless all is well with them, the menu leads with a row about it.
    public var hooks = Hooks.notConnected
    /// There is a `claude` to ask on this Mac. Without one he knows of its sessions only what the hooks tell.
    public var claudeFound = true
    /// Every session with a tile, most pressing first, and what they come to in one line.
    public var sessions: [Tile] = []
    public var summary = ""
    /// Hands-free listening is on.
    public var handsFree = false
    /// The system's input device, for every app.
    public var mic = MicState.on
    /// The song a player has; nil when there is none.
    public var track: Track?
    /// The focus timer. In the break between two blocks it runs too: the next one begins by itself.
    public var focus = FocusPhase.off
    /// The settings as they are when the menu opens: every tick and every choice is read from here.
    public var settings = Settings()
    /// A permission missing here counts as never asked. Automation is the exception: macOS answers about it
    /// only while a player runs, so without an entry its row is left out.
    public var permissions: [Permission: PermissionStatus] = [:]
    /// See `SetupState.wholeMac`.
    public var wholeMac: String?
    /// What each brain could do when it was last asked, in the order "auto" tries them; `problem` says why one cannot answer. A brain missing here
    /// gets a plain description instead. Asking takes time (a local server is asked over HTTP), so the menu cannot
    /// do it while opening: keep the last answers, and ask again at launch, after a settings change, after
    /// `openKeys` and each time the menu opens.
    public var brains: [LLMCapabilities] = []
    /// The island is on screen (the user has not hidden it).
    public var islandVisible = true
    /// What System Settings says about launching at login.
    public var loginItem = AtLogin.unavailable
    /// How many displays are attached.
    public var displayCount = 1
    /// One of them is the Mac's own.
    public var hasBuiltInDisplay = true
    /// Global hot keys the system would not give us: the menu says so instead of showing them.
    public var refusedHotKeys: Set<HotKey> = []

    public init() {}
}
