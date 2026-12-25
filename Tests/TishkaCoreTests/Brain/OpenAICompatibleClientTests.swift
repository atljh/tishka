import Foundation
import Testing
@testable import TishkaCore

@Suite struct OpenAICompatibleClientTests {
    private let hi = LLMRequest(messages: [.user("hi")])
    private let localBase = "http://localhost:11434/v1/"

    init() { _ = settingsFile }

    private func gemini(_ wire: ScriptedWire, keys lines: String = "GEMINI_API_KEY=g-test") throws -> OpenAICompatibleClient {
        OpenAICompatibleClient(provider: .gemini, base: OpenAIWire.geminiBase, keys: try keys(lines), fast: "gemini-flash-latest",
                               strong: "gemini-pro-latest", transport: wire, sleep: { _ in })
    }

    private func local(_ wire: ScriptedWire, base: String? = nil, keys lines: String = "", strong: String = "") throws -> OpenAICompatibleClient {
        OpenAICompatibleClient(provider: .local, base: base ?? localBase, keys: try keys(lines), fast: "qwen3-vl:8b-instruct",
                               strong: strong, transport: wire, sleep: { _ in })
    }

    private func failure(_ client: OpenAICompatibleClient) async -> LLMError {
        await TishkaCoreTests.failure { try await client.complete(hi) }
    }

    // MARK: Asking

    @Test func asksGeminiAndHandsTheWholeReplyOver() async throws {
        let wire = ScriptedWire([.respond(try fixture("openai-text.json"))])
        let heard = Heard()
        let reply = try await gemini(wire).complete(LLMRequest(tier: .strong, messages: [.user("hi")])) { heard.take($0) }
        #expect(reply.text == "Two agents are busy.")
        #expect(heard.pieces == ["Two agents are busy."])
        let sent = try #require(wire.requests.first)
        #expect(sent.method == "POST")
        #expect(sent.url.absoluteString == "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")
        #expect(sent.headers == ["Authorization": "Bearer g-test", "Content-Type": "application/json"])
        #expect(sent.timeout == 60)
        #expect(try wire.body()["model"]?.string == "gemini-pro-latest")
    }

    @Test func theGoogleKeyNameWorksToo() async throws {
        let wire = ScriptedWire([.respond(try fixture("openai-text.json")), .respond(401, "{}")])
        let client = try gemini(wire, keys: "GOOGLE_API_KEY=from-google")
        _ = try await client.complete(hi)
        #expect(wire.requests.first?.headers["Authorization"] == "Bearer from-google")
        #expect(await failure(client).message == "My Gemini key was rejected. Check GOOGLE_API_KEY in my menu: Brain › Add an API key…")
    }

    @Test func geminiWithoutAKeySaysSoBeforeAnythingIsSent() async throws {
        let wire = ScriptedWire([])
        let client = try gemini(wire, keys: "GEMINI_API_KEY=  ")
        let error = await failure(client)
        #expect(error == LLMError(kind: .noKey, provider: .gemini, message: "I need a Gemini key to think. Add it in my menu: Brain › Add an API key…"))
        #expect(await client.capabilities() == LLMCapabilities(provider: .gemini, images: true, tools: true, problem: error.message))
        #expect(wire.requests.isEmpty)
        #expect(await (try gemini(wire)).capabilities().problem == nil)
    }

    @Test func aLocalServerGetsAKeyItIgnoresAndTimeToLoad() async throws {
        let wire = ScriptedWire([.respond(try fixture("openai-text.json")), .respond(try fixture("openai-text.json")),
                                 .respond(try fixture("openai-text.json"))])
        _ = try await local(wire, base: "http://localhost:11434/v1").complete(LLMRequest(tier: .strong, messages: [.user("hi")]))
        var hurried = hi
        hurried.timeout = 20
        _ = try await local(wire, keys: "LOCAL_API_KEY=lm-studio", strong: "big-model").complete(hurried)
        _ = try await local(wire, strong: "big-model").complete(LLMRequest(tier: .strong, messages: [.user("hi")]))

        #expect(wire.requests.map(\.url.absoluteString) == Array(repeating: "http://localhost:11434/v1/chat/completions", count: 3))
        #expect(wire.requests.map { $0.headers["Authorization"] } == ["Bearer local", "Bearer lm-studio", "Bearer local"])
        // Nothing arrives until the whole reply is ready: the default wait is longer; a chosen one is kept.
        #expect(wire.requests.map(\.timeout) == [180, 20, 180])
        // No strong model set: the fast one does both.
        #expect(try [wire.body(0), wire.body(1), wire.body(2)].map { $0["model"]?.string } == ["qwen3-vl:8b-instruct", "qwen3-vl:8b-instruct", "big-model"])
        #expect(try wire.body()["reasoning_effort"]?.string == "none")
    }

