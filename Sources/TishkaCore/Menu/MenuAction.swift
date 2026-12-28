import Foundation

/// Everything a click in the menu can mean. The menu decides nothing beyond this: the wiring
/// carries each case to the feature that owns it.
public enum MenuAction: Sendable, Equatable {
    /// Write Tishka's hooks into Claude Code's settings. Also what repairs an outdated connection.
    case connectHooks
    /// Take Tishka's hooks out of Claude Code's settings again, and only his.
    case disconnectHooks
    /// Flip hands-free listening without leaving the current app.
    case toggleHandsFree
    /// Show the island, even when hidden, and open the chat with its text field.
    case openChat
    /// The same, then send this text.
    case ask(String)
    /// Open a session, as a click on its tile does.
    case openTile(String)
    /// A command for the player that has the song.
    case music(MusicCommand)
    /// Mute or unmute the microphone for every app.
    case toggleMic
    /// Start (true) or stop the focus session.
    case focus(Bool)
    /// Change a setting: `store.update { change.apply(to: &$0) }`.
    case setting(Setting)
    /// Add (true) or remove the login item.
    case launchAtLogin(Bool)
    /// Create the keys file if it is missing, then open it.
    case openKeys
    /// The system prompt while it can still appear, otherwise the right pane of System Settings.
    case allow(Permission)
    /// The window where his form, colour and way of moving are chosen.
    case chooseLook
    /// The dance mood, for a few seconds.
    case dance
    /// A web page. Only http(s) is ever opened.
    case open(String)
    /// The project's new-issue form, with the app and macOS versions filled in.
    case reportProblem
    /// Open the log file.
    case showLog
    /// Show (true) or hide the island. The choice is remembered.
    case showIsland(Bool)
    /// Give the hot keys back and leave.
    case quit
    /// Leave and start again: the only way a running app comes to see that the screen was allowed.
    /// The platform shell arranges the new start (`AppShell.reopenAfterQuit()` on the Mac); leaving is then the same as for `quit`.
    case reopen

    /// A setting with two positions.
    public enum Flag: String, Sendable, CaseIterable {
        case sessions, agentScan, meetings, cameraCheck, music
        case health, water, bed, sounds
        case speak, dictation, dictationTidy, awake

        var keyPath: WritableKeyPath<Settings, Bool> {
            switch self {
            case .sessions: return \.sessions
            case .agentScan: return \.agentScan
            case .meetings: return \.meetings
            case .cameraCheck: return \.cameraCheck
            case .music: return \.music
            case .health: return \.health
            case .water: return \.water
            case .bed: return \.bed
            case .sounds: return \.sounds
            case .speak: return \.speak
            case .dictation: return \.dictation
            case .dictationTidy: return \.dictationTidy
            case .awake: return \.awake
            }
        }
    }

    /// One change to the settings. It names the value wanted rather than "flip", so a click means
    /// what the row said even if the setting moved while the menu was open.
    public enum Setting: Sendable, Equatable {
        case set(Flag, Bool)
        /// "auto", or an `LLMProviderID`.
        case provider(String)
        /// "system", "en" or "ru".
        case language(String)
        /// "primary" or "builtin".
        case display(String)
        /// "fn" or "rightOption".
        case dictationKey(String)
        /// What the user speaks to him, as a locale id.
        case voiceLanguage(String)
        /// His look, where there is no window to choose it in: a `MascotForm`, an `AccentPreset` (empty: the form's own colour).
        case form(String)
        case accent(String)

        public func apply(to settings: inout Settings) {
            switch self {
            case .set(let flag, let on): settings[keyPath: flag.keyPath] = on
            case .provider(let id): settings.provider = id
            case .language(let id): settings.language = id
            case .display(let id): settings.display = id
            case .dictationKey(let id): settings.dictationKey = id
            case .voiceLanguage(let id): settings.voiceLanguage = id
            case .form(let id): settings.form = id
            case .accent(let id): settings.accent = id
            }
        }
    }
}
