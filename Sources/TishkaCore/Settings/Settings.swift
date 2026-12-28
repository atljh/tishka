import Foundation
import Observation

/// Everything the user can switch, in one file: `~/.tishka/settings.json`.
/// A key missing from the file takes the default below, so new settings need no migration.
public struct Settings: Codable, Equatable, Sendable {
    // MARK: Island
    /// Show AI coding sessions: tiles, questions, moods, chimes.
    public var sessions = true
    /// Sound effects.
    public var sounds = false
    /// "system", "en" or "ru".
    public var language = "system"
    /// Which display the island lives on: "primary" (the one with the menu bar) or "builtin" (the Mac's own, with the notch).
    public var display = "primary"
    /// The island is hidden; the menu bar icon brings it back, and so does opening the app again.
    public var hidden = false

    /// The key for the chat, with Space: "control" or "command". ⌥⇧Space brings it as well.
    public var chatKey = "control"
    /// The same as a key; anything unknown is ⌃Space.
    public var chatHotKey: HotKey { chatKey == "command" ? .chatCommand : .chat }

    // MARK: Look
    /// The form he takes: one of `MascotForm` ("whirl", "aurora", ...).
    public var form = "whirl"
    /// His colour: empty for the form's own, an `AccentPreset` id ("blue", "pink", ...) or "#RRGGBB".
    public var accent = ""
    /// A pattern of your own for the irises of "gaze": one third of it as SVG path data (absolute M, L, C and Z) in a box
    /// 300 wide with the pupil in the middle. Empty: his own eyes.
    public var iris = ""
    /// What that pattern becomes while there is work to do. Drawn with the same commands, the one flows into the other.
    public var irisAwake = ""
    /// "calm" (at rest, a slow breath now and then), "lively" (always gently moving) or "reduced" (cross-fades only).
    /// The system's Reduce Motion wins over all three.
    public var motion = "calm"

    // MARK: Brain
    /// "auto" (the first that can answer: Claude, Gemini, local, on-device), or one of `LLMProviderID`.
    public var provider = "auto"
    public var claudeFast = "claude-haiku-5-5"
    public var claudeStrong = "claude-sonnet-5-6"
    public var geminiFast = "gemini-flash-latest"
    public var geminiStrong = "gemini-pro-latest"
    public var localURL = "http://localhost:11434/v1/"
    public var localFast = "qwen3-vl:8b-instruct"
    /// Empty: the same as `localFast`.
    public var localStrong = ""

    // MARK: Voice
    /// The last choice made with ⌘D in the chat: it listens when it is opened again.
    public var chatListens = false
    /// Read replies to spoken questions out loud.
    public var speak = false
    /// The language he listens in: a locale id ("en-US", "ru-RU"), or "system" for the first of the system's languages.
    public var voiceLanguage = "en-US"
    /// A system voice identifier; empty picks the best voice for the language.
    public var voice = ""
    /// Hold a key anywhere to dictate.
    public var dictation = true
    /// "fn" or "rightOption" (on a Mac whose Globe key switches the input source, fn is taken).
    public var dictationKey = "fn"
    /// Tidy the transcript with the fast model to suit the app it lands in. Off: paste what was heard.
    public var dictationTidy = true
    /// Names and terms the transcriber should know.
    public var vocabulary: [String] = []

    // MARK: Ambient
    /// The next meeting, from the user's calendar. Off until the user wants it: switching it on is what asks for the calendar.
    public var meetings = false
    /// A camera preview shortly before a meeting that has a call link.
    public var cameraCheck = false
    public var music = true
    public var water = true
    public var bed = true
    /// Battery, memory and disk warnings.
    public var health = true
    /// Keep the Mac awake while a coding session works.
    public var awake = true
    /// Notice other coding agents (Codex, Cursor, OpenCode, Copilot, Gemini, Antigravity) by their processes.
    public var agentScan = true

    public init() {}

    /// Reads a settings file's bytes. Unknown keys are ignored; a key of the wrong type falls back
    /// to its default without taking the rest of the file with it.
    public static func decode(_ data: Data) -> Settings {
        guard let file = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let defaults = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(Settings()))) as? [String: Any]
        else { return Settings() }
        func make(_ object: [String: Any]) -> Settings? {
            (try? JSONSerialization.data(withJSONObject: object)).flatMap { try? JSONDecoder().decode(Settings.self, from: $0) }
        }
        if let all = make(defaults.merging(file) { _, new in new }) { return all }
        var good = defaults   // some key has the wrong type: keep every key that fits
        for (key, value) in file where defaults[key] != nil {
            var attempt = good
            attempt[key] = value
            if make(attempt) != nil { good = attempt }
        }
        return make(good) ?? Settings()
    }

    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data("{}".utf8)
    }
}

/// The settings, live. One per app; every feature reads `value` and may `observe` changes.
@MainActor @Observable
public final class SettingsStore {
    public private(set) var value: Settings
    /// The file was there, but not to be read as settings: he goes by the defaults, and the user should hear of it.
    @ObservationIgnored public let isBroken: Bool
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private var observers: [@MainActor (_ old: Settings, _ new: Settings) -> Void] = []

    /// - Parameter file: nil keeps the settings in memory only (tests).
    public init(file: URL? = Paths.settings) {
        self.file = file
        let there = file.flatMap { try? Data(contentsOf: $0) } ?? Data()
        isBroken = !there.isEmpty && (try? JSONValue.parse(there))?.members == nil
        value = isBroken ? Settings() : Settings.decode(there)   // what Foundation lets pass (a comma too many) could not be written back
    }

    /// Change settings, save them and tell the observers. Does nothing if nothing changed.
    public func update(_ change: (inout Settings) -> Void) {
        let old = value
        var new = value
        change(&new)
        guard new != old else { return }
        value = new
        save(after: old)
        for observer in observers { observer(old, new) }
    }

    /// Called after every change, with the settings before and after.
    public func observe(_ observer: @escaping @MainActor (_ old: Settings, _ new: Settings) -> Void) {
        observers.append(observer)
    }

    /// Only what has changed goes into the file, over what it holds by now: the user's own edits and a newer version's keys
    /// stay as they are, and a default nobody has touched stays out of it, so that a later version's counts.
    private func save(after old: Settings) {
        guard let file else { return }
        do {
            let target = try ClaudeSettingsFile.resolved(file)   // a link stays a link
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            var there = try ClaudeSettingsFile.contents(of: target, named: file)?.data ?? Data()
            if (try? JSONValue.parse(there))?.members == nil {
                // One comma short of right, perhaps: kept beside the new one.
                if !there.isEmpty { try there.write(to: target.appendingPathExtension("broken"), options: .atomic) }
                there = Data("{}\n".utf8)
            }
            let held = try JSONValue.parse(there), before = try JSONValue.parse(old.encoded())
            var wanted = held
            for new in try JSONValue.parse(value.encoded()).members ?? [] where before[new.key] != new.value { wanted[new.key] = new.value }
            try JSONPatch.apply(wanted, to: there, holding: held).write(to: target, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        } catch {
            Log.error("settings: could not save: \(error.localizedDescription)")
        }
    }
}
