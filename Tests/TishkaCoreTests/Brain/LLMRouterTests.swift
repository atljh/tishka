import Foundation
import Testing
@testable import TishkaCore

@Suite @MainActor struct LLMRouterTests {
    private let hi = LLMRequest(messages: [.user("hi")])
    private let bothKeys = "ANTHROPIC_API_KEY=sk-ant-test\nGEMINI_API_KEY=g-test"
    private let settings = SettingsStore(file: nil)

    init() { _ = settingsFile }

    private func router(_ provider: String = "auto", keys lines: String = "", wire steps: [ScriptedWire.Step] = [],
                        onDevice: (any LLMClient)? = nil) throws -> (router: LLMRouter, wire: ScriptedWire, keys: KeyStore) {
        settings.update { $0.provider = provider }
        let wire = ScriptedWire(steps), store = try keys(lines)
        return (LLMRouter(settings: settings, keys: store, onDevice: onDevice, transport: wire), wire, store)
    }

    // MARK: "auto"

    @Test func autoTakesClaudeWhenItHasAKey() async throws {
        let (router, wire, _) = try router(keys: bothKeys)
        #expect(await router.capabilities() == LLMCapabilities(provider: .claude, images: true, tools: true, streams: true))
        #expect(wire.requests.isEmpty)   // a key is enough: nobody is asked
    }

    @Test func autoTakesGeminiWithOnlyAGeminiKey() async throws {
        let (router, wire, _) = try router(keys: "ANTHROPIC_API_KEY=\nGOOGLE_API_KEY=g-test")
        #expect(await router.capabilities().provider == .gemini)
        #expect(wire.requests.isEmpty)
    }

    @Test func autoTakesALocalServerThatAnswers() async throws {
        let (router, wire, _) = try router(wire: [.respond(try fixture("openai-models.json")), .respond(try fixture("openai-text.json"))],
                                           onDevice: ScriptedLLM(.apple))
        #expect(try await router.complete(hi).text == "Two agents are busy.")
        #expect(wire.requests.map(\.url.absoluteString) == ["http://localhost:11434/v1/models", "http://localhost:11434/v1/chat/completions"])
    }

    @Test func autoTakesTheModelOnThisMacLast() async throws {
        let onDevice = ScriptedLLM(.apple, images: false, tools: false, [.says("Right here.")])
        let (router, wire, _) = try router(wire: [.fail(WireFailure.unreachable), .fail(WireFailure.unreachable)], onDevice: onDevice)
        #expect(await router.capabilities() == LLMCapabilities(provider: .apple, images: false, tools: false, streams: true))
        #expect(try await router.complete(hi).text == "Right here.")
        #expect(wire.requests.count == 2)   // the local server was tried first, both times
    }

    @Test func autoWithNothingSaysTheTwoQuickestFixes() async throws {
        let unready = ScriptedLLM(.apple, images: false, tools: false, problem: "Apple Intelligence is off.")
        for onDevice in [nil, unready] as [ScriptedLLM?] {
            let (router, _, keys) = try router(wire: [.fail(WireFailure.unreachable), .fail(WireFailure.unreachable)], onDevice: onDevice)
            let sentence = "I have nothing to think with yet. Add ANTHROPIC_API_KEY or GEMINI_API_KEY to \(keys.file.path), or start Ollama."
            #expect(await router.capabilities() == LLMCapabilities(provider: .claude, images: false, tools: false, problem: sentence))
            #expect(await failure { try await router.complete(hi) } == LLMError(kind: .noKey, provider: .claude, message: sentence))
        }
    }

    @Test func autoWithAServerButNoModelSaysTheCommand() async throws {
        settings.update { $0.localFast = "mistral" }
        let models = try fixture("openai-models.json")
        let (router, _, _) = try router(wire: [.respond(models), .respond(models)])
        let sentence = "Run `ollama pull mistral`: your local model server doesn't have it. Or name one it has in localFast, in \(settingsFile)."
        #expect(await router.capabilities() == LLMCapabilities(provider: .local, images: false, tools: false, problem: sentence))
        #expect(await failure { try await router.complete(hi) } == LLMError(kind: .modelMissing, provider: .local, message: sentence))
    }

    @Test func anUnknownChoiceIsAuto() async throws {
        for provider in ["", "gpt", "Claude ", "AUTO"] {
            let (router, _, _) = try router(provider, keys: "GEMINI_API_KEY=g-test")
            #expect(await router.capabilities().provider == .gemini, "\(provider)")
        }
    }

    // MARK: A choice

