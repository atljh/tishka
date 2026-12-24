import Foundation

/// Turns one Claude Code hook payload into what the island may show. The payload goes no further:
/// a prompt becomes a short masked title, a tool call one short line, a path its last part.
///
/// Safe to call from any thread. It remembers one thing: which permissions nobody has answered yet and who
/// asked for them, so that other work going on in the same session is not taken for the answer.
public final class HookMapper: @unchecked Sendable {
    /// The agent name every event carries.
    public static let agent = "Claude Code"
    /// Our own event, not one of Claude Code's: he dances. It belongs to no session.
    public static let danceEvent = "TishkaDance"

    /// Notification types that mean somebody has to answer. The rest (`idle_prompt`, `agent_completed`,
    /// `auth_success`…) say nothing `Stop` has not said already.
    static let waitingTypes: Set<String> = ["permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input", "quota_auto_resume_stale"]

    /// A permission request that nothing has answered yet.
    private struct Question {
        var session: String
        /// `agent_id` of the subagent that asked; nil for the main conversation.
        var asker: String?
        /// Which tool call it is about (`ToolLine.key`).
        var call: Int
        /// It asks to start a subagent, so a subagent starting is the answer.
        var spawns: Bool
        /// When, by `uptime`.
        var asked: TimeInterval
    }

    /// `turned`: the main conversation ended a turn or began one. `elsewhere`: something that answers no permission request.
    private enum Activity { case started, finished, spawned, stopped, turned, elsewhere }
    private enum Effect { case none, keepsWaiting, answers }

    /// Oldest first. Several subagents may ask at once, and the session waits as long as one of them does.
    private var questions: [Question] = []
    private let uptime: @Sendable () -> TimeInterval
    private let lock = NSLock()
    /// Questions remembered at once, of all sessions together; the oldest is forgotten first.
    static let questionLimit = 64
    /// Nobody reads a question, answers it and has Claude come up with the next call in less than this.
    private static let breath: TimeInterval = 1

    public convenience init() { self.init(uptime: { ProcessInfo.processInfo.systemUptime }) }

    init(uptime: @escaping @Sendable () -> TimeInterval) { self.uptime = uptime }

