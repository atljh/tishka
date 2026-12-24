import Foundation

/// Gemini (through its OpenAI-compatible endpoint) and local servers: Ollama, LM Studio, llama.cpp.
///
/// The reply arrives whole, not as a stream. A value, like `ClaudeClient`: made for each request
/// from the settings of that moment.
struct OpenAICompatibleClient: LLMClient {
    /// `.gemini` or `.local`.
    var provider: LLMProviderID
    /// The server's address as the settings have it.
    var base: String
    var keys: KeyStore
    var fast: String
    var strong: String
    var transport: any WireTransport = URLSessionWire.shared
    var sleep: Wire.Sleep = Wire.sleep

    /// Whether a local server can be asked.
    enum Readiness: Equatable {
        case ready
        /// It answers, but does not have the model.
        case missingModel
        case down(WireFailure)
        case badAddress
    }

    func capabilities() async -> LLMCapabilities {
        var problem: String?
        if provider == .gemini {
            if key == nil { problem = noKey.message }
        } else {
            switch await readiness() {
            case .ready: break
            case .missingModel: problem = LLMError.response(.local, status: 404, model: fast, variable: keyName).message
            case .down(let failure): problem = LLMError.transport(failure, provider: .local, base: base).message
            case .badAddress: problem = badAddress.message
            }
        }
        // A local model is taken at its word here: whether it really sees pictures and calls
        // tools shows only when it is asked.
        return LLMCapabilities(provider: provider, images: true, tools: true, problem: problem)
    }

    /// Asks a local server for its models, with two seconds to answer: that tells "not running"
    /// from "running without the model" before the first message.
    func readiness() async -> Readiness {
        guard let url = OpenAIWire.url("models", base: base) else { return .badAddress }
        let request = WireRequest(method: "GET", url: url, headers: ["Authorization": "Bearer \(key ?? "")"], timeout: 2)
        do {
            let response = try await transport.send(request)
            guard (200..<300).contains(response.status), let body = try? JSONValue.parse(await response.data(limit: 1 << 20)),
                  let models = body["data"]?.array?.compactMap({ $0["id"]?.string }), !models.isEmpty else {
                return .ready   // it answers: what it lacks, the request itself will say
            }
            // Ollama lists "name:latest" for a model pulled as "name".
            return models.contains { $0 == fast || $0 == fast + ":latest" || $0 + ":latest" == fast } ? .ready : .missingModel
        } catch let failure as WireFailure {
            return .down(failure)
        } catch {
            return .down(.unreachable)
        }
    }

    func complete(_ request: LLMRequest, onText: (@Sendable (String) -> Void)?) async throws -> LLMReply {
        guard let key else { throw noKey }
        guard let url = OpenAIWire.url("chat/completions", base: base) else { throw badAddress }
        let model = request.tier == .fast || strong.isEmpty ? fast : strong
        var wire = WireRequest(url: url, headers: ["Authorization": "Bearer \(key)", "Content-Type": "application/json"],
                               body: Data(OpenAIWire.body(request, model: model, provider: provider).serialized().utf8),
                               timeout: request.timeout)
        // ponytail: nothing arrives from these servers until the whole reply is ready, and a local
        // model may have to load first. A caller who left the default gets three minutes; a
        // timeout chosen on purpose is kept. Upgrade: make `LLMRequest.timeout` optional.
        if provider == .local, request.timeout == LLMRequest(messages: []).timeout { wire.timeout = 180 }

        do {
            let response = try await Wire.send(wire, over: transport, sleep: sleep)
            guard (200..<300).contains(response.status) else {
                let error = await LLMError.failing(response, provider: provider, model: model, variable: keyName, secret: key)
                try Task.checkCancellation()
                throw error
            }
            let data = try await response.data()
            try Task.checkCancellation()
            guard let body = try? JSONValue.parse(data), let reply = OpenAIWire.reply(body, provider: provider) else {
                throw LLMError.cutOff(provider)
            }
            if !reply.text.isEmpty { onText?(reply.text) }
            return reply
        } catch let failure as WireFailure {
            try Task.checkCancellation()
            throw LLMError.transport(failure, provider: provider, base: base)
        }
    }

    /// The key to send. A local server wants one and ignores it.
    private var key: String? {
        provider == .gemini ? keys.value("GEMINI_API_KEY") ?? keys.value("GOOGLE_API_KEY") : keys.value("LOCAL_API_KEY") ?? "local"
    }

    /// The variable to name in a sentence about the key.
    private var keyName: String {
        guard provider == .gemini else { return "LOCAL_API_KEY" }
        return keys.value("GEMINI_API_KEY") == nil && keys.value("GOOGLE_API_KEY") != nil ? "GOOGLE_API_KEY" : "GEMINI_API_KEY"
    }

    private var noKey: LLMError { .noKey(provider, variable: keyName, file: keys.shownPath) }

    private var badAddress: LLMError {
        LLMError(kind: .unreachable, provider: provider, message: tr(
            "The address of your local model doesn't look right: \(base). It should be like http://localhost:11434/v1/",
            "Адрес локальной модели выглядит неверно: \(base). Он должен быть таким: http://localhost:11434/v1/"))
    }
}