    @Test func aChoiceIsHonouredEvenWhenAnotherCouldAnswer() async throws {
        #expect(await (try router("gemini", keys: bothKeys)).router.capabilities().provider == .gemini)
        // Claude chosen, no Claude key: the problem is said, Gemini is not used behind the user's back.
        let (router, wire, keys) = try router("claude", keys: "GEMINI_API_KEY=g-test")
        let sentence = "I need a key to think. Add ANTHROPIC_API_KEY to \(keys.file.path)."
        #expect(await router.capabilities() == LLMCapabilities(provider: .claude, images: true, tools: true, streams: true, problem: sentence))
        #expect(await failure { try await router.complete(hi) }.kind == .noKey)
        #expect(wire.requests.isEmpty)
    }

    @Test func aLocalChoiceAsksTheLocalServerOnly() async throws {
        let (router, wire, _) = try router("local", keys: bothKeys, wire: [.respond(try fixture("openai-text.json")), .fail(WireFailure.unreachable)])
        #expect(try await router.complete(hi).turn.provider == .local)
        #expect(await router.capabilities().problem == "Nothing answers at http://localhost:11434/v1/. Start your model server, or quit me, set localURL in \(settingsFile) (LM Studio: http://localhost:1234/v1/) and open me again.")
        #expect(wire.requests.allSatisfy { $0.url.host == "localhost" })
        #expect(wire.requests.first?.headers["Authorization"] == "Bearer local")   // no cloud key goes to a local server
    }

    @Test func theModelOnThisMacCanBeChosen() async throws {
        let (with, _, _) = try router("apple", keys: bothKeys, onDevice: ScriptedLLM(.apple, images: false, tools: false, [.says("Right here.")]))
        #expect(try await with.complete(hi).text == "Right here.")
        let (without, _, _) = try router("apple", keys: bothKeys)
        let sentence = "The model on this Mac needs macOS 26 and Apple Intelligence."
        #expect(await without.capabilities() == LLMCapabilities(provider: .apple, images: false, tools: false, problem: sentence))
        #expect(await failure { try await without.complete(hi) } == LLMError(kind: .unsupported, provider: .apple, message: sentence))
    }

    // MARK: The menu

