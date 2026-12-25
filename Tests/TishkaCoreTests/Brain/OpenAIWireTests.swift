import Foundation
import Testing
@testable import TishkaCore

@Suite struct OpenAIWireTests {
    // MARK: The address

    @Test func theBaseIsTakenAsPeopleTypeIt() {
        let expected = "http://localhost:11434/v1/chat/completions"
        for base in ["http://localhost:11434/v1/", "http://localhost:11434/v1", "http://localhost:11434/v1//",
                     "  http://localhost:11434/v1/\n", "http://localhost:11434/v1/chat/completions", "http://localhost:11434/v1/chat/completions/"] {
            #expect(OpenAIWire.url("chat/completions", base: base)?.absoluteString == expected, "\(base)")
        }
        #expect(OpenAIWire.url("models", base: "http://192.168.1.20:1234/v1")?.absoluteString == "http://192.168.1.20:1234/v1/models")
        #expect(OpenAIWire.url("chat/completions", base: OpenAIWire.geminiBase)?.absoluteString
            == "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")
    }

    @Test func whatIsNotAnAddressIsRefused() {
        for base in ["", "   ", "localhost:11434/v1", "ftp://example.com/v1", "http://", "/v1", "file:///etc/passwd"] {
            #expect(OpenAIWire.url("chat/completions", base: base) == nil, "\(base)")
        }
    }

    // MARK: The request

    @Test func buildsAChatCompletionRequest() throws {
        let request = LLMRequest(system: "You are Tishka.", messages: [.user("hi")], tools: ChatTools.all, maxTokens: 4000)
        let body = OpenAIWire.body(request, model: "gemini-flash-latest", provider: .gemini)
        #expect(body.members?.map(\.key) == ["model", "max_tokens", "messages", "tools", "reasoning_effort"])
        #expect(body["model"]?.string == "gemini-flash-latest")
        #expect(body["max_tokens"]?.int == 4000)
        #expect(try body["messages"] == json(#"[{"role":"system","content":"You are Tishka."},{"role":"user","content":"hi"}]"#))
        #expect(body["reasoning_effort"]?.string == "low")
        // Room to think first is for those who do. A small model here may go on until it is stopped.
        let long = LLMRequest(messages: [.user("hi")], maxTokens: HandsLimits.replyTokens)
        #expect([LLMProviderID.gemini, .local].map { OpenAIWire.body(long, model: "m", provider: $0)["max_tokens"]?.int } == [8192, 4000])
        let tools = try #require(body["tools"]?.array)
        #expect(tools.map { $0["function"]?["name"]?.string } == ["use_computer", "show_on_screen", "look_at_screen"])
        #expect(tools.allSatisfy { $0["type"]?.string == "function" && $0["function"]?["description"]?.string?.isEmpty == false })
        // Gemini's schema reader rejects the keyword that closes an object.
        #expect(try tools[0]["function"]?["parameters"] == json("""
            {"type":"object","properties":{"task":{"type":"string","description":"The request in plain words, as the user put it."}},"required":["task"]}
            """))
        #expect(!body.serialized().contains("additionalProperties"))
    }

    @Test func leavesOutWhatIsNotAsked() throws {
        var request = LLMRequest(messages: [.user("hi")])
        request.effort = nil
        #expect(try OpenAIWire.body(request, model: "m", provider: .local) == json(#"{"model":"m","max_tokens":2000,"messages":[{"role":"user","content":"hi"}]}"#))
    }

    @Test func aRoundThatMustBeWordsGetsNoTools() {
        var request = LLMRequest(messages: [.user("hi")], tools: ChatTools.all)
        request.toolChoice = .none
        let body = OpenAIWire.body(request, model: "m", provider: .local)
        #expect(body["tools"] == nil)
        #expect(body["tool_choice"] == nil)
    }

    @Test func aLocalModelIsAskedNotToThinkAndGeminiToThinkLittle() {
        var request = LLMRequest(messages: [.user("hi")])
        #expect(OpenAIWire.body(request, model: "m", provider: .local)["reasoning_effort"]?.string == "none")
        #expect(OpenAIWire.body(request, model: "m", provider: .gemini)["reasoning_effort"]?.string == "low")
        // However hard the task: a model that cannot think turns any other word down.
        request.effort = .high
        #expect(OpenAIWire.body(request, model: "m", provider: .local)["reasoning_effort"]?.string == "none")
        #expect(OpenAIWire.body(request, model: "m", provider: .gemini)["reasoning_effort"]?.string == "high")
    }

    @Test func jsonModeAsksForAnObjectAndSpellsOutTheSchema() throws {
        var request = LLMRequest(system: "Judge.", messages: [.user("hi")])
        request.jsonSchema = try json(#"{"type":"object","properties":{"shown":{"type":"boolean"}}}"#)
        let body = OpenAIWire.body(request, model: "m", provider: .gemini)
        #expect(try body["response_format"] == json(#"{"type":"json_object"}"#))
        #expect(body["messages"]?[0]?["content"]?.string
            == "Judge.\n\nAnswer with one JSON object and nothing else. Its schema:\n{\"type\":\"object\",\"properties\":{\"shown\":{\"type\":\"boolean\"}}}")
        request.system = ""
        #expect(OpenAIWire.body(request, model: "m", provider: .gemini)["messages"]?[0]?["content"]?.string?.hasPrefix("Answer with one JSON object") == true)
    }

    @Test func aToolRoundGoesBackAsItCameWithPicturesAfterTheToolMessages() throws {
        let first = try #require(OpenAIWire.reply(try JSONValue.parse(try fixture("openai-tool.json")), provider: .gemini))
        let picture = Data([0xFF, 0xD8, 0xFF, 0xE0])
        let request = LLMRequest(messages: [
            .user("open Mail"), .assistant(first.turn),
            .toolResults([LLMToolResult(id: "call0", text: "{\"state\":\"done\"}"),
                          LLMToolResult(id: "call_look_7", parts: [.jpeg(picture)]),
                          LLMToolResult(id: "call2", parts: [.text("Here it is."), .jpeg(picture)], isError: true)]),
        ])
        #expect(try OpenAIWire.body(request, model: "m", provider: .gemini)["messages"] == json(#"""
            [{"role":"user","content":"open Mail"},
             {"role":"assistant","content":"Let me open Mail.","tool_calls":[
               {"id":"call0","type":"function","function":{"name":"use_computer","arguments":"{\"task\":\"open Mail\"}"},
                "extra_content":{"google":{"thought_signature":"CiQB0e2Kb3sig"}}},
               {"id":"call_look_7","type":"function","function":{"name":"look_at_screen","arguments":"{not json"}}]},
             {"role":"tool","tool_call_id":"call0","content":"{\"state\":\"done\"}"},
             {"role":"tool","tool_call_id":"call_look_7","content":"The screenshot is in the next message."},
             {"role":"tool","tool_call_id":"call2","content":"Here it is."},
             {"role":"user","content":[{"type":"image_url","image_url":{"url":"data:image/jpeg;base64,/9j/4A=="}},
                                       {"type":"image_url","image_url":{"url":"data:image/jpeg;base64,/9j/4A=="}}]}]
            """#))
    }

    @Test func aTurnFromAnotherProviderIsRebuilt() throws {
        let claude = LLMAssistantTurn(text: "Opening Mail.", toolCalls: [useComputer("open Mail", id: "toolu_1")],
                                      raw: try json(#"[{"type":"text","text":"Opening Mail."}]"#), provider: .claude)
        let request = LLMRequest(messages: [.user([.text("look"), .jpeg(Data([1]))]), .assistant(claude), .assistant(""), .assistant("Plain.")])
        #expect(try OpenAIWire.body(request, model: "m", provider: .local)["messages"] == json(#"""
            [{"role":"user","content":[{"type":"text","text":"look"},{"type":"image_url","image_url":{"url":"data:image/jpeg;base64,AQ=="}}]},
             {"role":"assistant","content":"Opening Mail.","tool_calls":[
               {"id":"toolu_1","type":"function","function":{"name":"use_computer","arguments":"{\"task\":\"open Mail\"}"}}]},
             {"role":"assistant","content":"Plain."}]
            """#))
    }

    // MARK: The reply

    @Test func readsTextWithoutTheThinking() throws {
        let reply = try #require(OpenAIWire.reply(try JSONValue.parse(try fixture("openai-text.json")), provider: .local))
        #expect(reply.text == "Two agents are busy.")
        #expect(reply.stop == .end)
        #expect(reply.turn.toolCalls.isEmpty)
        #expect(reply.turn.provider == .local)
        // What is sent back within the turn has no thinking in it either.
        #expect(try reply.turn.raw == json(#"{"role":"assistant","content":"Two agents are busy."}"#))
    }

    @Test func readsToolCallsAndGivesEachAnId() throws {
        let reply = try #require(OpenAIWire.reply(try JSONValue.parse(try fixture("openai-tool.json")), provider: .gemini))
        #expect(reply.stop == .toolUse)
        #expect(reply.text == "Let me open Mail.")
        // No id: "call<index>". Arguments that are not JSON: an empty object.
        #expect(reply.turn.toolCalls == [useComputer("open Mail", id: "call0"), lookAtScreen(id: "call_look_7")])
        #expect(reply.turn.raw?["tool_calls"]?.array?.map { $0["id"]?.string } == ["call0", "call_look_7"])
    }

    private func reply(_ message: String, finish: String) throws -> LLMReply {
        try #require(OpenAIWire.reply(try json(#"{"choices":[{"index":0,"message":\#(message),"finish_reason":"\#(finish)"}]}"#), provider: .local))
    }

    @Test func otherShapesOfAReply() throws {
        let call = #"{"id":"c1","type":"function","function":{"name":"use_computer","arguments":{"task":"x"}}}"#
        // Arguments already an object, and "stop" beside calls (older Ollama).
        let object = try reply(#"{"role":"assistant","content":null,"tool_calls":[\#(call)]}"#, finish: "stop")
        #expect(object.stop == .toolUse && object.turn.toolCalls == [useComputer("x", id: "c1")])
        #expect(try object.turn.raw == json(#"{"role":"assistant","content":null,"tool_calls":[\#(call)]}"#))
        // Cut by the token limit: the call has half its arguments and must not run.
        let cut = try reply(#"{"role":"assistant","content":"Sending","tool_calls":[\#(call)]}"#, finish: "length")
        #expect(cut.stop == .maxTokens && cut.turn.toolCalls.isEmpty && cut.turn.raw?["tool_calls"] == nil)
        #expect(try reply(#"{"role":"assistant","content":""}"#, finish: "content_filter").stop == .refusal)
        #expect(try reply(#"{"role":"assistant","content":"x"}"#, finish: "function_call").stop == .other("function_call"))
        #expect(try reply(#"{"role":"assistant","content":[{"type":"text","text":"Two "},{"type":"text","text":"parts."}]}"#, finish: "stop").text == "Two parts.")
        let nameless = try reply(#"{"role":"assistant","content":"x","tool_calls":[{"id":"c1","type":"function","function":{}}]}"#, finish: "tool_calls")
        #expect(nameless.stop == .other("tool_calls") && nameless.turn.toolCalls.isEmpty)
    }

    @Test func whatIsNotACompletionIsNotRead() throws {
        for body in [#"{}"#, #"{"choices":[]}"#, #"{"choices":[{"index":0}]}"#, #"{"choices":[{"message":"text"}]}"#, #"{"error":{"message":"no"}}"#, "[]"] {
            #expect(OpenAIWire.reply(try json(body), provider: .local) == nil, "\(body)")
        }
    }

    @Test func stripsThinkingHoweverItIsWritten() {
        #expect(OpenAIWire.withoutThinking("<think>a</think>Hello <THINK>b</Think>there.") == "Hello there.")
        #expect(OpenAIWire.withoutThinking("  Plain.  ") == "Plain.")
        // A span that never closes runs to the end.
        #expect(OpenAIWire.withoutThinking("Answer. <think>and then I wondered") == "Answer.")
        // Some servers send only the closing tag, with the reasoning before it.
        #expect(OpenAIWire.withoutThinking("so the answer is four</think>\n\nFour.") == "Four.")
        #expect(OpenAIWire.withoutThinking("<think>only thinking</think>") == "")
        #expect(OpenAIWire.withoutThinking("2 < 3 and a <b> tag stay") == "2 < 3 and a <b> tag stay")
    }

    @Test func manySpansAreStrippedInOnePass() {
        let text = String(repeating: "x<think></think>", count: 16_384)
        let began = threadSeconds()
        #expect(OpenAIWire.withoutThinking(text).count == 16_384)
        #expect(threadSeconds() - began < 3)   // removed one by one they took ten seconds
    }

    @Test func aReplyFarBeyondItsLimitIsCut() throws {
        // A server that ignores `max_tokens`. Uncut, all of it would go to the island, and back with each later message.
        let endless = String(repeating: "x<think></think>", count: 20_000)
        #expect(try reply(#"{"role":"assistant","content":"\#(endless)"}"#, finish: "stop").text == String(repeating: "x", count: 4000))
    }
}
