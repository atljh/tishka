import Foundation

/// Turns one Claude Code hook payload into what the island may show. The payload goes no further:
/// a prompt becomes a short masked title, a tool call one short line, a path its last part.
///
/// Safe to call from any thread. It remembers which permissions nobody has answered yet and who asked for them, so that
/// other work going on in the same session is not taken for the answer.
public final class HookMapper: @unchecked Sendable {
    /// The agent name every event carries.
    public static let agent = "Claude Code"
    /// Our own event, not one of Claude Code's: he dances. It belongs to no session.
    public static let danceEvent = "TishkaDance"

    /// Notification types that mean somebody has to answer. The rest (`idle_prompt`, `agent_completed`,
    /// `auth_success`…) say nothing `Stop` has not said already, and `agent_needs_input` nothing that the session it is about does not say itself.
    static let waitingTypes: Set<String> = ["permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "quota_auto_resume_stale"]

    /// A permission request that nothing has answered yet.
    private struct Question {
        var session: String
        /// `agent_id` of the subagent that asked; nil for the main conversation.
        var asker: String?
        /// Which tool call it is about (`ToolLine.key`); nil for `Agent`, whose call being over is not the answer: it came when the subagent started.
        var call: Int?
        /// A subagent may run for that call, and one starting is the answer.
        var delegates: Bool
        /// No other call of its asker's runs while this one is open.
        var alone: Bool
        /// The question as the island shows it.
        var text: String
    }

    /// What an event means for the question the island shows: there is none, it stands, or it is settled.
    private enum Effect { case none, keepsWaiting, answered }

    /// Oldest first. Several may be open in one session: the island shows the oldest, as Claude Code does, and the next one when that is settled.
    private var questions: [Question] = []
    /// Calls of the main conversation that are still open and may have a subagent run for them, by the hash of their `tool_use_id`.
    /// It waits for that subagent, and whatever ends the turn ends the subagent too.
    private var delegated: [(session: String, call: Int)] = []
    private let lock = NSLock()
    /// Questions remembered at once, of all sessions together; the oldest is forgotten first.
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
        let call = ToolLine.key(tool: tool, input: input)
        /// Whether a question is about the call this payload is about.
        let isAboutThis = { (question: Question) in question.asker == actor && question.call == call }
        /// Whether a subagent may run for that call: some skills have one.
        let delegates = ["Agent", "Task", "Skill"].contains(tool)
        var effect = Effect.none

        if actor == nil {
            if ["PostToolBatch", "Stop"].contains(name) {
                follow(nil, in: session)            // those that were refused included: of a refusal no other event tells
            } else if let id = payload["tool_use_id"]?.string, payload["is_interrupt"]?.bool != true {
                // A call that was broken off stays open here: what broke it off is about to end the turn.
                follow(id.hashValue, opens: name == "PreToolUse" && delegates, in: session)
            }
        }

        switch name {
        case "UserPromptSubmit":
            // Not only what the user types: a background subagent's report comes in this way too.
            effect = turned(session)
            event.mood = .listening
            event.text = tr("on it", "взялся")
            event.newTurn = true
            event.title = Self.nonEmpty(HookText.title(prompt: payload["prompt"]?.string ?? ""))
            event.name = payload["session_title"]?.string.flatMap { Self.nonEmpty(HookText.short($0)) }
        case "PreToolUse":
            event.mood = .working
            event.text = Self.nonEmpty(ToolLine.line(tool: tool, input: input))
            // Of the calls in one reply, Claude Code runs side by side only those that change nothing. So a call beginning means that an
            // earlier question of the same asker is settled if one of the two runs alone; else it may be running beside it, however much
            // later it begins. The very call asked about says nothing: that is its own `PreToolUse`, overtaken by the question.
            // ponytail: a command begun beside such a question may run alone too, which cannot be told from here: `PostToolBatch` ends the doubt.
            let alone = tool != "Bash" && Self.runsAlone(tool, offered: nil)
            effect = settle(in: session) { $0.asker == actor && ($0.alone || alone) && !isAboutThis($0) }
        case "PostToolUse":
            if tool == "Bash" {
                (event.badge, event.merged) = BashResult.finished(command: input?["command"]?.string ?? "", response: payload["tool_response"])
            }
            effect = settle(in: session, one: true, isAboutThis)
        case "PostToolUseFailure":
            event.mood = .failed
            event.text = tr("that didn't work", "не получилось")
            // Broken off is not "Tests failed".
            if payload["is_interrupt"]?.bool != true { event.badge = BashResult.failed(command: input?["command"]?.string ?? "") }
            effect = settle(in: session, one: true, isAboutThis)
        case "PostToolBatch":
            // Every call of a reply is through, those that were refused included.
            effect = settle(in: session) { $0.asker == actor }
            if effect == .none { return [] }
        case "PermissionRequest":
            // In this mode Claude Code refuses by itself: there is nobody to ask.
            guard payload["permission_mode"]?.string != "dontAsk" else { return [] }
            let alone = Self.runsAlone(tool, offered: payload["permission_suggestions"])
            let question = Question(session: session, asker: actor, call: ["Agent", "Task"].contains(tool) ? nil : call,
                                    delegates: delegates, alone: alone, text: ToolLine.question(tool: tool, input: input))
            // A call that asks has begun: the same as above, and here an earlier question about a call just like it is settled too.
            // An edit refused with a comment comes back as another edit of the same file.
            effect = settle(in: session, adding: question) { $0.asker == actor && ($0.alone || alone) }
            return (effect == .answered ? [bare] : []) + oldestQuestion(bare)
        case "Notification" where ["elicitation_response", "elicitation_complete"].contains(payload["notification_type"]?.string):
            effect = settle(in: session) { _ in false }
        case "Notification":
            // ponytail: who waits is not said, so a question we know only from here (a sandbox's network request, an MCP server's
            // form) is not remembered, and anything the session does next counts as the answer, work beside it included.
            guard Self.waits(payload["notification_type"]) else { return [] }
            // For what, it does not say either: without text it does not replace a question the island already shows.
            event.mood = .needsYou
        case "Stop" where Self.atWork(["subagent", "workflow"], payload["background_tasks"]):
            // The turn is over, the work is not: their reports start the next one.
            effect = turned(session)
            event.mood = .working
            event.text = tr("waiting for helpers", "ждёт помощников")
        case "Stop":
            // Subagents are gone by now, and what they asked with them. A teammate stays, and may be asking. So may a subagent in the
            // background, when an older Claude Code does not say who is at work.
            // ponytail: there, one that is killed while it asks leaves its question open till the session ends.
            let tasks = payload["background_tasks"]
            turned(session, helpersGone: tasks?.array != nil && !Self.atWork(["teammate"], tasks))
            event.mood = .done
            event.text = tr("done", "готово")
            // Whether this one stands, only the list can tell, and not while a command runs on: the session is busy with that.
            // ponytail: nothing tells that the first Stop of a turn was refused, so a goal chimes once too early. To let the list tell every
            // end would make each "done" wait for it.
            event.mayGoOn = payload["stop_hook_active"]?.bool == true && !Self.atWork(["shell"], tasks)
            return [event] + oldestQuestion(bare)
        case "SubagentStart":
            event.mood = .working
            event.text = tr("calling in help", "зовёт помощников")
            effect = settle(in: session, one: true) { $0.delegates }
        case "SubagentStop",
             "StopFailure" where actor != nil:       // the error ended that subagent; the session goes on
            // Claude Code's own helpers (prompt suggestions, side questions) come with an empty type: nobody's work, no sign of an answer.
            guard payload["agent_type"]?.string != "" else { return [] }
            effect = settle(in: session) { actor != nil && $0.asker == actor }
        case "StopFailure":
            turned(session)
            event.mood = .failed
            event.text = tr("hit an error", "остановился из-за ошибки")
            event.turnEnded = true
            return [event] + oldestQuestion(bare)
        case "SessionEnd":
            turned(session, helpersGone: true)
            event.sessionEnded = true
            // Left by the user's own hand: they were there and know how it stands.
            event.interrupted = ["prompt_input_exit", "clear", "resume", "logout"].contains(payload["reason"]?.string)
        case "Interrupt":
            turned(session)
            event.interrupted = true
            return [event] + oldestQuestion(bare)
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
        case .answered:
            // A badge or a failed call does not by itself say "the question is answered": say it first.
            return (event != bare && (event.mood == nil || event.mood == .failed) ? [bare, event] : [event]) + oldestQuestion(bare)
        }
    }

