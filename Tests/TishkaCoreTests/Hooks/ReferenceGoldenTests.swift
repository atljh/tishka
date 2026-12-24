import Foundation
import Testing
@testable import TishkaCore

/// The reference's observable behaviour, vector by vector (`reference-golden.jsonl`). Every vector comes
/// out the same here, or is listed with its reason in `reference-differences.jsonl`:
///
/// - `{"fn", "in", "ours", "why"}`: this vector gives `ours` here, on purpose.
/// - `{"skip": fn, "why"}`: this function is not part of the hooks.
/// - `{"rule": name, "why"}`: a difference that holds for a whole class of vectors (see `Rule`).
@Suite struct ReferenceGoldenTests {
    enum Rule: String {
        /// A payload without a usable `session_id` gives nothing here; such vectors run with one added.
        case sessionRequired = "session-required"
        /// A `PostToolUse` the reference ignores still gives a bare event for its session.
        case postToolUseTouch = "post-tool-use-touch"
        /// A `Notification` that means "waiting" says so without words.
        case wordlessNotification = "wordless-notification"
    }

    struct Listed { var ours: JSONValue; var used = false }

    @Test func everyVectorMatchesOrIsListed() throws {
        var listed: [String: Listed] = [:]
        var skipped: Set<String> = []
        var rules: Set<Rule> = []
        for entry in try Self.lines("reference-differences") {
            #expect(entry["why"]?.string?.isEmpty == false, "a difference needs its reason: \(entry.serialized())")
            if let fn = entry["skip"]?.string { skipped.insert(fn); continue }
            if let name = entry["rule"]?.string { rules.insert(try #require(Rule(rawValue: name))); continue }
            let fn = try #require(entry["fn"]?.string), input = try #require(entry["in"]), ours = try #require(entry["ours"])
            listed[Self.id(fn, input)] = Listed(ours: ours)
        }

        var checked = 0
        for vector in try Self.lines("reference-golden") {
            let fn = try #require(vector["fn"]?.string), input = try #require(vector["in"]), expected = try #require(vector["out"])
            if skipped.contains(fn) { continue }
            #if !canImport(Darwin)
            // Turning an international host into punycode is Foundation's doing; off Apple platforms it is unverified.
            if fn == "pre", input["input"]?["url"]?.string?.contains("bücher") == true { continue }
            #endif
            guard var actual = Self.ours(fn, input, rules) else {
                Issue.record("no check for \(fn): implement it or skip it with a reason")
                continue
            }
            checked += 1
            var want = expected
            if fn == "mapHook" {
                if rules.contains(.sessionRequired), HookMapper.session(input["session_id"]) == nil { actual["session"] = nil }
                if rules.contains(.postToolUseTouch), input["hook_event_name"]?.string == "PostToolUse", want.isNull {
                    want = actual        // a bare event: checked just below to carry nothing else
                    #expect(actual.members?.allSatisfy { $0.key == "session" || $0.key == "project" } == true, "\(input.serialized())")
                }
            }
            if fn == "mapHook", rules.contains(.wordlessNotification), input["hook_event_name"]?.string == "Notification", want["bubble"] == "waiting for you" { want["bubble"] = nil }
            let id = Self.id(fn, input)
            if let entry = listed[id] {
                listed[id]?.used = true
                #expect(Self.canonical(actual) == Self.canonical(entry.ours), "listed difference no longer holds for \(fn) \(input.serialized())")
                #expect(Self.canonical(actual) != Self.canonical(want), "listed as a difference, but it matches the reference: \(fn) \(input.serialized())")
            } else {
                #expect(Self.canonical(actual) == Self.canonical(want), "\(fn) \(input.serialized()) gives \(Self.canonical(actual))")
            }
        }
        #expect(checked > 300)
        for (id, entry) in listed where !entry.used { Issue.record("listed difference matches no vector: \(id)") }
    }

    // MARK: Our side

    /// What we give for a vector, in the reference's shape. nil: nothing here answers to `fn`.
    static func ours(_ fn: String, _ input: JSONValue, _ rules: Set<Rule>) -> JSONValue? {
        let text = input.string ?? ""
        switch fn {
        case "redact": return .string(HookText.redact(text))
        case "stripDirs": return .string(ToolLine.stripDirectories(text))
        case "prettifyTool": return .string(ToolLine.prettify(text))
        case "isTest": return .bool(BashResult.isTest(text))
        case "buildKind":
            switch BashResult.buildKind(text) {
            case .build: return "Build failed"
            case .deploy: return "Deploy failed"
            case nil: return "__undefined__"
            }
        case "title":
            // "null" and "undefined" stand for a payload without a prompt.
            let payload: JSONValue = text == "null" || text == "undefined" ? [:] : ["prompt": .string(text)]
            return .string(HookMapper.title(payload) ?? "")
        case "bundleId(after trim)":
            return .bool(HookMapper.isBundleID(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        case "pre":
            let payload: JSONValue = ["hook_event_name": "PreToolUse", "session_id": "s1", "tool_name": input["tool"] ?? .null, "tool_input": input["input"] ?? .null]
            return reference(HookMapper().events(for: payload, app: nil, term: nil))
        case "mapHook":
            var payload = input
            if rules.contains(.sessionRequired), HookMapper.session(input["session_id"]) == nil { payload["session_id"] = "golden" }
            return reference(HookMapper().events(for: payload, app: nil, term: nil))
        default: return nil
        }
    }

    /// Our events as the reference would have written them: null for none, one object for one.
    static func reference(_ events: [IslandEvent]) -> JSONValue {
        let objects = events.map { event -> JSONValue in
            var out: JSONValue = [:]
            if let mood = event.mood { out["state"] = .string(mood == .needsYou ? "needs_attention" : mood.rawValue) }
            if let text = event.text { out["bubble"] = .string(text) }
            if let session = event.session { out["session"] = .string(session) }
            if let project = event.project { out["project"] = .string(project) }
            if let title = event.title { out["title"] = .string(title) }
            if event.turnEnded { out["ended"] = true }
            switch event.badge {
            case .set(let badge):
                var value: JSONValue = ["kind": .string(["pr": "pr", "tests": "fail", "build": "build"][badge.kind.rawValue] ?? ""), "text": .string(badge.text)]
                if let url = badge.url { value["url"] = .string(url) }
                out["badge"] = value
            case .clearFailures: out["badge"] = .null
            case nil: break
            }
            if let merged = event.merged { out["merged"] = merged.number.map { JSONValue($0) } ?? true }
            if event.interrupted { out["interrupted"] = true }
            if event.sessionEnded { out["sessionEnded"] = true }
            return out
        }
        return objects.count == 1 ? objects[0] : objects.isEmpty ? .null : .array(objects)
    }

    // MARK: Files

    static func lines(_ name: String) throws -> [JSONValue] {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "jsonl", subdirectory: "Fixtures/hooks"))
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map { try JSONValue.parse(String($0)) }
    }

    static func id(_ fn: String, _ input: JSONValue) -> String { fn + " " + canonical(input) }

    /// Compact JSON with object keys sorted, so two values compare whatever order their keys came in.
    static func canonical(_ value: JSONValue) -> String {
        func sorted(_ value: JSONValue) -> JSONValue {
            switch value {
            case .array(let items): return .array(items.map(sorted))
            case .object(let members): return .object(members.map { .init($0.key, sorted($0.value)) }.sorted { $0.key < $1.key })
            default: return value
            }
        }
        return sorted(value).serialized()
    }
}
