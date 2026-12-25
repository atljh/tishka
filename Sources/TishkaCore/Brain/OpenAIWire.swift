import Foundation

/// The chat-completions format that Gemini's compatible endpoint and local servers (Ollama,
/// LM Studio, llama.cpp) speak: the request body and the reply read back. Pure: no network here.
enum OpenAIWire {
    static let geminiBase = "https://generativelanguage.googleapis.com/v1beta/openai/"
    /// More characters than any `max_tokens` here can give. A longer reply comes from a server that does not keep to it.
    static let longestReply = 64_000

    /// The address a path of the API lives at. The base is taken as people type it: with or
    /// without the last slash, or pasted with `chat/completions` still on it. nil: not an http(s) address.
    static func url(_ path: String, base: String) -> URL? {
        var base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/chat/completions") { base.removeLast("/chat/completions".count) }
        guard let url = URL(string: base + "/" + path), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host?.isEmpty == false else { return nil }
        return url
    }

    // MARK: Request

    static func body(_ request: LLMRequest, model: String, provider: LLMProviderID) -> JSONValue {
        // A model on the user's own Mac does not think first and needs no room for that, and a small one may never find its end.
        var body: JSONValue = ["model": .string(model), "max_tokens": .init(provider == .local ? min(request.maxTokens, 4000) : request.maxTokens)]

        var system = request.system
        if let schema = request.jsonSchema {
            // ponytail: JSON mode plus the schema in words, which every server here takes. Move to
            // `response_format: json_schema` once it is checked against Gemini, Ollama and LM Studio.
            body["response_format"] = ["type": "json_object"]
            system += (system.isEmpty ? "" : "\n\n") + "Answer with one JSON object and nothing else. Its schema:\n" + schema.serialized()
        }
        var messages: [JSONValue] = system.isEmpty ? [] : [["role": "system", "content": .string(system)]]
        for message in request.messages { messages += self.messages(message, provider: provider) }
        body["messages"] = .array(messages)

        // Ollama has no `tool_choice`: a round that must be answered in words gets no tools at all.
        if !request.tools.isEmpty, request.toolChoice == .auto {
            body["tools"] = .array(request.tools.map {
                ["type": "function", "function": ["name": .string($0.name), "description": .string($0.description),
                                                  "parameters": ToolSchema.loose($0.schema)]]
            })
        }
        if let effort = request.effort {
            // A local model that thinks first takes a minute for one sentence, and one that cannot
            // think may turn any other word down: always "none". Gemini cannot stop; "low" is its least.
            body["reasoning_effort"] = .string(provider == .local ? "none" : effort.rawValue)
        }
        return body
    }

    private static func messages(_ message: LLMMessage, provider: LLMProviderID) -> [JSONValue] {
        switch message {
        case .user(let parts):
            if parts.count == 1, case .text(let text) = parts[0] { return [["role": "user", "content": .string(text)]] }
            return [["role": "user", "content": .array(parts.map(part))]]
        case .assistant(let turn):
            // Our own turn goes back as it came: Gemini signs its tool calls.
            if turn.provider == provider, let raw = turn.raw, raw.members != nil { return [raw] }
            var message: JSONValue = ["role": "assistant", "content": turn.text.isEmpty ? .null : .string(turn.text)]
            if !turn.toolCalls.isEmpty {
                message["tool_calls"] = .array(turn.toolCalls.map {
                    ["id": .string($0.id), "type": "function",
                     "function": ["name": .string($0.name), "arguments": .string($0.arguments.serialized())]]
                })
            } else if turn.text.isEmpty {
                return []
            }
            return [message]
        case .toolResults(let results):
            // A tool message carries text only: pictures follow in a user message, after every
            // tool message of the round.
            var out: [JSONValue] = []
            var pictures: [JSONValue] = []
            for result in results {
                let seen = result.parts.filter { if case .jpeg = $0 { return true } else { return false } }
                let text = result.parts.compactMap { if case .text(let text) = $0 { return text } else { return nil } }.joined(separator: "\n")
                pictures += seen.map(part)
                out.append(["role": "tool", "tool_call_id": .string(result.id),
                            "content": .string(seen.isEmpty || !text.isEmpty ? text : "The screenshot is in the next message.")])
            }
            if !pictures.isEmpty { out.append(["role": "user", "content": .array(pictures)]) }
            return out
        }
    }

    private static func part(_ part: LLMPart) -> JSONValue {
        switch part {
        case .text(let text):
            return ["type": "text", "text": .string(text)]
        case .jpeg(let data):
            return ["type": "image_url", "image_url": ["url": .string("data:image/jpeg;base64," + data.base64EncodedString())]]
        }
    }

    // MARK: Reply

    /// Reads a chat completion. nil: the body is not one.
    static func reply(_ body: JSONValue, provider: LLMProviderID) -> LLMReply? {
        guard let choice = body["choices"]?[0], let message = choice["message"], message.members != nil else { return nil }
        let content = message["content"]?.string
            ?? message["content"]?.array?.compactMap { $0["text"]?.string }.joined()
            ?? ""
        let text = withoutThinking(String(content.prefix(longestReply)))

        // A call without an id gets one, in the call we hand over and in the message we send
        // back alike: the result has to find its call.
        var echoed: [JSONValue] = []
        var calls: [LLMToolCall] = []
        for (index, var call) in (message["tool_calls"]?.array ?? []).enumerated() {
            guard let name = call["function"]?["name"]?.string else { continue }
            let id = call["id"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? "call\(index)"
            call["id"] = .string(id)
            let written = call["function"]?["arguments"]
            let arguments = written?.members != nil ? written : written?.string.flatMap { try? JSONValue.parse($0) }
            calls.append(LLMToolCall(id: id, name: name, arguments: arguments?.members != nil ? arguments! : .object([])))
            echoed.append(call)
        }

        let finish = choice["finish_reason"]?.string
        let stop: LLMReply.Stop
        switch finish {
        case "length": stop = .maxTokens   // a call cut short by the limit has half its arguments: it must not run
        case "content_filter": stop = .refusal
        default: stop = !calls.isEmpty ? .toolUse : finish == nil || finish == "stop" ? .end : .other(finish ?? "")
        }
        if stop != .toolUse { calls = []; echoed = [] }

        var raw: JSONValue = ["role": "assistant", "content": text.isEmpty ? .null : .string(text)]
        if !echoed.isEmpty { raw["tool_calls"] = .array(echoed) }
        return LLMReply(turn: LLMAssistantTurn(text: text, toolCalls: calls, raw: raw, provider: provider), stop: stop)
    }

    /// The text without the model's private reasoning: every `<think>…</think>` span in any
    /// letter case, a span that never closes (to the end), and a lone closing tag with all
    /// that came before it. Trimmed.
    static func withoutThinking(_ text: String) -> String {
        var kept = "", from = text.startIndex
        while let open = text.range(of: "<think>", options: .caseInsensitive, range: from..<text.endIndex) {
            kept += text[from..<open.lowerBound]
            from = text.range(of: "</think>", options: .caseInsensitive, range: open.upperBound..<text.endIndex)?.upperBound ?? text.endIndex
        }
        kept += text[from...]
        if let close = kept.range(of: "</think>", options: [.caseInsensitive, .backwards]) {
            kept.removeSubrange(..<close.upperBound)
        }
        return kept.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
