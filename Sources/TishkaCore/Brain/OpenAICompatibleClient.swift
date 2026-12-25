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
        guard provider == .local else { return capabilities(key == nil ? noKey.message : nil) }
        let found = await readiness()
        // Its list is not the last word: llama.cpp gives the file it loaded and answers to any
        // name. A server that really lacks the model says so when it is asked.
        return capabilities(found == .missingModel ? nil : problem(found))
    }

    /// A local server's, for the menu. Nothing leaves this Mac for it: a server on another machine is
    /// taken at its address, as a cloud provider is at its key. A model not on the list counts as missing.
    func menuCapabilities() async -> LLMCapabilities {
        let host = OpenAIWire.url("models", base: base)?.host?.lowercased()
        let elsewhere = host.map { !["localhost", "127.0.0.1", "::1", "0.0.0.0"].contains($0) } ?? false
        return capabilities(elsewhere ? nil : problem(await readiness()))
    }

    /// A local model is taken at its word: whether it really sees pictures and calls tools shows
    /// only when it is asked.
    private func capabilities(_ problem: String?) -> LLMCapabilities {
        LLMCapabilities(provider: provider, images: true, tools: true, problem: problem)
    }

    /// Why a local server cannot be asked, as a sentence; nil when it can.
    func problem(_ readiness: Readiness) -> String? {
        switch readiness {
        case .ready: return nil
        case .missingModel: return LLMError.response(.local, status: 404, model: fast, variable: keyName).message
        case .down(let failure): return LLMError.transport(failure, provider: .local, base: base).message
        case .badAddress: return badAddress.message
        }
    }

    /// Asks a local server for its models, and gives up after two seconds of silence: that tells
    /// "not running" from "running without the model" before the first message.
    func readiness() async -> Readiness {
        guard let url = OpenAIWire.url("models", base: base) else { return .badAddress }
        let request = WireRequest(method: "GET", url: url, headers: ["Authorization": "Bearer \(key ?? "")"], timeout: 2)
        do {
            let response = try await transport.send(request)
            guard (200..<300).contains(response.status), let body = try? JSONValue.parse(await response.data(limit: 1 << 20)),
                  let list = body["data"], list == .null || list.array != nil else {
                return .ready   // it answers: what it lacks, the request itself will say
            }
            let models = list.array?.compactMap { $0["id"]?.string } ?? []   // null: nothing is pulled yet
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
        let own = await ollama(), body = OpenAIWire.body(request, model: model, provider: provider)
        // Nothing arrives from these servers until the whole reply is ready, and a local model may have to load first.
        let wire = WireRequest(url: own ?? url, headers: ["Authorization": "Bearer \(key)", "Content-Type": "application/json"],
                               body: Data((own == nil ? body : OllamaWire.body(body)).serialized().utf8),
                               timeout: request.timeout ?? (provider == .local ? 180 : 60))

        do {
            let response = try await Wire.send(wire, over: transport, sleep: sleep)
            guard (200..<300).contains(response.status) else {
                let error = await LLMError.failing(response, provider: provider, model: model, variable: keyName)
                try Task.checkCancellation()
                throw error
            }
            let data = try await response.data()
            guard let body = try? JSONValue.parse(data), let reply = OpenAIWire.reply(own == nil ? body : OllamaWire.reply(body), provider: provider) else {
                throw LLMError.cutOff(provider)
            }
            if !reply.text.isEmpty { onText?(reply.text) }
            return reply
        } catch let failure as WireFailure {
            try Task.checkCancellation()
            throw LLMError.transport(failure, provider: provider, base: base)
        }
    }

    /// Where Ollama takes a request in its own form, if it is Ollama that answers here.
    // ponytail: asked before every request, which takes it a millisecond
    private func ollama() async -> URL? {
        guard provider == .local, let models = OpenAIWire.url("models", base: base)?.absoluteString, models.hasSuffix("/v1/models"),
              let root = URL(string: String(models.dropLast("v1/models".count))),
              let response = try? await transport.send(WireRequest(method: "GET", url: root.appendingPathComponent("api/version"),
                                                                   headers: ["Authorization": "Bearer \(key ?? "")"], timeout: 2)),
              response.status == 200, let said = try? JSONValue.parse(await response.data(limit: 1 << 10)), said["version"]?.string != nil
        else { return nil }
        return root.appendingPathComponent("api/chat")
    }

    /// The key to send.
    private var key: String? {
        provider == .gemini ? keys.value("GEMINI_API_KEY") ?? keys.value("GOOGLE_API_KEY")
            : keys.value("LOCAL_API_KEY") ?? OpenAICompatibleClient.standIn
    }

    /// Sent where the user has no key for the local server: it wants one and ignores it. No secret.
    private static let standIn = "local"

    /// The variable to name in a sentence about the key.
    private var keyName: String {
        guard provider == .gemini else { return "LOCAL_API_KEY" }
        return keys.value("GEMINI_API_KEY") == nil && keys.value("GOOGLE_API_KEY") != nil ? "GOOGLE_API_KEY" : "GEMINI_API_KEY"
    }

    private var noKey: LLMError { .noKey(provider) }

    private var badAddress: LLMError {
        LLMError(kind: .unreachable, provider: provider, message: tr(
            "localURL in \(Paths.shown(Paths.settings.path)) doesn't look right: \(base). It should be like http://localhost:11434/v1/",
            "localURL в \(Paths.shown(Paths.settings.path)) выглядит неверно: \(base). Нужно что-то вроде http://localhost:11434/v1/"))
    }
}
