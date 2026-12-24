import Foundation

/// Turns one Claude Code hook payload into what the island may show. The payload goes no further:
/// a prompt becomes a short masked title, a tool call one short line, a path its last part.
///
/// Safe to call from any thread. It remembers one thing: which sessions are waiting for an answer, and
/// who asked, so that other work going on in the same session is not taken for the answer.
public final class HookMapper: @unchecked Sendable {
    /// The agent name every event carries.
    public static let agent = "Claude Code"
    /// Our own event, not one of Claude Code's: he dances. It belongs to no session.
    public static let danceEvent = "TishkaDance"
    /// The line of a question we know nothing more about.
    public static var waitingText: String { tr("waiting for you", "ждёт ответа") }

    /// Notification types that mean somebody has to answer. The rest (`idle_prompt`, `agent_completed`,
    /// `auth_success`…) say nothing `Stop` has not said already.
    static let waitingTypes: Set<String> = ["permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input", "quota_auto_resume_stale"]

    /// A permission request that nothing has answered yet.
    private struct Question {
        /// `agent_id` of the subagent that asked; nil for the main conversation.
        var asker: String?
        /// Which tool call it is about (`ToolLine.key`).
        var call: Int
        var text: String
        /// It asks to start a subagent, so a subagent starting is the answer.
        var spawns: Bool
        var order: Int
    }

    private enum Activity { case started, finished, spawned, stopped }
    private enum Effect { case none, keepsWaiting, answers }

    // ponytail: one pending question per session, the latest. When several subagents ask at once, the
    // ones behind it come back through Claude Code's own reminder (`Notification`), about 6 s later.
    private var questions: [String: Question] = [:]
    private var counter = 0
    private let lock = NSLock()
    /// Sessions remembered at once; the oldest question is forgotten first.
    static let questionLimit = 64

    public init() {}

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
            forget(session)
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
            event.badge = BashResult.failed(command: input?["command"]?.string ?? "")
            effect = self.effect(of: .finished, call, by: actor, in: session)
        case "PermissionRequest":
            let text = ToolLine.question(tool: tool, input: input)
            event.mood = .needsYou
            event.text = text
            ask(Question(asker: actor, call: call(), text: text, spawns: tool == "Agent" || tool == "Task", order: 0), in: session)
        case "Notification":
            guard Self.waits(payload["notification_type"]) else { return [] }
            event.mood = .needsYou
            // Claude Code repeats an unanswered permission prompt as a notification: it is the same question.
            event.text = question(in: session) ?? Self.waitingText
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
            return event == bare || event.mood == .working ? [event] : [bare, event]
        }
    }

    // MARK: Waiting sessions

    private func ask(_ question: Question, in session: String) {
        lock.lock(); defer { lock.unlock() }
        counter += 1
        var question = question
        question.order = counter
        questions[session] = question
        if questions.count > Self.questionLimit, let oldest = questions.min(by: { $0.value.order < $1.value.order }) {
            questions[oldest.key] = nil
        }
    }

    private func forget(_ session: String) {
        lock.lock(); defer { lock.unlock() }
        questions[session] = nil
    }

    private func question(in session: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return questions[session]?.text
    }

    /// What some activity in a session means for its pending question.
    private func effect(of activity: Activity, _ call: () -> Int, by actor: String?, in session: String) -> Effect {
        lock.lock(); defer { lock.unlock() }
        guard let question = questions[session] else { return .none }
        let answered: Bool
        switch activity {
        // The asker starting another call has moved on. The same call again is its own `PreToolUse`
        // arriving late: hooks are separate processes and may overtake each other.
        case .started: answered = actor == question.asker && call() != question.call
        // The call asked about has run. Another call finishing is one that ran beside it.
        case .finished: answered = actor == question.asker && call() == question.call
        case .spawned: answered = question.spawns
        case .stopped: answered = actor != nil && actor == question.asker
        }
        guard answered else { return .keepsWaiting }
        questions[session] = nil
        return .answers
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
        return nonEmpty(String(HookText.tidy(HookText.basename(HookText.head(path, 4_096))).prefix(HookText.titleLimit)))
    }

    /// Claude Code's own title for the session when it has one, else the start of what the user asked.
    static func title(_ payload: JSONValue) -> String? {
        if let named = payload["session_title"]?.string, let title = nonEmpty(HookText.short(named)) { return title }
        return nonEmpty(HookText.title(prompt: payload["prompt"]?.string ?? ""))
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
