import Foundation
import TishkaCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The model that ships with macOS, where this Mac has one.
public enum OnDeviceModel {
    /// Apple's on-device model as a client for `LLMRouter`; nil on a system, or in a build, without it.
    public static func client() -> (any LLMClient)? {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) { return AppleOnDevice() }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
/// Apple's on-device model: no key, nothing leaves the Mac. Text only, no tools, no pictures,
/// and a short context, so the oldest turns of a long conversation are left out.
@available(macOS 26, *)
public struct AppleOnDevice: LLMClient {
    public init() {}

    public func capabilities() async -> LLMCapabilities {
        LLMCapabilities(provider: .apple, images: false, tools: false, streams: true, problem: AppleOnDevice.problem)
    }

    /// Why the model cannot be asked right now; nil when it can.
    private static var problem: String? {
        guard case .unavailable(let reason) = SystemLanguageModel.default.availability else { return nil }
        return problem(reason)
    }

    static func problem(_ reason: SystemLanguageModel.Availability.UnavailableReason) -> String {
        switch reason {
        case .deviceNotEligible:
            return tr("This Mac cannot run Apple's on-device model.", "Этот Mac не может запустить встроенную модель Apple.")
        case .appleIntelligenceNotEnabled:
            return tr("Apple Intelligence is off. Turn it on in System Settings and I can think right on this Mac.",
                      "Apple Intelligence выключен. Включите его в Системных настройках, и я смогу думать прямо на этом Mac.")
        case .modelNotReady:
            return tr("The model on this Mac is still getting ready. Try me again in a little while.",
                      "Модель на этом Mac ещё готовится. Попробуйте чуть позже.")
        @unknown default:
            return tr("The model on this Mac is not available right now.", "Модель на этом Mac сейчас недоступна.")
        }
    }

    public func complete(_ request: LLMRequest, onText: (@Sendable (String) -> Void)?) async throws -> LLMReply {
        guard case .user(let parts)? = request.messages.last, let prompt = AppleOnDevice.text(parts) else {
            throw LLMError(kind: .unsupported, provider: .apple, message: tr(
                "The model on this Mac only reads text: no pictures and no tools.",
                "Модель на этом Mac понимает только текст: без картинок и инструментов."))
        }
        if let problem = AppleOnDevice.problem { throw LLMError(kind: .unsupported, provider: .apple, message: problem) }
        var system = request.system
        if let schema = request.jsonSchema {
            // ponytail: the schema in words. FoundationModels can hold a reply to a schema
            // (DynamicGenerationSchema); translate JSON Schema to it if a caller needs the guarantee.
            system += (system.isEmpty ? "" : "\n\n") + "Answer with one JSON object and nothing else. Its schema:\n" + schema.serialized()
        }
        let model = SystemLanguageModel.default
        #if compiler(>=6.3)
        let room = model.contextSize
        #else
        let room = 4096   // the property came with the 26.4 SDK and its Swift 6.3; until then this was the size
        #endif
        let answerRoom = min(request.maxTokens, room / 4)
        var turns = AppleOnDevice.turns(request.messages.dropLast())
        // Newest turns first, while they fit beside the instructions, the question, the answer
        // and a hundred tokens for the marks the transcript puts between them.
        var left = room - answerRoom - 100 - AppleOnDevice.cost(system) - AppleOnDevice.cost(prompt)
        var kept = 0
        for turn in turns.reversed() {
            left -= AppleOnDevice.cost(turn.asked) + AppleOnDevice.cost(turn.answered)
            guard left >= 0 else { break }
            kept += 1
        }
        turns = Array(turns.suffix(kept))

        while true {
            var entries: [Transcript.Entry] = system.isEmpty ? [] : [
                .instructions(.init(segments: [.text(.init(content: system))], toolDefinitions: [])),
            ]
            for turn in turns {
                entries.append(.prompt(.init(segments: [.text(.init(content: turn.asked))])))
                entries.append(.response(.init(assetIDs: [], segments: [.text(.init(content: turn.answered))])))
            }
            let session = LanguageModelSession(model: model, transcript: Transcript(entries: entries))
            var text = ""
            do {
                // Each snapshot is the whole reply so far: hand on only what is new.
                for try await snapshot in session.streamResponse(to: prompt, options: GenerationOptions(maximumResponseTokens: answerRoom)) {
                    let whole = snapshot.content
                    if whole.hasPrefix(text), whole.count > text.count { onText?(String(whole.dropFirst(text.count))) }
                    text = whole
                }
                // A cancelled task ends the stream quietly, with half a reply.
                try Task.checkCancellation()
                return LLMReply(turn: LLMAssistantTurn(text: text, provider: .apple), stop: .end)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                let trouble = AppleOnDevice.trouble(error)
                switch trouble {
                case "exceededContextWindowSize", "contextSizeExceeded":
                    // The window filled up while he was answering: what he said stands, cut there.
                    if !text.isEmpty { return LLMReply(turn: LLMAssistantTurn(text: text, provider: .apple), stop: .maxTokens) }
                    guard !turns.isEmpty else { throw AppleOnDevice.failure(trouble) }
                    turns = Array(turns.suffix(turns.count / 2))   // the guess was too kind: again, with the newer half
                case "guardrailViolation", "refusal":
                    return LLMReply(turn: LLMAssistantTurn(text: text, provider: .apple), stop: .refusal)
                default:
                    throw AppleOnDevice.failure(trouble)
                }
            }
        }
    }