    // MARK: Waiting sessions

    /// What Claude Code's own list told the island. Unless the session waits, or that was only its name, whatever it asked is settled:
    /// no hook tells that a command was allowed before that command ends, and until then its question would be shown for the next one.
    public func listSays(_ event: IslandEvent) {
        guard let session = event.session, event.mood != .needsYou, !event.keepsWaiting else { return }
        settle(in: session) { _ in true }
    }

    /// Takes out the questions of a session that are settled, only the oldest of those with `one`, and remembers a new one.
    @discardableResult
    private func settle(in session: String, one: Bool = false, adding question: Question? = nil, _ isSettled: (Question) -> Bool) -> Effect {
        lock.lock(); defer { lock.unlock() }
        let shown = questions.firstIndex { $0.session == session }
        let settled = questions.indices.filter { questions[$0].session == session && isSettled(questions[$0]) }.prefix(one ? 1 : .max)
        for index in settled.reversed() { questions.remove(at: index) }
        if let question {
            questions.append(question)
            if questions.count > Self.questionLimit { questions.removeFirst() }
        }
        guard let shown else { return .none }
        return settled.first == shown ? .answered : .keepsWaiting
    }

    /// The main conversation ends a turn, or begins one. What it asked is settled then, and so is what the subagent asked that it was
    /// waiting for: that one ends with the turn, and no event says so. One in the background goes on, and its question stands.
    // ponytail: no event says which subagent runs for which call, so with one that is waited for the questions of all go.
    @discardableResult
    private func turned(_ session: String, helpersGone: Bool = false) -> Effect {
        lock.lock()
        // A call that is still asked about has nobody running for it.
        let waited = delegated.contains { $0.session == session } && !questions.contains { $0.session == session && $0.asker == nil && $0.delegates }
        delegated.removeAll { $0.session == session }
        lock.unlock()
        return settle(in: session) { $0.asker == nil || waited || helpersGone }
    }

