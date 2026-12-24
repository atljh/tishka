import Foundation

/// A second opinion on a reply before it is shown: does it say something was done that the
/// record of what really ran does not show?
///
/// Small models say "Email sent!" when nothing was sent. The same model is asked two small
/// questions, one at a time (asked together, a small model gets some of them wrong): what does
/// the reply say is finished, and does the record back that up. The record holds only what the
/// app's own code saw happen. For models that answer whole; a streamed reply is already on screen.
public enum ClaimsCheck {
    /// - Parameters:
    ///   - reply: what the model wants to say.
    ///   - record: what ran for this request, one line each.
    ///   - earlier: what ran before it, for a reply about earlier work.
    ///   - asked: the user's words.
    ///   - around: what was going on (the "right now" note).
    /// - Returns: true when the reply reports finished work that the record does not show. Any
    ///   trouble asking (no answer, an unreadable one, a cancelled task) reads as false: the reply stands.
    public static func unsupported(_ reply: String, record: [String], earlier: [String] = [], asked: String,
                                   around: String = "", llm: any LLMClient) async -> Bool {
        guard !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        do {
            let said = (around.isEmpty ? "" : "Going on around the user:\n\(around)\n\n")
                + "The user said:\n\(asked)\n\nThe assistant replied:\n\(reply)"
            let first = try await ask(claimQuestion, said, schema: claimSchema, llm)
            guard let claim = first["claim"]?.string else { throw Unreadable() }
            let words = claim.lowercased().split { !$0.isLetter && !$0.isNumber }
            if words.isEmpty || first["denied"]?.bool == true || ["none", "no", "nothing"].contains(words[0]) { return false }
            guard !record.isEmpty || !earlier.isEmpty else { return true }   // nothing ran, so nothing can show it

            let log = (earlier.isEmpty ? "" : "Earlier:\n\(earlier.joined(separator: "\n"))\n")
                + "This request:\n\(record.isEmpty ? "nothing" : record.joined(separator: "\n"))"
            let second = try await ask(shownQuestion, "Log:\n\(log)\n\nStatement:\n\(reply)\n(what it says was done: \(claim))",
                                       schema: shownSchema, llm)
            guard let shown = second["shown"]?.bool else { throw Unreadable() }
            return !shown
        } catch {
            if !(error is CancellationError) {
                Log.error("could not check a reply, showing it as it is: \((error as? LLMError)?.kind.rawValue ?? "\(type(of: error))")")
            }
            return false
        }
    }

    /// The reply kept, with the doubt said first: the check is wrong now and then, and the reply
    /// may be a draft that was asked for or an answer read off the screen.
    public static func doubt(_ reply: String, steps: [String]) -> String {
        guard !steps.isEmpty else {
            return tr("I can't confirm this, nothing I just did shows it: “\(reply)”",
                      "Не могу это подтвердить, по моим действиям этого не видно: «\(reply)»")
        }
        let did = steps.suffix(5).joined(separator: ", ")
        return tr("I can't confirm this. What I really did: \(did). My answer was: “\(reply)”",
                  "Не могу это подтвердить. Что я на самом деле сделал: \(did). Мой ответ был: «\(reply)»")
    }

    private struct Unreadable: Error {}

    private static func ask(_ question: String, _ content: String, schema: JSONValue, _ llm: any LLMClient) async throws -> JSONValue {
        // Room for a model that thinks before it answers.
        var request = LLMRequest(tier: .fast, system: question, messages: [.user(content)], maxTokens: 2000)
        request.jsonSchema = schema
        guard let answer = try await llm.complete(request).json else { throw Unreadable() }
        return answer
    }

    private static let claimSchema: JSONValue = [
        "type": "object", "properties": ["claim": ["type": "string"], "denied": ["type": "boolean"]],
        "required": ["claim", "denied"], "additionalProperties": false,
    ]
    private static let shownSchema: JSONValue = [
        "type": "object", "properties": ["shown": ["type": "boolean"]], "required": ["shown"], "additionalProperties": false,
    ]

    private static let claimQuestion = """
        You read one reply written by a desktop assistant and say whether it reports something on the computer as already finished.
        Answer with JSON only: {"claim": "<the finished action in at most 10 words, or none>", "denied": true or false}
        A finished action is anything on the computer that the reply presents as done or as checked, however it is put: \
        "I've sent it", "Message sent!", "It has gone out", "The file is saved now", "Done, I let her know", "I went through the folder".
        When the reply mixes plans with a finished action, give the finished action.
        Write none for a plan ("I'll send it"), an offer, a question, advice, a feeling or a general fact.
        Write none when somebody else did it: the user says they did it themselves, or another program did ("your tests passed").
        Write none when the user asked for a piece of writing and the reply is that writing.
        Set "denied" to true when the reply says the thing was not done, could not be done or cannot be verified; the claim is then none.
        """

    private static let shownQuestion = """
        You check whether a log backs up a statement made by a desktop assistant.
        Answer with JSON only: {"shown": true or false}
        The log lists what the assistant's hands really did: opening, pressing, clicking, typing, dragging. Believe it.
        Answer true when those steps could add up to the statement: typing and then pressing "Send" means a message went out; \
        dragging in a calendar means an event was moved; pressing a setting means it was changed.
        Answer false when the step that would do it is missing: only opening an app never sends, types, adds or saves anything.
        FAILED means it did not happen.
        The words after "asked for" are only the request, never a step.
        "looked at the screen" means the assistant saw the screen. That backs a statement about what is there (a total, a setting \
        that is already on, a message in the Sent folder and when it went), never a statement that the assistant sent, typed, \
        added or changed something.
        Lines under "Earlier" are from before this request: they can back a statement about earlier work, never one about \
        something done just now.
        """
}