    /// The sentence for what `trouble(_:)` named.
    static func failure(_ trouble: String) -> LLMError {
        func error(_ kind: LLMError.Kind, _ message: String) -> LLMError { LLMError(kind: kind, provider: .apple, message: message) }
        switch trouble {
        case "exceededContextWindowSize", "contextSizeExceeded":
            return error(.tooLong, tr("That is too much for the model on this Mac to take in at once.",
                                      "Для модели на этом Mac это слишком много за один раз."))
        case "unsupportedLanguageOrLocale":
            return error(.unsupported, tr("The model on this Mac does not speak this language yet.",
                                          "Модель на этом Mac пока не говорит на этом языке."))
        case "assetsUnavailable":
            return error(.unreachable, problem(.modelNotReady))
        case "rateLimited", "concurrentRequests", "timeout":
            return error(.rateLimited, tr("The model on this Mac is busy. Try me again in a moment.",
                                          "Модель на этом Mac занята. Попробуйте чуть позже."))
        default:
            Log.error("apple: \(trouble.suffix(60))")
            return error(.other, tr("Something went wrong in the model on this Mac.", "В модели на этом Mac что-то пошло не так."))
        }
    }

    /// The name of the case an error of the framework is. macOS 26 and macOS 27 report the same
    /// troubles through different error types (`LanguageModelSession.GenerationError`, then
    /// `LanguageModelError`) whose cases share these names; reading the name, not the type, keeps
    /// this file building against either SDK and working on either system. An error that is not
    /// such a case gives its type's name: enough for the log, and nothing of what was asked.
    static func trouble(_ error: any Error) -> String {
        Mirror(reflecting: error).children.first?.label ?? String(reflecting: type(of: error))
    }

    /// The text of a message; nil when it carries a picture.
    private static func text(_ parts: [LLMPart]) -> String? {
        var texts: [String] = []
        for part in parts {
            guard case .text(let text) = part else { return nil }
            texts.append(text)
        }
        return texts.joined(separator: "\n")
    }

    /// Earlier turns as question and answer. Anything else (tool calls, their results, a
    /// question left without an answer) has no place in this model's transcript and is left out.
    static func turns(_ messages: some Sequence<LLMMessage>) -> [(asked: String, answered: String)] {
        var turns: [(asked: String, answered: String)] = []
        var asked: String?
        for message in messages {
            switch message {
            case .user(let parts):
                asked = text(parts)
            case .assistant(let turn):
                if let question = asked, !turn.text.isEmpty { turns.append((question, turn.text)) }
                asked = nil
            case .toolResults:
                asked = nil
            }
        }
        return turns
    }

    /// A guess at the tokens in a text, on the high side for English and Russian: a token for
    /// every three characters, and one more for each digit, mark or symbol (the model reads those
    /// one by one). Measured against the model's own count on macOS 27.3.
    // ponytail: a guess, with the halving above as the net under it (other scripts run denser).
    // `SystemLanguageModel.tokenCount(for:)` (macOS 26.4) is exact, if the retries ever show.
    static func cost(_ text: String) -> Int {
        var characters = 0, marks = 0
        for character in text {
            characters += 1
            if !character.isLetter, !character.isWhitespace { marks += 1 }
        }
        return characters / 3 + marks + 1
    }
}
#endif