    /// A call of the main conversation is over, or with `opens` begins and may have a subagent run for it. nil: all are over.
    private func follow(_ call: Int?, opens: Bool = false, in session: String) {
        lock.lock(); defer { lock.unlock() }
        delegated.removeAll { $0.session == session && (call == nil || $0.call == call) }
        if opens, let call { delegated = delegated.suffix(Self.questionLimit - 1) + [(session, call)] }
    }

    /// The question the island is to show from now on, asked again because it has let go of the last one. Nothing when none is open.
    private func oldestQuestion(_ bare: IslandEvent) -> [IslandEvent] {
        lock.lock(); defer { lock.unlock() }
        guard let question = questions.first(where: { $0.session == bare.session }) else { return [] }
        var event = bare
        event.mood = .needsYou
        event.text = question.text
        return [event]
    }

    /// Whether Claude Code runs a call with none of the same asker's beside it: an edit, a skill, a command that does more than read. For one
    /// that only reads it offers a rule for `Read`, not one for the command. The two dialogs could have company, but Claude waits for their answer.
    // ponytail: goes by what the payload has. A command that only reads and asks because a rule of the user's says so is taken for one that
    // runs alone, and an MCP tool that changes things for one that does not. `PostToolBatch` settles what that leaves open.
    private static func runsAlone(_ tool: String, offered suggestions: JSONValue?) -> Bool {
        guard tool == "Bash" else { return ToolLine.edits.contains(tool) || ["Skill", "ExitPlanMode", "AskUserQuestion"].contains(tool) }
        let rules = (suggestions?.array ?? []).flatMap { $0["rules"]?.array ?? [] }
        return rules.isEmpty || rules.contains { $0["toolName"]?.string != "Read" }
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

    /// The working directory's name, never the path, by the same rule as in Claude Code's own list: a session keeps its project whoever speaks of it.
    static func project(_ cwd: JSONValue?, home: String = NSHomeDirectory()) -> String? {
        guard let path = cwd?.string.map({ HookText.head($0, 4_096) }), !HookText.basename(path).isEmpty else { return nil }
        return nonEmpty(HookText.short(AgentTracker.project(path, home: home)))
    }

    /// Whether a background task of one of these types is running (Claude Code 2.1.145 says so). A shell or a monitor left running
    /// is no work to wait for: a development server never ends.
    private static func atWork(_ types: [String], _ tasks: JSONValue?) -> Bool {
        (tasks?.array ?? []).contains { types.contains($0["type"]?.string ?? "") }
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
