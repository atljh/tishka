import Foundation

/// Puts Tishka's hooks into a Claude Code settings file, and takes them out again.
///
/// Only handlers whose command, or its arguments, end with `AppInfo.hookMarker` are ours. Everything else in the file,
/// the reference's `#bob` hooks included, comes out exactly as it went in, byte for byte.
public enum HooksInstaller {
    /// The hook events Tishka listens to, in the order they are written.
    public static let events = ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PostToolBatch", "PermissionRequest",
                                "Notification", "Stop", "StopFailure", "SubagentStart", "SubagentStop", "SessionEnd", "Interrupt"]

    /// Events younger than hooks themselves, with the first Claude Code that knows them (from its changelog; `PostToolUseFailure` and
    /// `PostToolBatch` are not in there, so from the published packages). A name it does not know is not harmless: before 2.1.101 it made
    /// Claude Code ignore the whole settings file, permissions included, and since then every session opens with a warning dialog.
    static let since: [String: [Int]] = [
        "SubagentStop": [1, 0, 41], "UserPromptSubmit": [1, 0, 54], "SessionEnd": [1, 0, 85], "SubagentStart": [2, 0, 43],
        "PermissionRequest": [2, 0, 45], "PostToolUseFailure": [2, 0, 56], "StopFailure": [2, 1, 78], "PostToolBatch": [2, 1, 118],
        "Interrupt": [2, 1, 335],
    ]
    /// What a Claude Code that does not say its version is taken for: not brand-new, and not one from before the change above.
    private static let assumed = [2, 1, 101]

    /// Events whose group spells out "every tool". Elsewhere no matcher is written, which means the same.
    /// `PostToolUse` is not narrowed to Bash as in the reference: any finished tool tells us a question was answered.
    static let toolEvents: Set<String> = ["PreToolUse", "PostToolUse"]

    /// What a settings file holds of ours.
    public struct Status: Equatable, Sendable {
        public enum State: Equatable, Sendable {
            /// There is no settings file.
            case noFile
            /// None of our hooks are in it.
            case notInstalled
            /// Our hooks are there and `install` would change nothing.
            case installed
            /// Our hooks are there, but `install` would change them: an older command, another socket, a missing event.
            case outdated
            /// The file cannot be read as settings; the message says why.
            case unreadable(String)
        }
        /// Whether our hooks are in the file, and whether they are the ones `install` would write.
        public var state: State
        /// The events this file holds a hook of ours for, in the file's order.
        public var events: [String] = []
        /// `disableAllHooks` is true in this file: Claude Code runs no hooks then, unless a settings file that
        /// outranks this one (a project's outranks the user's) says false.
        public var disableAllHooks = false
        /// `allowManagedHooksOnly` is true in this file (it counts in managed settings): only the organization's hooks run.
        public var allowManagedHooksOnly = false

        public init(state: State, events: [String] = [], disableAllHooks: Bool = false, allowManagedHooksOnly: Bool = false) {
            self.state = state; self.events = events
            self.disableAllHooks = disableAllHooks; self.allowManagedHooksOnly = allowManagedHooksOnly
        }
    }

    /// What `install` or `uninstall` did to the file.
    public enum Outcome: Equatable, Sendable {
        /// The file already was as it should be; it was not written and no backup was made.
        case unchanged
        /// The file was written. `backup` is the copy of what it held before; nil when it held nothing.
        case changed(backup: URL?)
    }

    /// Why a settings file was left alone. The descriptions are for the user.
    public enum Failure: Error, Equatable, CustomStringConvertible {
        /// The file does not parse; `detail` says where.
        case invalidJSON(file: String, detail: String)
        /// It parses, but the top level or `hooks` is not what Claude Code writes; `detail` names the part.
        case unexpectedShape(file: String, detail: String)
        /// Not a regular file, too large, too many links, or the system refused; `detail` says which.
        case unreadable(file: String, detail: String)
        /// The system refused the write; `detail` is its reason.
        case unwritable(file: String, detail: String)
        /// Something else kept rewriting the file while we tried to.
        case changing(file: String)
        /// This Claude Code cannot start a program without a shell, which is how he is called on Windows.
        case tooOld(needed: String)

        /// What is wrong comes first: a row of the menu has no room for it after a path.
        public var description: String {
            switch self {
            case .invalidJSON(let path, let detail):
                return tr("Not valid JSON, \(detail): \(Paths.shown(path)) was left alone.",
                          "Некорректный JSON, \(detail): файл \(Paths.shown(path)) не тронут.")
            case .unexpectedShape(let path, let detail):
                return tr("Not Claude Code settings (\(detail)): \(Paths.shown(path)) was left alone.",
                          "Не похоже на настройки Claude Code (\(detail)): файл \(Paths.shown(path)) не тронут.")
            case .unreadable(let path, let detail):
                return tr("Could not read \(Paths.shown(path)) (\(detail)).", "Не удалось прочитать \(Paths.shown(path)) (\(detail)).")
            case .unwritable(let path, let detail):
                return tr("Could not write \(Paths.shown(path)) (\(detail)).", "Не удалось записать \(Paths.shown(path)) (\(detail)).")
            case .changing(let path):
                return tr("\(Paths.shown(path)) kept changing while it was being updated. Try again.",
                          "\(Paths.shown(path)) менялся, пока его обновляли. Попробуйте ещё раз.")
            case .tooOld(let needed):
                return tr("On Windows this takes Claude Code \(needed) or newer. Update it and try again.",
                          "На Windows нужен Claude Code \(needed) или новее. Обновите его и попробуйте ещё раз.")
            }
        }
    }

    // MARK: The command

    /// What a hook of ours runs: a line for the shell, or, where there are `args`, a program that Claude Code starts itself.
    struct Call: Equatable {
        var command: String
        var args: [String]?
    }

    /// On Windows it is Tishka's own `tishka hook`. A line would have to suit two shells, Git Bash and PowerShell, whichever
    /// is there; and the program can tell which window its session is in, which no variable says.
    #if os(Windows)
    static func call(socket: URL) -> Call { 
        // The app and the commands are two programs side by side, and only one of them is for this.
        .program((Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).deletingLastPathComponent().appendingPathComponent("tishka.exe"), socket: socket)
    }
    #else
    static func call(socket: URL) -> Call { Call(command: command(socket: socket)) }
    #endif

    /// The first Claude Code that knows `args`. An older one would pass over them and start the program as if by a double click.
    static let argsSince = [2, 1, 139]

    /// The hook command: posts the hook's JSON to the socket, gives up after a second, prints nothing and always succeeds.
    /// `-q` comes first or it does nothing: the user's own `.curlrc` may ask for retries, or for output that Claude would read.
    /// The default socket is spelled with `$HOME`, so a settings file shared between Macs keeps working.
    public static func command(socket: URL = Paths.socket) -> String {
        let path = socket.standardizedFileURL.path
        let spelled = path == Paths.usualSocket.standardizedFileURL.path ? "\"$HOME/.tishka/hook.sock\"" : "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "curl -q -m 1 --unix-socket \(spelled) -H 'Content-Type: application/json' "
            + "-H \"\(AppInfo.appHeader): $__CFBundleIdentifier\" -H \"\(AppInfo.termHeader): $TERM_PROGRAM\" "
            + "--data-binary @- http://localhost/event >/dev/null 2>&1 || true \(AppInfo.hookMarker)"
    }

    /// The events `install` writes for a Claude Code of that version (as `claude --version` prints it; nil: not known).
    public static func events(for claudeVersion: String?) -> [String] {
        events.filter { knows($0, claudeVersion) == true }
    }

    // MARK: Files

    /// - Parameters:
    ///   - file: a Claude Code settings file; it need not exist.
    ///   - socket: where the app listens: hooks that post elsewhere count as outdated.
    ///   - claudeVersion: what `claude --version` printed, nil when not known.
    public static func status(file: URL = Paths.claudeUserSettings, socket: URL = Paths.socket, claudeVersion: String? = nil) -> Status {
        do {
            let target = try ClaudeSettingsFile.resolved(file)
            guard let original = try ClaudeSettingsFile.contents(of: target, named: file) else { return Status(state: .noFile) }
            let settings = try parsed(text(of: original.data), file)
            let wanted = try adding(to: settings, call: call(socket: socket), claudeVersion: claudeVersion, file: file)
            let ours = ourEvents(settings)
            return Status(state: ours.isEmpty ? .notInstalled : wanted == settings ? .installed : .outdated, events: ours,
                          disableAllHooks: settings["disableAllHooks"]?.bool == true, allowManagedHooksOnly: settings["allowManagedHooksOnly"]?.bool == true)
        } catch {
            return Status(state: .unreadable("\(error)"))
        }
    }

    /// Adds our hooks, or brings the ones that are there up to date, in place. A missing file is created (0600).
    /// Before an existing file is changed, a copy of it is kept next to it; the last three copies stay.
    /// - Throws: `Failure`; the file is untouched then.
    @discardableResult
    public static func install(file: URL = Paths.claudeUserSettings, socket: URL = Paths.socket, claudeVersion: String? = nil) throws -> Outcome {
        let call = call(socket: socket)
        if call.args != nil, let version = claudeVersion.flatMap(version), version.lexicographicallyPrecedes(argsSince) {
            throw Failure.tooOld(needed: argsSince.map(String.init).joined(separator: "."))
        }
        return try edit(file) { try adding(to: $0, call: call, claudeVersion: claudeVersion, file: file) }
    }

    /// Removes our hooks and what they alone held up: a group, an event, the `hooks` object. Nothing else changes.
    /// - Throws: `Failure`; the file is untouched then.
    @discardableResult
    public static func uninstall(file: URL = Paths.claudeUserSettings) throws -> Outcome {
        try edit(file) { try removing(from: $0, file: file) }
    }

    /// "Nothing to change" is decided on values, not on text: a file that only looks different is not rewritten.
    private static func edit(_ file: URL, _ change: (JSONValue) throws -> JSONValue) throws -> Outcome {
        try ClaudeSettingsFile.rewrite(file) { data in
            let source = text(of: data), settings = try parsed(source, file), next = try change(settings)
            if next == settings { return nil }
            let edited = JSONPatch.apply(next, to: source, holding: settings)
            // Whatever goes wrong in there must not cost the user their settings.
            guard (try? JSONValue.parse(edited)) == next else {
                throw Failure.unwritable(file: file.path, detail: tr("the result would not read back as it should", "результат прочитался бы неверно"))
            }
            return edited
        }
    }

    // MARK: Values

    /// Blank, or no file at all, counts as an empty object, as it does for Claude Code.
    private static func text(of data: Data?) -> Data {
        guard let data, data.contains(where: { !" \t\r\n".utf8.contains($0) }) else { return Data("{}\n".utf8) }
        return data
    }

    private static func parsed(_ data: Data, _ file: URL) throws -> JSONValue {
        do {
            return try JSONValue.parse(data)
        } catch let error as JSONError {
            let line = data.prefix(error.offset).count { $0 == UInt8(ascii: "\n") } + 1
            throw Failure.invalidJSON(file: file.path, detail: tr("line \(line)", "строка \(line)"))
        }
    }

    /// nil: only a version can tell, and the version is not known.
    static func knows(_ event: String, _ claudeVersion: String?) -> Bool? {
        guard let first = since[event] else { return true }
        guard let version = claudeVersion.flatMap(version) else { return assumed.lexicographicallyPrecedes(first) ? nil : true }
        return !version.lexicographicallyPrecedes(first)
    }

    /// The first `1.2.3` in what `claude --version` printed.
    static func version(_ text: String) -> [Int]? {
        for word in text.split(whereSeparator: { !($0.isASCII && ($0.isNumber || $0 == ".")) }) {
            let parts = word.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            if parts.count >= 3, !parts.contains(nil) { return parts.prefix(3).compactMap { $0 } }
        }
        return nil
    }

    static func isOurs(_ handler: JSONValue) -> Bool {
        handler["args"]?.array?.last == .string(AppInfo.hookMarker)
            || handler["command"]?.string?.split(whereSeparator: \.isWhitespace).last.map { $0 == AppInfo.hookMarker } ?? false
    }

    /// The events `settings` holds a hook of ours for.
    static func ourEvents(_ settings: JSONValue) -> [String] {
        (settings["hooks"]?.members ?? []).filter { ($0.value.array ?? []).contains(where: holdsOurs) }.map(\.key)
    }

    /// The `hooks` of `settings`, nil when there are none. A key written twice means its last value to Claude Code; which one the
    /// person meant nobody can tell, and taking one out could bring the other to life. So `hooks` or an event written twice is refused.
    private static func hooks(in settings: JSONValue, _ file: URL) throws -> JSONValue? {
        guard let members = settings.members else {
            throw Failure.unexpectedShape(file: file.path, detail: tr("the top level is not an object", "на верхнем уровне не объект"))
        }
        let hooks = settings["hooks"]
        for keys in [members.map(\.key).filter { $0 == "hooks" }, (hooks?.members ?? []).map(\.key)] {
            if let double = Dictionary(grouping: keys, by: { $0 }).first(where: { $1.count > 1 })?.key {
                throw Failure.unexpectedShape(file: file.path, detail: tr("\"\(double)\" is in it twice", "\"\(double)\" встречается дважды"))
            }
        }
        return hooks
    }

    /// `settings` with our hooks as they should be. Equal to `settings` when there is nothing to do.
    static func adding(to settings: JSONValue, call: Call, claudeVersion: String?, file: URL) throws -> JSONValue {
        let before = try hooks(in: settings, file)
        if let before, before.members == nil {
            throw Failure.unexpectedShape(file: file.path, detail: tr("\"hooks\" is not an object", "\"hooks\" не объект"))
        }
        // Ours where we no longer belong: events we stopped listening to, and those this Claude Code would not know.
        var hooks = removingOurs(from: before ?? .object([])) { !events.contains($0) || knows($0, claudeVersion) == false }
        for event in events {
            let known = knows(event, claudeVersion)
            if known == false { continue }
            let present = hooks[event]
            guard let groups = present == nil ? [] : present?.array else {
                if known == nil { continue }
                throw Failure.unexpectedShape(file: file.path, detail: tr("\"hooks.\(event)\" is not a list", "\"hooks.\(event)\" не список"))
            }
            // Version not known: one of ours that is already there is kept current, none is added.
            if known == nil, !groups.contains(where: holdsOurs) { continue }
            hooks[event] = .array(placing(call, in: groups, event: event))
        }
        return settling(hooks, in: settings, had: before)
    }

    /// `settings` without our hooks.
    static func removing(from settings: JSONValue, file: URL) throws -> JSONValue {
        // A "hooks" that is not an object holds nothing of ours.
        guard let before = try hooks(in: settings, file), before.members != nil else { return settings }
        return settling(removingOurs(from: before) { _ in true }, in: settings, had: before)
    }

    /// Puts `hooks` back. An object we emptied goes; one that was empty before stays.
    private static func settling(_ hooks: JSONValue, in settings: JSONValue, had before: JSONValue?) -> JSONValue {
        var settings = settings
        if hooks.members?.isEmpty == true, before?.members?.isEmpty != true {
            settings["hooks"] = Optional<JSONValue>.none
        } else {
            settings["hooks"] = .some(hooks)
        }
        return settings
    }

    private static func holdsOurs(_ group: JSONValue) -> Bool { (group["hooks"]?.array ?? []).contains(where: isOurs) }

    /// Our handler for `event`, current, exactly once in `groups`: where it already is when that is possible,
    /// else in a group of its own at the end.
    private static func placing(_ call: Call, in groups: [JSONValue], event: String) -> [JSONValue] {
        func everything(_ group: JSONValue) -> Bool {
            guard let matcher = group["matcher"] else { return true }
            return matcher == .string("") || matcher == .string("*")
        }
        // Claude Code waits for no hook of ours (`Interrupt` ignores `async`, but the user can go on meanwhile), except the one that
        // says the session is over: a `claude -p` that is leaving kills what still runs in the background, and that event would be
        // lost. Milliseconds; a second at most, if he hangs.
        let background: JSONValue? = event == "SessionEnd" ? .none : true
        let args: JSONValue? = call.args.map { .array($0.map(JSONValue.string)) }
        var groups = groups
        let mine = groups.indices.filter { holdsOurs(groups[$0]) }
        if mine.count == 1, var handlers = groups[mine[0]]["hooks"]?.array, handlers.filter(isOurs).count == 1,
           handlers.count == 1 || everything(groups[mine[0]]), let index = handlers.firstIndex(where: isOurs) {
            handlers[index]["type"] = .some(.string("command"))
            handlers[index]["command"] = .some(.string(call.command))
            handlers[index]["args"] = args
            handlers[index]["async"] = background
            groups[mine[0]]["hooks"] = .some(.array(handlers))
            // A group that is ours alone gets its matcher back; one we share already matches everything.
            if !everything(groups[mine[0]]) {
                groups[mine[0]]["matcher"] = toolEvents.contains(event) ? .some(.string("*")) : Optional<JSONValue>.none
            }
            return groups
        }
        var handler: JSONValue = ["type": "command", "command": .string(call.command)]
        handler["args"] = args
        handler["async"] = background
        let group: [JSONValue.Member] = (toolEvents.contains(event) ? [.init("matcher", .string("*"))] : []) + [.init("hooks", .array([handler]))]
        return removingOurs(groups) + [.object(group)]
    }

    /// The groups without our handlers. A group that held only ours goes with them.
    private static func removingOurs(_ groups: [JSONValue]) -> [JSONValue] {
        var kept: [JSONValue] = []
        for var group in groups {
            if let handlers = group["hooks"]?.array, handlers.contains(where: isOurs) {
                let others = handlers.filter { !isOurs($0) }
                if others.isEmpty { continue }
                group["hooks"] = .some(.array(others))
            }
            kept.append(group)
        }
        return kept
    }

    /// The `hooks` object without our handlers in the events `selected` picks. An event we emptied goes.
    private static func removingOurs(from hooks: JSONValue, in selected: (String) -> Bool) -> JSONValue {
        var hooks = hooks
        for member in hooks.members ?? [] where selected(member.key) {
            guard let groups = member.value.array else { continue }
            let kept = removingOurs(groups)
            if kept == groups { continue }
            if kept.isEmpty { hooks[member.key] = Optional<JSONValue>.none } else { hooks[member.key] = .some(.array(kept)) }
        }
        return hooks
    }
}

extension HooksInstaller.Call {
    /// `tishka hook` of that very copy. The socket is named only when it is not where he looks by himself.
    static func program(_ program: URL, socket: URL, usual: URL = Paths.usualSocket) -> Self {
        let own = socket.standardizedFileURL.path == usual.standardizedFileURL.path
        return Self(command: program.path, args: ["hook"] + (own ? [] : [socket.path]) + [AppInfo.hookMarker])
    }
}
