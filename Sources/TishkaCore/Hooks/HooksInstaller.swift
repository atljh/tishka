import Foundation

/// Puts Tishka's hooks into a Claude Code settings file, and takes them out again.
///
/// Only handlers whose command ends with `AppInfo.hookMarker` are ours. Everything else in the file,
/// the reference's `#bob` hooks included, comes out exactly as it went in.
public enum HooksInstaller {
    /// The hook events Tishka listens to, in the order they are written.
    public static let events = ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest", "Notification",
                                "Stop", "StopFailure", "SubagentStart", "SubagentStop", "SessionEnd", "Interrupt"]

    /// Events an older Claude Code does not know, with the first version that does. An unknown event name in a
    /// settings file is not harmless: such a version opens every interactive session with a warning dialog
    /// (hooks reference, "PreSkillShellCommand"). So these are written only for a version known to be new enough.
    static let since: [String: [Int]] = ["Interrupt": [2, 1, 335]]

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

        public var description: String {
            switch self {
            case .invalidJSON(let file, let detail):
                return tr("\(file) is not valid JSON, so it was left alone (\(detail)).", "\(file): некорректный JSON, файл не тронут (\(detail)).")
            case .unexpectedShape(let file, let detail):
                return tr("\(file) does not look like Claude Code settings, so it was left alone (\(detail)).",
                          "\(file) не похож на настройки Claude Code, файл не тронут (\(detail)).")
            case .unreadable(let file, let detail):
                return tr("Could not read \(file) (\(detail)).", "Не удалось прочитать \(file) (\(detail)).")
            case .unwritable(let file, let detail):
                return tr("Could not write \(file) (\(detail)).", "Не удалось записать \(file) (\(detail)).")
            case .changing(let file):
                return tr("\(file) kept changing while it was being updated. Try again.", "\(file) менялся, пока его обновляли. Попробуйте ещё раз.")
            }
        }
    }

    // MARK: The command

    /// The hook command: posts the hook's JSON to the socket, gives up after a second, prints nothing and always succeeds.
    /// The default socket is spelled with `$HOME`, so a settings file shared between Macs keeps working.
    public static func command(socket: URL = Paths.socket) -> String {
        let usual = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".tishka/hook.sock")
        let path = socket.standardizedFileURL.path
        let spelled = path == usual.standardizedFileURL.path ? "\"$HOME/.tishka/hook.sock\"" : "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "curl -s -m 1 -o /dev/null --unix-socket \(spelled) -H 'Content-Type: application/json' "
            + "-H \"\(AppInfo.appHeader): $__CFBundleIdentifier\" -H \"\(AppInfo.termHeader): $TERM_PROGRAM\" "
            + "--data-binary @- http://localhost/event || true \(AppInfo.hookMarker)"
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
            let settings = try parsed(original.data, file)
            let wanted = try adding(to: settings, command: command(socket: socket), claudeVersion: claudeVersion, file: file)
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
        try edit(file) { try adding(to: $0, command: command(socket: socket), claudeVersion: claudeVersion, file: file) }
    }

    /// Removes our hooks and what they alone held up: a group, an event, the `hooks` object. Nothing else changes.
    /// - Throws: `Failure`; the file is untouched then.
    @discardableResult
    public static func uninstall(file: URL = Paths.claudeUserSettings) throws -> Outcome {
        try edit(file) { try removing(from: $0, file: file) }
    }

    /// "Nothing to change" is decided on values, not on text: a file that only looks different is not rewritten.
    /// What is written is what Claude Code writes itself: `JSON.stringify(value, null, 2)` and a newline.
    private static func edit(_ file: URL, _ change: (JSONValue) throws -> JSONValue) throws -> Outcome {
        try ClaudeSettingsFile.rewrite(file) { data in
            let settings = try parsed(data, file)
            let next = try change(settings)
            return next == settings ? nil : Data((next.serialized(indent: "  ") + "\n").utf8)
        }
    }

    // MARK: Values

    /// Blank counts as an empty object, as it does for Claude Code.
    static func parsed(_ data: Data?, _ file: URL) throws -> JSONValue {
        guard let data, data.contains(where: { !" \t\r\n".utf8.contains($0) }) else { return .object([]) }
        do {
            return try JSONValue.parse(data)
        } catch {
            throw Failure.invalidJSON(file: file.path, detail: "\(error)")
        }
    }

    /// nil: only a version can tell, and the version is not known.
    static func knows(_ event: String, _ claudeVersion: String?) -> Bool? {
        guard let first = since[event] else { return true }
        guard let version = claudeVersion.flatMap(version) else { return nil }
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
        handler["command"]?.string?.split(whereSeparator: \.isWhitespace).last.map { $0 == AppInfo.hookMarker } ?? false
    }

    /// The events `settings` holds a hook of ours for.
    static func ourEvents(_ settings: JSONValue) -> [String] {
        (settings["hooks"]?.members ?? []).filter { ($0.value.array ?? []).contains(where: holdsOurs) }.map(\.key)
    }

    private static func notAnObject(_ file: URL) -> Failure {
        .unexpectedShape(file: file.path, detail: tr("the top level is not an object", "на верхнем уровне не объект"))
    }

    /// `settings` with our hooks as they should be. Equal to `settings` when there is nothing to do.
    static func adding(to settings: JSONValue, command: String, claudeVersion: String?, file: URL) throws -> JSONValue {
        guard case .object = settings else { throw notAnObject(file) }
        let before = settings["hooks"]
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
            hooks[event] = .array(placing(command, in: groups, event: event))
        }
        return settling(hooks, in: settings, had: before)
    }

    /// `settings` without our hooks.
    static func removing(from settings: JSONValue, file: URL) throws -> JSONValue {
        guard case .object = settings else { throw notAnObject(file) }
        // A "hooks" that is not an object holds nothing of ours.
        guard let before = settings["hooks"], before.members != nil else { return settings }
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
    private static func placing(_ command: String, in groups: [JSONValue], event: String) -> [JSONValue] {
        func everything(_ group: JSONValue) -> Bool {
            guard let matcher = group["matcher"] else { return true }
            return matcher == .string("") || matcher == .string("*")
        }
        var groups = groups
        let mine = groups.indices.filter { holdsOurs(groups[$0]) }
        if mine.count == 1, var handlers = groups[mine[0]]["hooks"]?.array, handlers.filter(isOurs).count == 1,
           handlers.count == 1 || everything(groups[mine[0]]), let index = handlers.firstIndex(where: isOurs) {
            handlers[index]["type"] = .some(.string("command"))
            handlers[index]["command"] = .some(.string(command))
            handlers[index]["async"] = .some(.bool(true))
            groups[mine[0]]["hooks"] = .some(.array(handlers))
            // A group that is ours alone gets its matcher back; one we share already matches everything.
            if !everything(groups[mine[0]]) {
                groups[mine[0]]["matcher"] = toolEvents.contains(event) ? .some(.string("*")) : Optional<JSONValue>.none
            }
            return groups
        }
        let handler: JSONValue = .object([.init("type", .string("command")), .init("command", .string(command)), .init("async", .bool(true))])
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
