import Foundation
import Testing
@testable import TishkaCore

@Suite struct ClaudeClientTests {
    private let hi = LLMRequest(messages: [.user("hi")])

    private func client(_ wire: any WireTransport) throws -> ClaudeClient {
        ClaudeClient(keys: try keys("ANTHROPIC_API_KEY=sk-ant-test"), fast: "claude-haiku-5-5", strong: "claude-sonnet-5-6",
                     transport: wire, sleep: { _ in })
    }

    /// What the log needs to tell reading, thinking and writing apart.
    @Test func aReplyKnowsWhenItSpeaksAndWhatItTook() throws {
        var reply = ClaudeWire.Reply(), spoke: String?
        for line in String(decoding: try fixture("claude-tool.sse"), as: UTF8.self).split(separator: "\n") {
            guard let data = Wire.eventData(String(line)) else { continue }
            let event = try JSONValue.parse(String(data))
            _ = try reply.take(event)
            if spoke == nil, reply.speaks { spoke = event["content_block"]?["type"]?.string }
        }
        #expect(spoke == "text", "not at the thought before it")
        #expect(reply.fresh == 980 && reply.cached == 640 && reply.written == 61)
    }

    // MARK: The request

    @Test func sendsTheChatRequestTheMessagesAPIExpects() async throws {
        let wire = ScriptedWire([.respond(try fixture("claude-text.sse"))])
        var request = LLMRequest(system: "You are Tishka.", messages: [.user("earlier"), .assistant("an answer"), .user("who is working?")],
                                 tools: ChatTools.all, maxTokens: 4000)
        request.cacheSystem = true
        request.oneToolAtATime = true
        _ = try await client(wire).complete(request)

        let sent = try #require(wire.requests.first)
        #expect(sent.method == "POST")
        #expect(sent.url.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(sent.headers == ["x-api-key": "sk-ant-test", "anthropic-version": "2026-10-21", "content-type": "application/json"])
        #expect(sent.timeout == 60)

        let body = try wire.body()
        #expect(body.members?.map(\.key) == ["model", "max_tokens", "stream", "output_config", "system", "tools", "tool_choice", "messages"])
        #expect(body["model"]?.string == "claude-haiku-5-5")
        #expect(body["max_tokens"]?.int == 4000)
        #expect(body["stream"]?.bool == true)
        #expect(try body["output_config"] == json(#"{"effort":"low"}"#))
        #expect(try body["system"] == json(#"[{"type":"text","text":"You are Tishka.","cache_control":{"type":"ephemeral"}}]"#))
        #expect(try body["tool_choice"] == json(#"{"type":"auto","disable_parallel_tool_use":true}"#))
        #expect(try body["messages"] == json("""
            [{"role":"user","content":"earlier"},
             {"role":"assistant","content":[{"type":"text","text":"an answer"}]},
             {"role":"user","content":"who is working?"}]
            """))
        let tools = try #require(body["tools"]?.array)
        #expect(tools.map { $0["name"]?.string } == ["use_computer", "show_on_screen", "look_at_screen"])
        #expect(tools.allSatisfy { $0["strict"]?.bool == true && $0["input_schema"]?["additionalProperties"]?.bool == false })
        #expect(tools.allSatisfy { $0["description"]?.string?.isEmpty == false })
        #expect(try tools[0]["input_schema"]?["required"] == json(#"["task"]"#))
        #expect(try tools[2]["input_schema"] == json(#"{"type":"object","properties":{},"required":[],"additionalProperties":false}"#))
    }

    @Test func picksTheModelByTierAndLeavesOutWhatIsNotAsked() async throws {
        let wire = ScriptedWire([.respond(try fixture("claude-text.sse"))])
        var request = LLMRequest(tier: .strong, messages: [.user("hi")])
        request.effort = nil
        request.timeout = 15
        _ = try await client(wire).complete(request)
        // No sampling, no thinking configuration, no prefill: the messages end with the user's turn.
        #expect(try wire.body() == json(#"{"model":"claude-sonnet-5-6","max_tokens":2000,"stream":true,"messages":[{"role":"user","content":"hi"}]}"#))
        #expect(wire.requests.first?.timeout == 15)
    }

    @Test func theLastRoundKeepsItsToolsAndForbidsThem() async throws {
        let wire = ScriptedWire([.respond(try fixture("claude-text.sse")), .respond(try fixture("claude-text.sse"))])
        var request = LLMRequest(messages: [.user("hi")], tools: ChatTools.all)
        _ = try await client(wire).complete(request)
        request.toolChoice = .none
        _ = try await client(wire).complete(request)
        #expect(try wire.body(0)["tool_choice"] == json(#"{"type":"auto"}"#))
        #expect(try wire.body(1)["tool_choice"] == json(#"{"type":"none"}"#))
        // The cached prefix (tools, then system) is the same in both.
        #expect(try wire.body(0)["tools"] == wire.body(1)["tools"])
    }

    @Test func asksForJSONThroughTheOutputFormat() async throws {
        let wire = ScriptedWire([.respond(try fixture("claude-text.sse"))])
        var request = LLMRequest(messages: [.user("hi")])
        request.jsonSchema = try json(#"{"type":"object","properties":{"shown":{"type":"boolean"}}}"#)
        _ = try await client(wire).complete(request)
        #expect(try wire.body()["output_config"] == json("""
            {"effort":"low","format":{"type":"json_schema","schema":
              {"type":"object","properties":{"shown":{"type":"boolean"}},"required":["shown"],"additionalProperties":false}}}
            """))
    }

    @Test func aToolRoundGoesBackExactlyAsItCame() async throws {
        let wire = ScriptedWire([.respond(try fixture("claude-tool.sse")), .respond(try fixture("claude-text.sse"))])
        let claude = try client(wire)
        let first = try await claude.complete(LLMRequest(messages: [.user("open Mail")], tools: ChatTools.all))
        let picture = Data([0xFF, 0xD8, 0xFF, 0xE0])
        _ = try await claude.complete(LLMRequest(messages: [
            .user("open Mail"), .assistant(first.turn),
            .toolResults([LLMToolResult(id: "toolu_01A09q90qw90lq917835lq9", text: "{\"state\":\"done\"}"),
                          LLMToolResult(id: "toolu_2", parts: [.jpeg(picture)]),
                          LLMToolResult(id: "toolu_3", text: "It did not work.", isError: true)]),
        ], tools: ChatTools.all))

        let messages = try #require(try wire.body(1)["messages"]?.array)
        #expect(messages.count == 3)
        // The thinking block with its signature, the text, the call with a field we do not know: all of it, in order.
        #expect(try messages[1] == json(#"""
            {"role":"assistant","content":[
              {"type":"thinking","thinking":"Open Mail, then look.","signature":"EuYBCkQYAiJAsig1"},
              {"type":"text","text":"Opening Mail."},
              {"type":"tool_use","id":"toolu_01A09q90qw90lq917835lq9","name":"use_computer",
               "input":{"task":"open Mail and say \"hi\""},"caller":{"type":"direct"}}]}
            """#))
        // Every result of the round in one user message.
        #expect(try messages[2] == json(#"""
            {"role":"user","content":[
              {"type":"tool_result","tool_use_id":"toolu_01A09q90qw90lq917835lq9","content":"{\"state\":\"done\"}"},
              {"type":"tool_result","tool_use_id":"toolu_2",
               "content":[{"type":"image","source":{"type":"base64","media_type":"image/jpeg","data":"/9j/4A=="}}]},
              {"type":"tool_result","tool_use_id":"toolu_3","content":"It did not work.","is_error":true}]}
            """#))
    }

    @Test func aTurnFromAnotherProviderIsRebuiltFromItsTextAndCalls() async throws {
        let wire = ScriptedWire([.respond(try fixture("claude-text.sse"))])
        let foreign = LLMAssistantTurn(text: "Let me look.", toolCalls: [lookAtScreen(id: "call0")],
                                       raw: try json(#"{"role":"assistant","content":"Let me look."}"#), provider: .gemini)
        _ = try await client(wire).complete(LLMRequest(messages: [.user("what is on screen?"), .assistant(foreign), .assistant("")]))
        #expect(try wire.body()["messages"] == json("""
            [{"role":"user","content":"what is on screen?"},
             {"role":"assistant","content":[{"type":"text","text":"Let me look."},
                                            {"type":"tool_use","id":"call0","name":"look_at_screen","input":{}}]}]
            """))
    }

    // MARK: The reply

    @Test func streamsTextAndIgnoresWhatItDoesNotKnow() async throws {
        // Seven bytes at a time: no event arrives whole, and Cyrillic letters are cut in half.
        let wire = ScriptedWire([.respond(chunks: try fixture("claude-text.sse").chunks(of: 7))])
        let heard = Heard()
        let reply = try await client(wire).complete(hi) { heard.take($0) }
        #expect(heard.pieces == ["Two agents are busy. ", "«api» закончил пять минут назад."])
        #expect(reply.text == "Two agents are busy. «api» закончил пять минут назад.")
        #expect(reply.stop == .end)
        #expect(reply.turn.toolCalls.isEmpty)
        #expect(reply.turn.provider == .claude)
        #expect(reply.turn.raw?.array?.map { $0["type"]?.string } == ["thinking", "text"])
        #expect(reply.turn.raw?[0]?["signature"]?.string == "EqQBCkYIBxgCKkBsig0")
    }

    @Test func readsAToolCallWhoseInputArrivesInPieces() async throws {
        let wire = ScriptedWire([.respond(chunks: try fixture("claude-tool.sse").chunks(of: 11))])
        let reply = try await client(wire).complete(LLMRequest(messages: [.user("open Mail")], tools: ChatTools.all))
        #expect(reply.stop == .toolUse)
        #expect(reply.text == "Opening Mail.")
        #expect(reply.turn.toolCalls == [useComputer("open Mail and say \"hi\"", id: "toolu_01A09q90qw90lq917835lq9")])
    }

    private func reply(_ events: [String]) throws -> (reply: ClaudeWire.Reply, shown: String) {
        var reply = ClaudeWire.Reply()
        var shown = ""
        for event in events { shown += try reply.take(try json(event)) ?? "" }
        return (reply, shown)
    }

    @Test func aToolCallWithNoInputGetsAnEmptyObject() throws {
        let finished = try reply([
            #"{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu_1","name":"look_at_screen","input":{}}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"tool_use"}}"#,
            #"{"type":"message_stop"}"#,
        ]).reply.finished()
        #expect(finished.turn.toolCalls == [lookAtScreen(id: "toolu_1")])
    }

    @Test func aSecondTextBlockDoesNotRunIntoTheFirst() throws {
        let (reply, shown) = try reply([
            #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"One."}}"#,
            #"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Two"}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"."}}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#,
            #"{"type":"message_stop"}"#,
        ])
        #expect(shown == "One. Two.")
        #expect(try reply.finished().text == "One. Two.")
        // What goes back to the API is what came, without our space.
        #expect(try reply.finished().turn.raw == json(#"[{"type":"text","text":"One."},{"type":"text","text":"Two."}]"#))
    }

    @Test func aTextBlockOfWhiteSpaceIsNotSentBack() throws {
        let finished = try reply([
            #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":"sig"}}"#,
            #"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"\n\n"}}"#,
            #"{"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"toolu_1","name":"look_at_screen","input":{}}}"#,
            #"{"type":"content_block_stop","index":2}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"tool_use"}}"#,
            #"{"type":"message_stop"}"#,
        ]).reply.finished()
        // The empty thinking block stays: it is signed.
        #expect(finished.turn.raw?.array?.map { $0["type"]?.string } == ["thinking", "tool_use"])
    }

    @Test func aCallCutShortByTheTokenLimitIsNotHandedOver() throws {
        let finished = try reply([
            #"{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu_1","name":"use_computer","input":{}}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"task\": \"send the"}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"max_tokens"}}"#,
            #"{"type":"message_stop"}"#,
        ]).reply.finished()
        #expect(finished.stop == .maxTokens)
        #expect(finished.turn.toolCalls.isEmpty)
    }

    @Test func aCallWithBrokenInputFailsTheRound() throws {
        let broken = try reply([
            #"{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu_1","name":"use_computer","input":{}}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"task\": "}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"tool_use"}}"#,
            #"{"type":"message_stop"}"#,
        ]).reply
        #expect(throws: LLMError.cutOff(.claude)) { _ = try broken.finished() }
    }

    @Test func reportsARefusalAndHandsOverNoCalls() async throws {
        let wire = ScriptedWire([.respond(try fixture("claude-refusal.sse"))])
        let reply = try await client(wire).complete(hi)
        #expect(reply.stop == .refusal)
        #expect(reply.turn.toolCalls.isEmpty)
    }

    @Test func otherStopReasonsAreNamed() throws {
        let expected: [(String, LLMReply.Stop)] = [("end_turn", .end), ("max_tokens", .maxTokens), ("pause_turn", .other("pause_turn")),
                                                   ("stop_sequence", .other("stop_sequence"))]
        for (reason, stop) in expected {
            let finished = try reply([#"{"type":"message_delta","delta":{"stop_reason":"\#(reason)"}}"#, #"{"type":"message_stop"}"#]).reply.finished()
            #expect(finished.stop == stop)
        }
    }
}