    @Test func theMenuHearsWhyEachProviderCannotAnswer() async throws {
        let (router, wire, keys) = try router(wire: [.fail(WireFailure.unreachable)])
        #expect(await router.allCapabilities() == [
            LLMCapabilities(provider: .claude, images: true, tools: true, streams: true,
                            problem: "I need a key to think. Add ANTHROPIC_API_KEY to \(keys.file.path)."),
            LLMCapabilities(provider: .gemini, images: true, tools: true,
                            problem: "I need a Gemini key to think. Add GEMINI_API_KEY to \(keys.file.path)."),
            LLMCapabilities(provider: .local, images: true, tools: true,
                            problem: "Nothing answers at http://localhost:11434/v1/. Start your model server, or quit me, set localURL in \(settingsFile) (LM Studio: http://localhost:1234/v1/) and open me again."),
            LLMCapabilities(provider: .apple, images: false, tools: false, problem: "The model on this Mac needs macOS 26 and Apple Intelligence."),
        ])
        #expect(wire.requests.map(\.timeout) == [2])   // an open menu does not wait long
    }

    @Test func aKeyIsEnoughForTheMenu() async throws {
        let (router, wire, _) = try router("gemini", keys: bothKeys, wire: [.respond(try fixture("openai-models.json"))],
                                           onDevice: ScriptedLLM(.apple, images: false, tools: false))
        let all = await router.allCapabilities()
        #expect(all.map(\.provider) == LLMProviderID.allCases && all.allSatisfy { $0.problem == nil })
        #expect(wire.requests.map(\.url.absoluteString) == ["http://localhost:11434/v1/models"])
    }

    @Test func theMenuNamesTheModelThatIsMissing() async throws {
        settings.update { $0.localFast = "mistral" }
        let (router, _, _) = try router("local", wire: [.respond(try fixture("openai-models.json"))])
        #expect(await router.allCapabilities()[2].problem == "Run `ollama pull mistral`: your local model server doesn't have it. Or name one it has in localFast, in \(settingsFile).")
    }

    @Test func theMenuAsksAllAtOnce() async throws {
        /// The server on this Mac, which answers only once the model on this Mac, the next in the
        /// list, has been asked too. One after the other, that never comes.
        struct Server: WireTransport {
            let asked: Heard
            func send(_ request: WireRequest) async throws -> WireResponse {
                for _ in 0..<5000 where asked.pieces.isEmpty { try await Task.sleep(nanoseconds: 1_000_000) }
                guard !asked.pieces.isEmpty else { throw WireFailure.timedOut }
                return try await ScriptedWire([.respond(try fixture("openai-models.json"))]).send(request)
            }
        }
        struct OnDevice: LLMClient {
            let asked: Heard
            func capabilities() async -> LLMCapabilities {
                asked.take("apple")
                return LLMCapabilities(provider: .apple, images: false, tools: false)
            }
            func complete(_ request: LLMRequest, onText: (@Sendable (String) -> Void)?) async throws -> LLMReply { throw CancellationError() }
        }
        let asked = Heard()
        let router = LLMRouter(settings: settings, keys: try keys(), onDevice: OnDevice(asked: asked), transport: Server(asked: asked))
        #expect(await router.allCapabilities()[2].problem == nil)
    }

    // MARK: Settings

    @Test func aSwitchAppliesToTheNextRequest() async throws {
        let (router, wire, _) = try router("claude", keys: bothKeys, wire: [.respond(try fixture("claude-text.sse")), .respond(try fixture("openai-text.json"))])
        _ = try await router.complete(hi)
        settings.update { $0.provider = "gemini" }
        _ = try await router.complete(hi)
        #expect(wire.requests.map(\.url.host) == ["api.anthropic.com", "generativelanguage.googleapis.com"])
        #expect(try [wire.body(0), wire.body(1)].map { $0["model"]?.string } == ["claude-haiku-5-5", "gemini-flash-latest"])
    }

    @Test func aTurnKeepsTheProviderItStartedWith() async throws {
        let (router, wire, _) = try router("claude", keys: bothKeys, wire: [.respond(try fixture("claude-text.sse"))])
        let pinned = await router.current()
        settings.update {
            $0.provider = "gemini"
            $0.claudeFast = "another-model"
        }
        _ = try await pinned.complete(hi)
        #expect(wire.requests.first?.url.host == "api.anthropic.com")
        #expect(try wire.body()["model"]?.string == "claude-haiku-5-5")
    }

    @Test func modelNamesAndTheAddressComeFromTheSettings() async throws {
        settings.update {
            $0.claudeStrong = " claude-opus-5-6 "
            $0.geminiFast = "gemini-3.8-flash"
            $0.localURL = "http://192.168.1.20:1234/v1"
            $0.localFast = "phi4"
            $0.localStrong = "phi4-big"
        }
        let strong = LLMRequest(tier: .strong, messages: [.user("hi")])
        let (claude, claudeWire, _) = try router("claude", keys: bothKeys, wire: [.respond(try fixture("claude-text.sse"))])
        _ = try await claude.complete(strong)
        #expect(try claudeWire.body()["model"]?.string == "claude-opus-5-6")
        let (gemini, geminiWire, _) = try router("gemini", keys: bothKeys, wire: [.respond(try fixture("openai-text.json"))])
        _ = try await gemini.complete(hi)
        #expect(try geminiWire.body()["model"]?.string == "gemini-3.8-flash")
        let (local, localWire, _) = try router("local", wire: [.respond(try fixture("openai-text.json"))])
        _ = try await local.complete(strong)
        #expect(localWire.requests.first?.url.absoluteString == "http://192.168.1.20:1234/v1/chat/completions")
        #expect(try localWire.body()["model"]?.string == "phi4-big")
    }

    @Test func blankSettingsFallBackToTheDefaults() async throws {
        settings.update {
            $0.claudeFast = "  "
            $0.localURL = ""
            $0.localFast = ""
            $0.localStrong = ""
        }
        let (claude, claudeWire, _) = try router("claude", keys: bothKeys, wire: [.respond(try fixture("claude-text.sse"))])
        _ = try await claude.complete(hi)
        #expect(try claudeWire.body()["model"]?.string == "claude-haiku-5-5")
        let (local, localWire, _) = try router("local", wire: [.respond(try fixture("openai-text.json"))])
        _ = try await local.complete(LLMRequest(tier: .strong, messages: [.user("hi")]))
        #expect(localWire.requests.first?.url.absoluteString == "http://localhost:11434/v1/chat/completions")
        #expect(try localWire.body()["model"]?.string == "qwen3-vl:8b-instruct")   // local strong defaults to local fast
    }

    @Test func aKeyAddedWhileRunningIsUsedByTheNextMessage() async throws {
        let (router, wire, keys) = try router(wire: [.fail(WireFailure.unreachable), .respond(try fixture("claude-text.sse"))])
        #expect(await router.capabilities().problem != nil)
        try Data("ANTHROPIC_API_KEY=sk-ant-new".utf8).write(to: keys.file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 5)], ofItemAtPath: keys.file.path)
        #expect(try await router.complete(hi).turn.provider == .claude)
        #expect(wire.requests.last?.headers["x-api-key"] == "sk-ant-new")
    }
}