    // MARK: Ollama

    private let ollama = #"{"version":"0.40.26"}"#

    /// Asked like the others it gives the model 4096 tokens on most Macs, and a step of his hands is longer.
    @Test func ollamaIsAskedInItsOwnFormForAContextThatIsLongEnough() async throws {
        let wire = ScriptedWire([.respond(try fixture("ollama-tool.json")), .respond(try fixture("ollama-text.json"))], ollama: ollama)
        var request = LLMRequest(tier: .strong, system: "Use the tools.", messages: [.user([.text("On the screen: #2 Save"), .jpeg(Data([1, 2, 3]))])],
                                 tools: [LLMTool(name: "press_element", description: "Press it.", schema: ["type": "object", "properties": [:]])], maxTokens: 4000)
        let first = try await local(wire).complete(request)
        #expect(first.stop == .toolUse && first.turn.toolCalls == [LLMToolCall(id: "call_w2lbw0vi", name: "press_element", arguments: ["element": 2, "say": "Save"])])
        #expect(wire.requests[0].url.absoluteString == "http://localhost:11434/api/chat" && wire.requests[0].timeout == 180)
        #expect(try wire.body(0) == json(#"""
        {"model": "qwen3-vl:8b-instruct", "messages": [{"role": "system", "content": "Use the tools."},
          {"role": "user", "content": "On the screen: #2 Save", "images": ["AQID"]}], "stream": false, "options": {"num_ctx": 16384, "num_predict": 4000},
         "tools": [{"type": "function", "function": {"name": "press_element", "description": "Press it.", "parameters": {"type": "object", "properties": {}}}}],
         "think": false}
        """#))

        // What it called comes back to it as it came; what another provider did, in the same shape. A result names its tool.
        let other = LLMToolCall(id: "toolu_1", name: "press_element", arguments: ["element": 1])
        request.messages += [.assistant(LLMAssistantTurn(text: "", toolCalls: [other])), .toolResults([LLMToolResult(id: "toolu_1", text: "failed")]),
                             .assistant(first.turn), .toolResults([LLMToolResult(id: "call_w2lbw0vi", text: "ok")])]
        let last = try await local(wire).complete(request)
        #expect(last.stop == .end && last.text == "The document has been saved successfully.")
        #expect(try Array(wire.body(1)["messages"]?.array?.dropFirst(2) ?? []) == json(#"""
        [{"role": "assistant", "content": "", "tool_calls": [{"id": "toolu_1", "type": "function", "function": {"name": "press_element", "arguments": {"element": 1}}}]},
         {"role": "tool", "tool_call_id": "toolu_1", "content": "failed", "tool_name": "press_element"},
         {"role": "assistant", "content": "", "tool_calls": [{"id": "call_w2lbw0vi", "function": {"index": 0, "name": "press_element", "arguments": {"element": 2, "say": "Save"}}}]},
         {"role": "tool", "tool_call_id": "call_w2lbw0vi", "content": "ok", "tool_name": "press_element"}]
        """#).array)
    }

    @Test func anAnswerInJSONAndOneCutShortComeFromOllamaToo() async throws {
        let wire = ScriptedWire([.respond(#"{"message":{"role":"assistant","content":"{\"consequential\": tr"},"done":true,"done_reason":"length"}"#)], ollama: ollama)
        var request = hi
        request.jsonSchema = ["type": "object"]
        #expect(try await local(wire).complete(request).stop == .maxTokens)
        #expect(try wire.body()["format"]?.string == "json" && wire.body()["messages"]?[0]?["content"]?.string?.contains("Its schema") == true)
    }

    /// LM Studio answers any address with 200 and a word that it does not know it. What is not under `/v1` is no Ollama.
    @Test(arguments: [("http://localhost:1234/v1/", #"{"error":"Unexpected endpoint or method. (GET /api/version)"}"#), ("http://localhost:11434/openai", #"{"version":"0.40.26"}"#)])
    func anotherServerIsAskedLikeTheRest(base: String, says: String) async throws {
        let wire = ScriptedWire([.respond(try fixture("openai-text.json"))], ollama: says)
        #expect(try await local(wire, base: base).complete(hi).text == "Two agents are busy.")
        #expect(wire.requests.first?.url.lastPathComponent == "completions")
    }

    // MARK: Failures

    @Test func statusesBecomeSentencesInTheProvidersOwnName() async throws {
        let model = "qwen3-vl:8b-instruct"
        let expected: [(LLMProviderID, Int, LLMError.Kind, String)] = [
            (.gemini, 401, .keyRejected, "My Gemini key was rejected. Check GEMINI_API_KEY in my menu: Brain › Add an API key…"),
            (.gemini, 403, .keyRejected, "My Gemini key was rejected. Check GEMINI_API_KEY in my menu: Brain › Add an API key…"),
            (.gemini, 404, .modelMissing, "Gemini doesn't know the model gemini-flash-latest. Check its name in \(settingsFile)."),
            (.gemini, 400, .other, "Something broke on Gemini's side (400)."),
            (.local, 401, .keyRejected, "Your local model server turned my key down. Check LOCAL_API_KEY in my menu: Brain › Add an API key…"),
            (.local, 404, .modelMissing, "Run `ollama pull \(model)`: your local model server doesn't have it. Or name one it has in localFast, in \(settingsFile)."),
            (.local, 400, .other, "Something broke on your local model's side (400)."),
        ]
        for (provider, status, kind, sentence) in expected {
            let wire = ScriptedWire([.respond(status, #"{"error":{"message":"no","type":"invalid_request_error"}}"#)])
            let error = await failure(provider == .gemini ? try gemini(wire) : try local(wire))
            #expect(error == LLMError(kind: kind, provider: provider, status: status, message: sentence))
            #expect(wire.requests.count == 1)
        }
    }

    @Test func geminiSaysABadKeyWithStatus400() async throws {
        // The words are recorded: its own two kinds of keys have different ones, and whatever is no key of its own gets the first.
        let recorded = ["Please pass a valid API key", "Invalid Auth key."]
            .map { Data(#"[{"error":{"code":400,"message":"\#($0)","status":"INVALID_ARGUMENT"}}]"#.utf8) }
        for body in [try fixture("gemini-error-key.json")] + recorded {
            let error = await failure(try gemini(ScriptedWire([.respond(400, body)])))
            #expect(error == LLMError(kind: .keyRejected, provider: .gemini, status: 400,
                                      message: "My Gemini key was rejected. Check GEMINI_API_KEY in my menu: Brain › Add an API key…"))
        }
    }

    @Test func aPromptThatDoesNotFitIsKnownByTypeOrCode() async throws {
        let expected: [(error: String, kind: LLMError.Kind)] = [
            (#"{"code":400,"message":"the request exceeds the context","type":"exceed_context_size_error"}"#, .tooLong),   // llama.cpp
            (#"{"code":"context_length_exceeded","message":"no","type":"invalid_request_error"}"#, .tooLong),              // after OpenAI
            (#"{"code":null,"message":"context_length_exceeded","type":"invalid_request_error"}"#, .other),                // words prove nothing,
            // but Ollama has nothing else for it, on neither of its endpoints.
            (#"{"message":"the prompt is longer than the context length currently available to the model; shorten the prompt","type":"invalid_request_error","param":null,"code":null}"#, .tooLong),
            (#""request (10312 tokens) exceeds the available context size (2048 tokens), try increasing it""#, .tooLong),
            // LM Studio: llama.cpp's answer handed on as text, and (before that) words of its own.
            (#""Engine protocol predict request returned 400: {\"error\": {\"code\": 400, \"message\": \"request (6420 tokens) exceeds the available context size (4096 tokens), try increasing it\", \"type\": \"exceed_context_size_error\", \"n_prompt_tokens\": 6420, \"n_ctx\": 4096}}""#, .tooLong),
            (#"" Trying to keep the first 15857 tokens when context the overflows. However, the model is loaded with context length of only 4096 tokens, which is not enough.""#, .tooLong),
        ]
        for (error, kind) in expected {
            #expect(await failure(try local(ScriptedWire([.respond(400, #"{"error":\#(error)}"#)]))).kind == kind, "\(error)")
        }
        #expect(await failure(try local(ScriptedWire([.respond(413, "")]))).message
            == "That is longer than your local model's context. If its server lets you set that, 16,000 tokens are enough.")
        #expect(await failure(try gemini(ScriptedWire([.respond(413, "")]))).message == "That is too much for me to take in at once.")
    }

    @Test func aBusyServerIsRetriedThenReported() async throws {
        let limited = ScriptedWire([.respond(429, "{}"), .respond(429, "{}"), .respond(429, "{}")])
        #expect(await failure(try gemini(limited)).message == "I've hit the rate limit. Try me again in a minute.")
        #expect(limited.requests.count == 3)
        let broken = ScriptedWire([.respond(503, "{}"), .respond(503, "{}"), .respond(503, "{}")])
        #expect(await failure(try local(broken)).message == "Your local model is overloaded right now. Try me again in a moment.")
        let recovered = ScriptedWire([.respond(500, "{}"), .respond(try fixture("openai-text.json"))])
        #expect(try await gemini(recovered).complete(hi).text == "Two agents are busy.")
    }

    @Test func noAnswerBecomesASentenceThatNamesTheAddress() async throws {
        #expect(await failure(try local(ScriptedWire([.fail(WireFailure.unreachable)])))
            == LLMError(kind: .unreachable, provider: .local, message: "Nothing answers at http://localhost:11434/v1/. Start your model server, or quit me, set localURL in \(settingsFile) (LM Studio: http://localhost:1234/v1/) and open me again."))
        #expect(await failure(try gemini(ScriptedWire([.fail(WireFailure.unreachable)]))).message == "I can't reach Gemini right now.")
        #expect(await failure(try local(ScriptedWire([.fail(WireFailure.timedOut)])))
            == LLMError(kind: .timedOut, provider: .local, message: "I waited too long for your local model to answer."))
        // A public host over plain http is App Transport Security's refusal, not a server that is down.
        #expect(await failure(try local(ScriptedWire([.fail(WireFailure.needsHTTPS)]), base: "http://example.com/v1")).message
            == "macOS will not let me use plain http for http://example.com/v1. Use an https address, or one on this Mac or your own network.")
    }

    @Test func aBadAddressIsSaidWithoutAsking() async throws {
        let wire = ScriptedWire([])
        let client = try local(wire, base: "localhost:11434")
        let error = await failure(client)
        #expect(error == LLMError(kind: .unreachable, provider: .local,
                                  message: "localURL in \(settingsFile) doesn't look right: localhost:11434. It should be like http://localhost:11434/v1/"))
        #expect(await client.readiness() == .badAddress)
        #expect(await client.capabilities().problem == error.message)
        #expect(wire.requests.isEmpty)
    }

    @Test func aReplyThatIsNotACompletionIsAFailure() async throws {
        #expect(await failure(try local(ScriptedWire([.respond("<html>hello</html>")]))).message == "The reply was cut off. Try me again.")
        #expect(await failure(try local(ScriptedWire([.respond(#"{"choices":[]}"#)]))).message == "The reply was cut off. Try me again.")
        let dropped = ScriptedWire([.respond(chunks: [Data("{\"choices\":".utf8)], then: WireFailure.connectionLost)])
        #expect(await failure(try local(dropped)).kind == .unreachable)
    }

    #if compiler(>=6.2)   // a test in a process of its own needs Swift 6.2
    @Test func theLogNamesTheFailureAndQuotesNothing() async {
        await #expect(processExitsWith: .success) {   // the log is one for the whole process
            let file = try scratchDirectory().appendingPathComponent("tishka.log")
            Log.open(file)
            let wire = ScriptedWire([.respond(400, #"{"error":{"type":"invalid_request_error","message":"bad content: Tell Anna, key lm-studio"}}"#)])
            let client = OpenAICompatibleClient(provider: .local, base: "http://localhost:11434/v1/", keys: try keys("LOCAL_API_KEY=lm-studio"),
                                                fast: "m", strong: "", transport: wire)
            _ = try? await client.complete(LLMRequest(messages: [.user("Tell Anna")]))
            Log.flush()
            let log = try String(contentsOf: file, encoding: .utf8)
            #expect(log.contains("local said 400 invalid_request_error\n"))
            #expect(!log.contains("Anna") && !log.contains("lm-studio"))
        }
    }
    #endif

    @Test func aCancelledRequestThrowsCancellation() async throws {
        let client = try local(ScriptedWire([.hang]))
        let asking = Task { [hi] in try await client.complete(hi) }
        asking.cancel()
        await #expect(throws: CancellationError.self) { _ = try await asking.value }
    }

    // MARK: Is the local server there

    @Test func asksTheServerForItsModels() async throws {
        let wire = ScriptedWire([.respond(try fixture("openai-models.json"))])
        #expect(await (try local(wire, keys: "LOCAL_API_KEY=k")).readiness() == .ready)
        let sent = try #require(wire.requests.first)
        #expect(sent.method == "GET")
        #expect(sent.url.absoluteString == "http://localhost:11434/v1/models")
        #expect(sent.headers == ["Authorization": "Bearer k"])
        #expect(sent.timeout == 2)
        #expect(sent.body == nil)
    }

    @Test func tellsARunningServerWithoutTheModelFromOneThatIsDown() async throws {
        func client(_ step: ScriptedWire.Step, fast: String = "qwen3-vl:8b-instruct") throws -> OpenAICompatibleClient {
            OpenAICompatibleClient(provider: .local, base: localBase, keys: try keys(), fast: fast, strong: "", transport: ScriptedWire([step]))
        }
        let models = try fixture("openai-models.json")
        #expect(await (try client(.respond(models), fast: "mistral")).readiness() == .missingModel)
        // Ollama lists "name:latest" for a model pulled as "name".
        #expect(await (try client(.respond(models), fast: "llama3.2")).readiness() == .ready)
        #expect(await (try client(.respond(#"{"data":[{"id":"phi4"}]}"#), fast: "phi4:latest")).readiness() == .ready)
        // Nothing pulled yet: an empty list, or null in its place.
        #expect(await (try client(.respond(#"{"object":"list","data":[]}"#))).readiness() == .missingModel)
        #expect(await (try client(.respond(#"{"object":"list","data":null}"#))).readiness() == .missingModel)
        // It answers, but not with a list we can read: the request itself will say what is wrong.
        #expect(await (try client(.respond(404, "not found"))).readiness() == .ready)
        #expect(await (try client(.respond(#"{"object":"list"}"#))).readiness() == .ready)
        #expect(await (try client(.fail(WireFailure.unreachable))).readiness() == .down(.unreachable))
        #expect(await (try client(.fail(WireFailure.timedOut))).readiness() == .down(.timedOut))

        #expect(await (try client(.respond(models))).capabilities() == LLMCapabilities(provider: .local, images: true, tools: true))
        // Chosen, it is asked all the same: llama.cpp lists the file it loaded and answers to any name.
        #expect(await (try client(.respond(models), fast: "mistral")).capabilities().problem == nil)
        #expect(await (try client(.fail(WireFailure.unreachable))).capabilities().problem
            == "Nothing answers at http://localhost:11434/v1/. Start your model server, or quit me, set localURL in \(settingsFile) (LM Studio: http://localhost:1234/v1/) and open me again.")
    }

    @Test func forTheMenuOnlyAServerOnThisMacIsAsked() async throws {
        for base in ["http://localhost:11434/v1/", "http://LOCALHOST:11434/v1", "http://127.0.0.1:1234/v1", "http://[::1]:8080/v1", "http://0.0.0.0:11434/v1"] {
            let wire = ScriptedWire([.fail(WireFailure.unreachable)])
            #expect(await (try local(wire, base: base)).menuCapabilities().problem != nil, "\(base)")
            #expect(wire.requests.count == 1, "\(base)")
        }
        // Another machine is taken at its address, as a cloud provider is at its key.
        for base in ["http://192.168.1.20:1234/v1", "http://mac-mini.local:11434/v1", "https://models.example.com/v1", "http://localhost.example.com/v1"] {
            let wire = ScriptedWire([])
            #expect(await (try local(wire, base: base)).menuCapabilities().problem == nil, "\(base)")
            #expect(wire.requests.isEmpty, "\(base)")
        }
        #expect(await (try local(ScriptedWire([]), base: "localhost:11434")).menuCapabilities().problem
            == "localURL in \(settingsFile) doesn't look right: localhost:11434. It should be like http://localhost:11434/v1/")
    }

    @Test func theProbeIsNotRetried() async throws {
        let wire = ScriptedWire([.respond(503, "{}")])
        #expect(await (try local(wire)).readiness() == .ready)
        #expect(wire.requests.count == 1)
    }
}
