import Foundation

/// Claude's Messages API on the wire: the request body, and the reply put back together from
/// its stream of events. Pure: no network here.
enum ClaudeWire {
    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    /// Pinned: this version takes no sampling parameters and no prefill, and we send neither.
    static let version = "2026-10-21"

    // MARK: Request

    /// The body of one request. Nothing is sent about thinking (the models here think as much as
    /// `effort` asks); the system prompt and the tools are the cached prefix, so anything that
    /// changes from message to message belongs in the messages.
    static func body(_ request: LLMRequest, model: String) -> JSONValue {
        var body: JSONValue = ["model": .string(model), "max_tokens": .init(request.maxTokens), "stream": true]

        var output = JSONValue.object([])
        if let effort = request.effort { output["effort"] = .string(effort.rawValue) }
        if let schema = request.jsonSchema { output["format"] = ["type": "json_schema", "schema": ToolSchema.strict(schema)] }
        if output != .object([]) { body["output_config"] = output }

        if !request.system.isEmpty {
            var block: JSONValue = ["type": "text", "text": .string(request.system)]
            if request.cacheSystem { block["cache_control"] = ["type": "ephemeral"] }
            body["system"] = [block]
        }
        if !request.tools.isEmpty {
            body["tools"] = .array(request.tools.map {
                ["name": .string($0.name), "description": .string($0.description), "strict": true,
                 "input_schema": ToolSchema.strict($0.schema)]
            })
            // The tools stay listed when the model must answer in words: taking them away would
            // change the prompt under the thinking blocks of this turn, which the API rejects.
            switch request.toolChoice {
            case .none: body["tool_choice"] = ["type": "none"]
            case .auto: body["tool_choice"] = request.oneToolAtATime
                ? ["type": "auto", "disable_parallel_tool_use": true] : ["type": "auto"]
            }
        }
        body["messages"] = .array(request.messages.compactMap(message))
        return body
    }

    private static func message(_ message: LLMMessage) -> JSONValue? {
        switch message {
        case .user(let parts):
            if parts.count == 1, case .text(let text) = parts[0] { return ["role": "user", "content": .string(text)] }
            return ["role": "user", "content": .array(parts.map(block))]
        case .assistant(let turn):
            // Our own turn goes back exactly as it came: its thinking blocks are signed.
            if turn.provider == .claude, let raw = turn.raw, raw.array?.isEmpty == false {
                return ["role": "assistant", "content": raw]
            }
            var content: [JSONValue] = turn.text.isEmpty ? [] : [["type": "text", "text": .string(turn.text)]]
            content += turn.toolCalls.map { ["type": "tool_use", "id": .string($0.id), "name": .string($0.name), "input": $0.arguments] }
            return content.isEmpty ? nil : ["role": "assistant", "content": .array(content)]
        case .toolResults(let results):
            return ["role": "user", "content": .array(results.map { result in
                var block: JSONValue = ["type": "tool_result", "tool_use_id": .string(result.id)]
                if result.parts.count == 1, case .text(let text) = result.parts[0] {
                    block["content"] = .string(text)
                } else {
                    block["content"] = .array(result.parts.map(self.block))
                }
                if result.isError { block["is_error"] = true }
                return block
            })]
        }
    }

    private static func block(_ part: LLMPart) -> JSONValue {
        switch part {
        case .text(let text):
            return ["type": "text", "text": .string(text)]
        case .jpeg(let data):
            return ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": .string(data.base64EncodedString())]]
        }
    }

    // MARK: Reply

    /// Puts a reply back together from its events. Every block keeps every field it arrived
    /// with, known to us or not, because the whole turn is sent back with the tool results.
    struct Reply {
        private var blocks: [Int: JSONValue] = [:]
        private var inputs: [Int: String] = [:]
        private var broken: Set<Int> = []
        private var stop: String?
        private var ended = false
        private var text = ""
        private var lastTextBlock: Int?
        /// Counts of tokens, for the log: read anew, read from the cache, and written, thinking included.
        private(set) var fresh = 0, cached = 0, written = 0
        /// It has begun with what it was asked for: words or a call, and not a thought.
        private(set) var speaks = false