    /// The events for one payload: none when it says nothing the island shows.
    /// - Parameters:
    ///   - app: the `X-Tishka-App` header (the bundle id of the app the session runs in), as received.
    ///   - term: the `X-Tishka-Term` header (`$TERM_PROGRAM`), used when there is no bundle id.
    public func events(for payload: JSONValue, app: String?, term: String?) -> [IslandEvent] {
        guard let name = payload["hook_event_name"]?.string else { return [] }
        if name == Self.danceEvent { return [IslandEvent(mood: .dance, text: tr("dance break!", "танцевальная пауза!"))] }
        guard let session = Self.session(payload["session_id"]) else { return [] }

        let bare = IslandEvent(session: session, agent: Self.agent, project: Self.project(payload["cwd"]), app: Self.app(header: app, term: term))
        var event = bare
        let tool = payload["tool_name"]?.string ?? ""
        let input = payload["tool_input"]
        let actor = payload["agent_id"]?.string.flatMap { $0.isEmpty ? nil : String($0.prefix(128)) }
        /// Which call this is, worked out only when a question is pending.
        let call = { ToolLine.key(tool: tool, input: input) }
        var effect = Effect.none

        switch name {
        case "UserPromptSubmit":
            // Not only what the user types: a background subagent's report comes in this way too.
            effect = self.effect(of: .turned, call, by: actor, in: session)
            event.mood = .listening
            event.text = tr("on it", "взялся")
            event.newTurn = true
            event.title = Self.title(payload)
        case "PreToolUse":
            event.mood = .working
            event.text = Self.nonEmpty(ToolLine.line(tool: tool, input: input))
            effect = self.effect(of: .started, call, by: actor, in: session)
        case "PostToolUse":
            if tool == "Bash" {
                (event.badge, event.merged) = BashResult.finished(command: input?["command"]?.string ?? "", response: payload["tool_response"])
            }
            effect = self.effect(of: .finished, call, by: actor, in: session)
        case "PostToolUseFailure":
            event.mood = .failed
            event.text = tr("that didn't work", "не получилось")
            // Broken off is not "Tests failed".
            if payload["is_interrupt"]?.bool != true { event.badge = BashResult.failed(command: input?["command"]?.string ?? "") }
            effect = self.effect(of: .finished, call, by: actor, in: session)
        case "PermissionRequest":
            // In this mode Claude Code refuses by itself: there is nobody to ask.
            guard payload["permission_mode"]?.string != "dontAsk" else { return [] }
            event.mood = .needsYou
            event.text = ToolLine.question(tool: tool, input: input)
            ask(Question(session: session, asker: actor, call: call(), spawns: tool == "Agent" || tool == "Task", asked: uptime()))
        case "Notification" where ["elicitation_response", "elicitation_complete"].contains(payload["notification_type"]?.string):
            effect = self.effect(of: .elsewhere, call, by: actor, in: session)
        case "Notification":
            // ponytail: who waits is not said, so a question we know only from here (a sandbox's network request, an MCP server's
            // form) is not remembered, and anything the session does next counts as the answer, work beside it included.
            guard Self.waits(payload["notification_type"]) else { return [] }
            // For what, it does not say either: without text it does not replace a question the island already shows.
            event.mood = .needsYou
        case "Stop" where Self.helpersAtWork(payload["background_tasks"]):
            // The turn is over, the work is not: their reports start the next one.
            effect = self.effect(of: .turned, call, by: actor, in: session)
            event.mood = .working
            event.text = tr("waiting for helpers", "ждёт помощников")
        case "Stop":
            forget(session)
            event.mood = .done
            event.text = tr("done", "готово")
        case "StopFailure":
            forget(session)
            event.mood = .failed
            event.text = tr("hit an error", "остановился из-за ошибки")
            event.turnEnded = true
        case "SubagentStart":
            event.mood = .working
            event.text = tr("calling in help", "зовёт помощников")
            effect = self.effect(of: .spawned, call, by: actor, in: session)
        case "SubagentStop":
            // Claude Code's own helpers (prompt suggestions, side questions) come with an empty type: nobody's work, no sign of an answer.
            guard payload["agent_type"]?.string != "" else { return [] }
            effect = self.effect(of: .stopped, call, by: actor, in: session)
        case "SessionEnd":
            forget(session)
            event.sessionEnded = true
        case "Interrupt":
            forget(session)
            event.interrupted = true
        default:
            return []
        }

        switch effect {
        case .none:
            return [event]
        case .keepsWaiting:
            // Nothing to show and the question stands: a bare event would say "it moved on".
            if event == bare { return [] }
            event.keepsWaiting = true
            return [event]
        case .answers:
            // A badge or a failed call does not by itself say "the question is answered": say it first.
            return event != bare && (event.mood == nil || event.mood == .failed) ? [bare, event] : [event]
        }
    }

    // MARK: Waiting sessions

    private func ask(_ question: Question) {
        lock.lock(); defer { lock.unlock() }
        questions.append(question)
        if questions.count > Self.questionLimit { questions.removeFirst() }
    }

    private func forget(_ session: String) {
        lock.lock(); defer { lock.unlock() }
        questions.removeAll { $0.session == session }
    }

