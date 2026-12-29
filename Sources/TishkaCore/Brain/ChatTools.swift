import Foundation

/// What the chat model may ask of Tishka's hands, and what is written down when it does.
enum ChatTools {
    static let useComputer = LLMTool(
        name: "use_computer",
        description: "Do something on the user's Mac with your hands: open an app, click, type, read what a window says, play a chess move or a whole chess game for them. "
            + "Call it only when the user asks for something to be done. Your hands ask the user themselves before "
            + "anything that sends, deletes or pays. The result says how it ended (state), what was really done "
            + "(actions), what was found (notes) and what the user told your hands meanwhile. Call it once for a request; never call it again to check or to redo.",
        schema: ["type": "object",
                 "properties": ["task": ["type": "string", "description": "The request in plain words, as the user put it."]],
                 "required": ["task"], "additionalProperties": false])

    static let showOnScreen = LLMTool(
        name: "show_on_screen",
        description: "Show the user on their own screen where something is, or lead them through how something is done: your hands put "
            + "a ring round each control in turn, with a few words beside it, and the user presses it. Call it when they ask where "
            + "something is, how to do something on this Mac, or to be shown, and when they ask for the best move in the chess game on the "
            + "screen: an engine finds it and an arrow shows it. When they want it done for them, call use_computer. "
            + "The result says how it ended (state), what the user was shown (actions), what was said (notes) and what they told your hands meanwhile.",
        schema: ["type": "object",
                 "properties": ["task": ["type": "string", "description": "What to show, in plain words, as the user put it."]],
                 "required": ["task"], "additionalProperties": false])

    static let lookAtScreen = LLMTool(
        name: "look_at_screen",
        description: "See the user's screen as it is right now. Use it when they ask about something on the screen, or to check a result.",
        schema: ["type": "object", "properties": [:], "required": [], "additionalProperties": false])

    static let all = [useComputer, showOnScreen, lookAtScreen]

    /// One call, carried out.
    struct Ran {
        /// What the model is told.
        var result: LLMToolResult
        /// What the app writes down: only what its own code saw happen. The hands' notes are the
        /// model's words and may be the false claim, so they are never part of it; nor is a screenshot.
        var line: String
        var steps: [String] = []
        /// The sentence for the user when the call failed.
        var error: String?
        /// The user stopped his hands: see `HandsOutcome.halted`.
        var halted = false
        /// What the hands themselves say of it.
        var outcome: HandsOutcome?
    }

    /// Carries out one call. Never throws: a failure is a result the model can talk about.
    /// - Parameters:
    ///   - asked: the user's message.
    ///   - before: what was said last, for a task that nobody has put into words of its own.
    ///   - saying: gets what he shows them, to read it aloud.
    @MainActor static func run(_ call: LLMToolCall, asked: String, before: String = "", with hands: any HandsPort, saying: @escaping @MainActor (String) -> Void = { _ in }) async -> Ran {
        switch call.name {
        case lookAtScreen.name:
            do {
                return Ran(result: LLMToolResult(id: call.id, parts: [.jpeg(try await hands.screenshot())]), line: "looked at the screen")
            } catch {
                return failed(call, what: call.name, (error as? HandsError)?.message ?? tr("I couldn't take a picture of your screen.", "Мне не удалось сделать снимок экрана."))
            }

        case useComputer.name, showOnScreen.name:
            let task = call.arguments["task"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", shows = call.name == showOnScreen.name
            guard !task.isEmpty else {
                return failed(call, what: call.name, tr("I did not get what to do.", "Я не понял, что нужно сделать."))
            }
            let outcome = shows ? await hands.show(task: task, asked: asked, saying: saying) : await hands.run(task: task, asked: asked, before: before)
            let what = "hands, asked \(shows ? "to show" : "for") \"\(ChatMemory.plain(task, 200))\""
                + outcome.added.suffix(5).map { ", then the user said \"\(ChatMemory.plain($0, 200))\"" }.joined()
            let steps = outcome.actions.suffix(10).map { ChatMemory.plain($0, 160) }
            let ranSteps = "Steps that ran: \(steps.isEmpty ? "none" : steps.joined(separator: ", "))"
            var report: JSONValue = ["state": .string(outcome.state.rawValue),
                                     "actions": .array(outcome.actions.suffix(10).map(JSONValue.string)),
                                     "notes": .array(outcome.notes.suffix(6).map(JSONValue.string))]
            if let app = outcome.app { report["app"] = .string(app) }
            if !outcome.added.isEmpty { report["user_said_meanwhile"] = .array(outcome.added.suffix(5).map(JSONValue.string)) }
            guard outcome.state != .failed else {
                let error = outcome.error ?? tr("My hands did not work.", "Руки не послушались.")
                report["error"] = .string(error)
                let why = ChatMemory.plain(error, 200)
                return Ran(result: LLMToolResult(id: call.id, text: report.serialized(), isError: true),
                           line: "\(what): FAILED \(why.hasSuffix(".") ? String(why.dropLast()) : why). \(ranSteps)", steps: steps, error: error)
            }
            return Ran(result: LLMToolResult(id: call.id, text: report.serialized()),
                       line: "\(what): \(outcome.state.rawValue). looked at the screen. \(ranSteps)", steps: steps, halted: outcome.halted, outcome: outcome)

        default:
            return failed(call, what: ChatMemory.plain(call.name, 40), tr("I have no tool called \(call.name).", "У меня нет инструмента \(call.name)."))
        }
    }

    /// Whether his hands were given all that the user said, as they said it. Of what the model has put into other words
    /// something may be left to do, or to answer.
    static func isAll(_ call: LLMToolCall, of words: String) -> Bool {
        call.name == useComputer.name && MacCommand.bare(call.arguments["task"]?.string ?? "").caseInsensitiveCompare(MacCommand.bare(words)) == .orderedSame
    }

    /// For a message that went to his hands first, with what came of it.
    static func done(_ report: String) -> String {
        "\n\n<hands_report>\n\(report)\n</hands_report>\nYour hands have just worked on this message. Say in a sentence or two what came of it, and answer what the user said meanwhile, if that was not for them."
    }

    /// For what is not carried out at all. Only the model hears of it.
    static func tooMany(_ call: LLMToolCall) -> LLMToolResult { LLMToolResult(id: call.id, text: "Not done: too many calls at once.", isError: true) }

    private static func failed(_ call: LLMToolCall, what: String, _ error: String) -> Ran {
        Ran(result: LLMToolResult(id: call.id, text: error, isError: true),
            line: "\(what): FAILED \(ChatMemory.plain(error, 200))", error: error)
    }
}