        /// Takes one event. Returns the text to show, when the event carried some.
        mutating func take(_ event: JSONValue, model: String = "") throws -> String? {
            let index = event["index"]?.int ?? 0
            switch event["type"]?.string {
            case "message_start":
                let usage = event["message"]?["usage"]
                fresh = (usage?["input_tokens"]?.int ?? 0) + (usage?["cache_creation_input_tokens"]?.int ?? 0)
                cached = usage?["cache_read_input_tokens"]?.int ?? 0
            case "content_block_start":
                guard let block = event["content_block"] else { return nil }
                blocks[index] = block
                if ["text", "tool_use"].contains(block["type"]?.string) { speaks = true }
                if block["type"]?.string == "tool_use" { inputs[index] = "" }
            case "content_block_delta":
                guard let delta = event["delta"], var block = blocks[index] else { return nil }
                defer { blocks[index] = block }
                switch delta["type"]?.string {
                case "text_delta":
                    guard let piece = delta["text"]?.string, !piece.isEmpty else { return nil }
                    block["text"] = .string((block["text"]?.string ?? "") + piece)
                    // A second text block starts a new thought: keep it from running into the first.
                    let gap = lastTextBlock != nil && lastTextBlock != index && text.last?.isWhitespace == false
                        && piece.first?.isWhitespace == false
                    lastTextBlock = index
                    text += gap ? " " + piece : piece
                    return gap ? " " + piece : piece
                case "input_json_delta":
                    inputs[index, default: ""] += delta["partial_json"]?.string ?? ""
                case "thinking_delta":
                    block["thinking"] = .string((block["thinking"]?.string ?? "") + (delta["thinking"]?.string ?? ""))
                case "signature_delta":
                    block["signature"] = delta["signature"]
                default:
                    break
                }
            case "content_block_stop":
                guard let json = inputs.removeValue(forKey: index) else { return nil }
                if let input = try? JSONValue.parse(json.isEmpty ? "{}" : json) {
                    blocks[index]?["input"] = input
                } else {
                    broken.insert(index)
                }
            case "message_delta":
                if let reason = event["delta"]?["stop_reason"]?.string { stop = reason }
                written = event["usage"]?["output_tokens"]?.int ?? written
            case "message_stop":
                ended = true
            case "error":
                throw LLMError.response(.claude, status: nil, type: event["error"]?["type"]?.string ?? "error",
                                        model: model, variable: ClaudeClient.keyName)
            default:
                break   // ping, and whatever is added later
            }
            return nil
        }

        /// The finished reply. Throws when the stream stopped before its end.
        func finished() throws -> LLMReply {
            guard ended else { throw LLMError.cutOff(.claude) }
            // A text block of white space is left out: sent back, it can get the request turned down.
            // The API's check of the thinking passes such blocks over, so no signature breaks.
            let content = blocks.keys.sorted().compactMap { blocks[$0] }.filter { block in
                block["type"]?.string != "text" || block["text"]?.string?.contains { !$0.isWhitespace } == true
            }
            let stop = self.stop.map(ClaudeWire.stop) ?? .other("")
            // Calls are handed over only when the model stopped to make them: a call cut short by
            // the token limit or by a refusal has half an input and must not run.
            var calls: [LLMToolCall] = []
            if stop == .toolUse {
                for (index, block) in blocks.sorted(by: { $0.key < $1.key }) where block["type"]?.string == "tool_use" {
                    guard !broken.contains(index), let id = block["id"]?.string, let name = block["name"]?.string else {
                        throw LLMError.cutOff(.claude)
                    }
                    calls.append(LLMToolCall(id: id, name: name, arguments: block["input"] ?? .object([])))
                }
            }
            return LLMReply(turn: LLMAssistantTurn(text: text, toolCalls: calls, raw: .array(content), provider: .claude), stop: stop)
        }
    }

    private static func stop(_ reason: String) -> LLMReply.Stop {
        switch reason {
        case "end_turn": return .end
        case "tool_use": return .toolUse
        case "max_tokens": return .maxTokens
        case "refusal": return .refusal
        default: return .other(reason)
        }
    }
}