    /// Takes out the questions some activity in a session answers, and says what that means for the session.
    private func effect(of activity: Activity, _ call: () -> Int, by actor: String?, in session: String) -> Effect {
        lock.lock(); defer { lock.unlock() }
        guard questions.contains(where: { $0.session == session }) else { return .none }
        let key = call(), now = uptime()
        questions.removeAll { question in
            guard question.session == session else { return false }
            switch activity {
            // The asker starting another call has moved on. Two that say nothing: the same call again, its own `PreToolUse` arriving
            // late (hooks are separate processes and may overtake each other), and a call made in the same breath, which runs beside it.
            case .started: return actor == question.asker && key != question.call && now - question.asked >= Self.breath
            // The call asked about has run. Another call finishing is one that ran beside it.
            case .finished: return actor == question.asker && key == question.call
            case .spawned: return question.spawns
            case .stopped: return actor != nil && actor == question.asker
            // What a subagent asked outlives the main conversation's turn.
            case .turned: return question.asker == nil
            case .elsewhere: return false
            }
        }
        return questions.contains { $0.session == session } ? .keepsWaiting : .answers
    }

    // MARK: Fields

    private static func nonEmpty(_ text: String) -> String? { text.isEmpty ? nil : text }

    /// A session id we accept: short, printable, and not one of the ids the app keeps for itself.
    /// The socket takes events about coding sessions only; it cannot speak for the hands or the Mac.
    static func session(_ value: JSONValue?) -> String? {
        guard let id = value?.string, (1...128).contains(id.utf8.count), id.utf8.allSatisfy({ (0x21...0x7E).contains($0) }),
              id != SessionID.hands, id != SessionID.ambient, !SessionID.isAgent(id) else { return nil }
        return id
    }

    /// The folder name of the working directory, never the path.
    static func project(_ cwd: JSONValue?) -> String? {
        guard let path = cwd?.string else { return nil }
        return nonEmpty(HookText.short(HookText.basename(HookText.head(path, 4_096))))
    }

    /// Claude Code's own title for the session when it has one, else the start of what the user asked.
    static func title(_ payload: JSONValue) -> String? {
        if let named = payload["session_title"]?.string, let title = nonEmpty(HookText.short(named)) { return title }
        return nonEmpty(HookText.title(prompt: payload["prompt"]?.string ?? ""))
    }

    /// Whether subagents or a workflow are still at it (Claude Code 2.1.145 says so). A shell or a monitor left running is no work
    /// to wait for: a development server never ends.
    private static func helpersAtWork(_ tasks: JSONValue?) -> Bool {
        (tasks?.array ?? []).contains { ["subagent", "workflow"].contains($0["type"]?.string) }
    }

    /// No type (older Claude Code) or an empty one still counts as waiting; any other value must be a waiting type.
    static func waits(_ type: JSONValue?) -> Bool {
        switch type {
        case nil, .null?: return true
        case .string(let name)?: return name.isEmpty || waitingTypes.contains(name)
        default: return false
        }
    }

    /// The app the session runs in: its bundle id when the hook sent one, else the terminal's `$TERM_PROGRAM`.
    static func app(header: String?, term: String?) -> String? {
        if let id = header?.trimmingCharacters(in: .whitespacesAndNewlines), isBundleID(id) { return id }
        if let name = term?.trimmingCharacters(in: .whitespacesAndNewlines), (1...64).contains(name.utf8.count),
           name.utf8.allSatisfy({ isAlphanumeric($0) || $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: "_") || $0 == UInt8(ascii: "-") || $0 == UInt8(ascii: " ") }) {
            return name
        }
        return nil
    }

    /// Whether a value has the shape of a bundle id: 3 to 100 ASCII letters, digits, dots and hyphens,
    /// starting with a letter or a digit. `app` on an event that fails this is a `$TERM_PROGRAM` name; one that
    /// passes may still be one (`iTerm.app`, `vscode`), so whoever brings the app forward tries the value both ways.
    public static func isBundleID(_ value: String) -> Bool {
        let bytes = value.utf8
        guard (3...100).contains(bytes.count), let first = bytes.first, isAlphanumeric(first) else { return false }
        return bytes.allSatisfy { isAlphanumeric($0) || $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: "-") }
    }

    private static func isAlphanumeric(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte | 0x20)
    }
}
