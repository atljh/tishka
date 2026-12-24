import Foundation

/// The model the user chose, as one `LLMClient`.
///
/// The choice is read from the settings at the start of every request, so switching brains in
/// the menu applies to the next thing asked, with nothing to restart. "auto" is the first that
/// can answer: Claude (has a key), Gemini (has a key), a local server (it answers), the model
/// on this Mac.
public final class LLMRouter: LLMClient {
    private let settings: SettingsStore
    private let keys: KeyStore
    private let onDevice: (any LLMClient)?
    private let transport: any WireTransport

    /// - Parameter onDevice: Apple's on-device model, where the Mac has one.
    public convenience init(settings: SettingsStore, keys: KeyStore, onDevice: (any LLMClient)? = nil) {
        self.init(settings: settings, keys: keys, onDevice: onDevice, transport: URLSessionWire.shared)
    }

    init(settings: SettingsStore, keys: KeyStore, onDevice: (any LLMClient)?, transport: any WireTransport) {
        self.settings = settings
        self.keys = keys
        self.onDevice = onDevice
        self.transport = transport
    }

    public func capabilities() async -> LLMCapabilities { await current().capabilities() }

    public func complete(_ request: LLMRequest, onText: (@Sendable (String) -> Void)?) async throws -> LLMReply {
        try await current().complete(request, onText: onText)
    }

    /// The provider chosen right now, with its model names and its address, as a client that no
    /// longer follows the settings. Work that spans several requests (a chat turn, a task of the
    /// hands) takes one at its start, so a switch in the menu cannot split it between two models.
    public func current() async -> any LLMClient {
        let chosen = await settings.value
        let defaults = Settings()
        func name(_ value: String, _ fallback: String) -> String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? fallback : trimmed
        }
        let claude = ClaudeClient(keys: keys, fast: name(chosen.claudeFast, defaults.claudeFast),
                                  strong: name(chosen.claudeStrong, defaults.claudeStrong), transport: transport)
        let gemini = OpenAICompatibleClient(provider: .gemini, base: OpenAIWire.geminiBase, keys: keys,
                                            fast: name(chosen.geminiFast, defaults.geminiFast),
                                            strong: name(chosen.geminiStrong, defaults.geminiStrong), transport: transport)
        let localFast = name(chosen.localFast, defaults.localFast)
        let local = OpenAICompatibleClient(provider: .local, base: name(chosen.localURL, defaults.localURL), keys: keys,
                                           fast: localFast, strong: name(chosen.localStrong, localFast), transport: transport)

        switch LLMProviderID(rawValue: chosen.provider) {
        case .claude: return claude
        case .gemini: return gemini
        case .local: return local
        case .apple:
            return onDevice ?? Unavailable(provider: .apple, kind: .unsupported, problem: tr(
                "The model on this Mac needs macOS 26 and Apple Intelligence.",
                "Для модели на этом Mac нужны macOS 26 и Apple Intelligence."))
        case nil:   // "auto", and anything this version does not know
            if await claude.capabilities().problem == nil { return claude }
            if await gemini.capabilities().problem == nil { return gemini }
            let server = await local.readiness()
            if server == .ready { return local }
            if let onDevice, await onDevice.capabilities().problem == nil { return onDevice }
            if server == .missingModel {   // one command away: the quickest fix there is
                return Unavailable(provider: .local, kind: .modelMissing,
                                   problem: LLMError.response(.local, status: 404, model: localFast, variable: "LOCAL_API_KEY").message)
            }
            return Unavailable(provider: .claude, kind: .noKey, problem: tr(
                "I have nothing to think with yet. Add ANTHROPIC_API_KEY or GEMINI_API_KEY to \(keys.shownPath), or start Ollama.",
                "Мне пока нечем думать. Добавьте ANTHROPIC_API_KEY или GEMINI_API_KEY в \(keys.shownPath) либо запустите Ollama."))
        }
    }
}

/// What the router hands out when nothing can answer: the reason, as a sentence.
private struct Unavailable: LLMClient {
    var provider: LLMProviderID
    var kind: LLMError.Kind
    var problem: String

    func capabilities() async -> LLMCapabilities {
        LLMCapabilities(provider: provider, images: false, tools: false, problem: problem)
    }

    func complete(_ request: LLMRequest, onText: (@Sendable (String) -> Void)?) async throws -> LLMReply {
        throw LLMError(kind: kind, provider: provider, message: problem)
    }
}
