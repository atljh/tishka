import Foundation

/// Claude, over the Messages API: the reply streams, tools are strict, the system prompt is cached.
///
/// A value: the router makes one for each request from the settings of that moment, so the
/// model names can never belong to a different provider than the endpoint. The key is read when
/// the request is made.
struct ClaudeClient: LLMClient {
    static let keyName = "ANTHROPIC_API_KEY"

    var keys: KeyStore
    var fast: String
    var strong: String
    var transport: any WireTransport = URLSessionWire.shared
    var sleep: Wire.Sleep = Wire.sleep

    func capabilities() async -> LLMCapabilities {
        LLMCapabilities(provider: .claude, images: true, tools: true, streams: true, problem: keys.value(ClaudeClient.keyName) == nil ? noKey.message : nil)
    }

    private var noKey: LLMError { .noKey(.claude) }

    func complete(_ request: LLMRequest, onText: (@Sendable (String) -> Void)?) async throws -> LLMReply {
        guard let key = keys.value(ClaudeClient.keyName) else { throw noKey }
        let model = request.tier == .fast ? fast : strong
        let wire = WireRequest(url: ClaudeWire.endpoint,
                               headers: ["x-api-key": key, "anthropic-version": ClaudeWire.version, "content-type": "application/json"],
                               body: Data(ClaudeWire.body(request, model: model).serialized().utf8), timeout: request.timeout ?? 60)
        let response: WireResponse, start = ContinuousClock.now
        func since() -> Int { Int((ContinuousClock.now - start) / .milliseconds(1)) }
        do {
            response = try await Wire.send(wire, over: transport, sleep: sleep)
        } catch let failure as WireFailure {
            try Task.checkCancellation()
            throw LLMError.transport(failure, provider: .claude)
        }
        guard (200..<300).contains(response.status) else {
            let error = await LLMError.failing(response, provider: .claude, model: model, variable: ClaudeClient.keyName)
            try Task.checkCancellation()
            throw error
        }

        var reply = ClaudeWire.Reply()
        var lines = WireLines()
        var first: Int?, spoke: Int?
        do {
            for try await chunk in response.body {
                for line in try lines.append(chunk) {
                    guard let data = Wire.eventData(line) else { continue }
                    guard let event = try? JSONValue.parse(String(data)) else { throw LLMError.cutOff(.claude) }
                    if let text = try reply.take(event, model: model) { onText?(text) }
                    first = first ?? since()
                    if spoke == nil, reply.speaks { spoke = since() }
                }
            }
        } catch let failure as WireFailure {
            try Task.checkCancellation()
            throw failure == .timedOut ? LLMError.transport(failure, provider: .claude) : LLMError.cutOff(.claude)
        }
        // A cancelled task ends the stream quietly: say so before calling the reply cut off.
        try Task.checkCancellation()
        // Where the time went: up to the first event it reads, from there to its first word it thinks, and then it writes.
        Log.info("claude: \(model): begins after \(first ?? 0) ms, speaks after \(spoke ?? since()), ends after \(since()); "
            + "tokens: \(reply.fresh) read, \(reply.cached) from the cache, \(reply.written) written")
        return try reply.finished()
    }
}
