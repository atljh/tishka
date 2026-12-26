import Foundation

/// A tool's argument schema, as each wire format wants it.
///
/// `LLMTool.schema` is "an object with every property required and no extras". Claude's strict
/// tool use needs that spelled out on every object; Gemini's older schema reader rejects the
/// keyword that spells it out. So each client rewrites the schema its own way.
enum ToolSchema {
    /// Every object closed (`additionalProperties: false`) with all of its properties required.
    static func strict(_ schema: JSONValue) -> JSONValue {
        switch schema {
        case .array(let items):
            return .array(items.map(strict))
        case .object(let members):
            var object = JSONValue.object(members.map { .init($0.key, strict($0.value)) })
            guard object["type"]?.string == "object" else { return object }
            let properties = object["properties"]?.members ?? []
            if object["properties"] == nil { object["properties"] = .object([]) }
            object["required"] = .array(properties.map { .string($0.key) })
            if object["additionalProperties"] == nil { object["additionalProperties"] = false }
            return object
        default:
            return schema
        }
    }

    /// Without `additionalProperties`, at every depth.
    static func loose(_ schema: JSONValue) -> JSONValue {
        switch schema {
        case .array(let items):
            return .array(items.map(loose))
        case .object(let members):
            return .object(members.filter { $0.key != "additionalProperties" }.map { .init($0.key, loose($0.value)) })
        default:
            return schema
        }
    }
}

public extension LLMReply {
    /// The reply as JSON, for a request that asked for it (`LLMRequest.jsonSchema`). A code fence
    /// around the object, which small models like to add, is looked through. nil: not JSON, or not the shape asked for.
    var json: JSONValue? {
        guard stop != .misshapen else { return nil }
        var text = Substring(turn.text.trimmingCharacters(in: .whitespacesAndNewlines))
        if text.hasPrefix("```") {
            text = text.dropFirst(3)
            if text.lowercased().hasPrefix("json") { text = text.dropFirst(4) }
            if let close = text.range(of: "```", options: .backwards) { text = text[..<close.lowerBound] }
        }
        return try? JSONValue.parse(String(text))
    }
}
