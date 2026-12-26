import Foundation
import Testing
@testable import TishkaCore

@Suite struct ClaudeFailureTests {
    private let hi = LLMRequest(messages: [.user("hi")])

    init() { _ = settingsFile }

    private func client(_ wire: any WireTransport, keys lines: String = "ANTHROPIC_API_KEY=sk-ant-test") throws -> ClaudeClient {
        ClaudeClient(keys: try keys(lines), fast: "claude-haiku-5-5", strong: "claude-sonnet-5-6", transport: wire, sleep: { _ in })
    }

    private func failure(_ steps: [ScriptedWire.Step]) async throws -> LLMError {
        let claude = try client(ScriptedWire(steps))
        return await TishkaCoreTests.failure { try await claude.complete(hi) }
    }

    @Test func aStreamCutInTheMiddleOfAnEventIsAFailure() async throws {
        let cut = try await failure([.respond(chunks: try fixture("claude-cut.sse").chunks(of: 9))])
        #expect(cut == LLMError(kind: .other, provider: .claude, message: "The reply was cut off. Try me again."))
        let dropped = try await failure([.respond(chunks: [try fixture("claude-cut.sse")], then: WireFailure.connectionLost)])
        #expect(dropped.message == "The reply was cut off. Try me again.")
        let stalled = try await failure([.respond(chunks: [try fixture("claude-cut.sse")], then: WireFailure.timedOut)])
        #expect(stalled.kind == .timedOut)
    }

    @Test func aGarbledEventIsAFailure() async throws {
        let error = try await failure([.respond("data: {\"type\":\"message_start\"\n\ndata: {\"type\":\"message_stop\"}\n\n")])
        #expect(error.message == "The reply was cut off. Try me again.")
    }

