import Foundation

/// Ollama's own form of the same request (`/api/chat`). Only there can it be told how long the model's context has to be:
/// asked in the chat-completions form it gives 4096 tokens on most Macs, and turns down whatever is longer, as one look at
/// a web page is. Made from that form and read back into it, so that what is sent and what a reply means is decided once.
enum OllamaWire {
    /// In tokens, for what goes in and what comes out. One length for every request: for another one it loads the model anew.
    static let context = 16_384

    static func body(_ body: JSONValue) -> JSONValue {
        var names: [String: JSONValue] = [:]
        let messages = (body["messages"]?.array ?? []).map { message -> JSONValue in
            var message = message
            if message["content"] == .null { message["content"] = "" }
            if let parts = message["content"]?.array {
                message["content"] = .string(parts.compactMap { $0["text"]?.string }.joined(separator: "\n"))
                message["images"] = .array(parts.compactMap { $0["image_url"]?["url"]?.string?.split(separator: ",").last.map { .string(String($0)) } })
            }
            if let calls = message["tool_calls"]?.array {
                message["tool_calls"] = .array(calls.map { call in
                    var call = call, function = call["function"] ?? .object([])
                    if let id = call["id"]?.string { names[id] = function["name"] }
                    if let written = function["arguments"]?.string { function["arguments"] = (try? JSONValue.parse(written)) ?? .object([]) }
                    call["function"] = function
                    return call
                })
            }
            if let id = message["tool_call_id"]?.string { message["tool_name"] = names[id] }
            return message
        }
        var own: JSONValue = ["model": body["model"] ?? .null, "messages": .array(messages), "stream": false,
                              "options": ["num_ctx": .init(context), "num_predict": body["max_tokens"] ?? .null]]
        own["tools"] = body["tools"]
        if body["response_format"] != nil { own["format"] = "json" }
        if body["reasoning_effort"] != nil { own["think"] = false }
        return own
    }

    static func reply(_ body: JSONValue) -> JSONValue {
        ["choices": [["message": body["message"] ?? .null, "finish_reason": body["done_reason"] ?? .null]]]
    }
}