    @Test func anErrorInTheMiddleOfTheStreamIsNamedByItsType() async throws {
        let error = try await failure([.respond(try fixture("claude-overloaded.sse"))])
        #expect(error == LLMError(kind: .overloaded, provider: .claude, message: "Claude is overloaded right now. Try me again in a moment."))
        var reply = ClaudeWire.Reply()
        #expect(throws: LLMError(kind: .other, provider: .claude, message: "Something broke on Claude's side (api_error).")) {
            _ = try reply.take(try json(#"{"type":"error","error":{"type":"api_error","message":"Internal server error"}}"#))
        }
    }

    /// The call may look whole and is not what the tool asked for: it must not run.
    @Test func aReplyThatMissedItsSchemaBringsNoCalls() throws {
        var reply = ClaudeWire.Reply()
        for event in [#"{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"t","name":"press_element","input":{}}}"#,
                      #"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"element\": 1}"}}"#,
                      #"{"type":"content_block_stop","index":0}"#, #"{"type":"message_delta","delta":{"stop_reason":"schema_enforcement_failed"}}"#,
                      #"{"type":"message_stop"}"#] {
            _ = try reply.take(try json(event))
        }
        let finished = try reply.finished()
        #expect(finished.stop == .misshapen && finished.turn.toolCalls.isEmpty)
        let verdict = LLMAssistantTurn(text: #"{"shown": true}"#)
        #expect(LLMReply(turn: verdict, stop: .misshapen).json == nil && LLMReply(turn: verdict, stop: .end).json != nil)
    }

    @Test func aMissingKeyIsSaidBeforeAnythingIsSent() async throws {
        let wire = ScriptedWire([])
        let claude = try client(wire, keys: "ANTHROPIC_API_KEY=\n")
        let error = await TishkaCoreTests.failure { try await claude.complete(hi) }
        #expect(error.kind == .noKey)
        #expect(error.message == "I need a key to think. Add it in my menu: Brain › Add an API key…")
        #expect(wire.requests.isEmpty)
        #expect(await claude.capabilities() == LLMCapabilities(provider: .claude, images: true, tools: true, streams: true, problem: error.message))
        #expect(await (try client(wire)).capabilities().problem == nil)
    }

    @Test func statusesBecomeSentences() async throws {
        let expected: [(Int, String, LLMError.Kind, String)] = [
            (401, "authentication_error", .keyRejected, "My Claude key was rejected. Check ANTHROPIC_API_KEY in my menu: Brain › Add an API key…"),
            (403, "permission_error", .keyRejected, "My Claude key was rejected. Check ANTHROPIC_API_KEY in my menu: Brain › Add an API key…"),
            (402, "billing_error", .other, outOfCredit),
            (404, "not_found_error", .modelMissing, "Claude doesn't know the model claude-haiku-5-5. Check its name in \(settingsFile)."),
            (413, "request_too_large", .tooLong, "That is too much for me to take in at once."),
            (400, "invalid_request_error", .other, "Something broke on Claude's side (400)."),
        ]
        for (status, type, kind, sentence) in expected {
            let wire = ScriptedWire([.respond(status, #"{"type":"error","error":{"type":"\#(type)","message":"m"},"request_id":"req_1"}"#)])
            let claude = try client(wire)
            let error = await TishkaCoreTests.failure { try await claude.complete(hi) }
            #expect(error == LLMError(kind: kind, provider: .claude, status: status, message: sentence))
            #expect(wire.requests.count == 1, "\(status) is not worth another try")
        }
        let recorded = try await failure([.respond(401, try fixture("claude-error-401.json"))])
        #expect(recorded.kind == .keyRejected)
    }

    @Test func aBusyServerIsRetriedThenReported() async throws {
        let expected: [(Int, LLMError.Kind, String)] = [
            (429, .rateLimited, "I've hit the rate limit. Try me again in a minute."),
            (529, .overloaded, "Claude is overloaded right now. Try me again in a moment."),
            (500, .other, "Something broke on Claude's side (500)."),
            (504, .timedOut, "I waited too long for Claude to answer."),
        ]
        for (status, kind, sentence) in expected {
            let wire = ScriptedWire([.respond(status, "{}"), .respond(status, "{}"), .respond(status, "not json at all")])
            let claude = try client(wire)
            let error = await TishkaCoreTests.failure { try await claude.complete(hi) }
            #expect(error == LLMError(kind: kind, provider: .claude, status: status, message: sentence))
            #expect(wire.requests.count == 3)
        }
        let recovered = ScriptedWire([.respond(529, "{}"), .respond(try fixture("claude-text.sse"))])
        #expect(try await client(recovered).complete(hi).stop == .end)
    }

    private let outOfCredit = "Claude says the account is out of credit. Add some at platform.claude.com, under Billing. "
        + "A Max, Ultra or Team plan includes some: claim them on claude.ai, under Settings › Billing."

    /// It comes as a mistake in the request, with nothing but its words to tell.
    @Test func anEmptyAccountIsToldApart() async throws {
        let body = #"{"type":"error","error":{"type":"invalid_request_error","message":"Your credit balance is too low to access the Anthropic API. Please go to Plans & Billing to upgrade or purchase credits."}}"#
        #expect(try await failure([.respond(400, body)]) == LLMError(kind: .other, provider: .claude, status: 400, message: outOfCredit))
    }

    @Test func aSpentMonthIsNotARateLimit() async throws {
        let body = #"{"type":"error","error":{"type":"rate_limit_error","message":"m","details":{"error_code":"enforced_spend_limit_reached"}}}"#
        let error = try await failure(Array(repeating: .respond(429, body), count: 3))
        #expect(error == LLMError(kind: .other, provider: .claude, status: 429,
                                  message: "Claude says the account has reached its spending limit for this month. See Limits at platform.claude.com."))
    }

    @Test func noAnswerAtAllBecomesASentence() async throws {
        #expect(try await failure([.fail(WireFailure.unreachable)])
            == LLMError(kind: .unreachable, provider: .claude, message: "I can't reach Claude right now."))
        #expect(try await failure([.fail(WireFailure.timedOut)])
            == LLMError(kind: .timedOut, provider: .claude, message: "I waited too long for Claude to answer."))
    }

    @Test func aCancelledRequestThrowsCancellation() async throws {
        let waiting = try client(ScriptedWire([.hang]))
        let asking = Task { [hi] in try await waiting.complete(hi) }
        asking.cancel()
        await #expect(throws: CancellationError.self) { _ = try await asking.value }

        // Cancelled while the reply is arriving: the stream just ends, and that is not "cut off".
        let (body, feed) = AsyncThrowingStream<Data, Error>.makeStream()
        feed.yield(try fixture("claude-cut.sse"))
        let streaming = try client(OneBody(body: body))
        let reading = Task { [hi] in
            try await streaming.complete(hi) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                feed.finish()
            }
        }
        await #expect(throws: CancellationError.self) { _ = try await reading.value }
    }

    private struct OneBody: WireTransport {
        let body: AsyncThrowingStream<Data, Error>
        func send(_ request: WireRequest) async throws -> WireResponse { WireResponse(status: 200, body: body) }
    }

    @Test func theLogKeepsTheNameOfAFailureAndNothingItQuotes() async throws {
        let secret = "sk-ant-secret-0123456789"
        let body = Data(#"{"type":"error","error":{"type":"authentication_error","message":"bad key \#(secret)"}}"#.utf8)
        #expect(LLMError.names(in: body) == "authentication_error")
        #expect(LLMError.names(in: Data("<html>\n  Bad gateway \(secret)</html>".utf8)) == "")
        #expect(LLMError.names(in: try fixture("gemini-error-key.json")) == "INVALID_ARGUMENT")
        // What was asked, wherever it turns up: a server after FastAPI sends back the value it stumbled over.
        #expect(LLMError.names(in: Data(#"{"detail":[{"type":"string_type","msg":"not a string","input":"Tell Anna"}]}"#.utf8)) == "")
        #expect(LLMError.names(in: Data(#"{"error":{"type":"bad request","code":"no such value: Tell Anna","param":"messages[0].content"}}"#.utf8))
            == "messages[0].content")

        let claude = try client(ScriptedWire([.respond(401, body)]), keys: "ANTHROPIC_API_KEY=\(secret)")
        #expect(!(await TishkaCoreTests.failure { try await claude.complete(hi) }).message.contains(secret))
    }
}
