import Foundation
import Testing
@testable import TishkaCore
@testable import TishkaKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The model on this Mac. Everything here is local and silent; the tests that really ask it
/// something run only with `TISHKA_LIVE_ONDEVICE=1`, on a Mac that has Apple Intelligence.
@Suite struct AppleOnDeviceTests {
    static let live = ProcessInfo.processInfo.environment["TISHKA_LIVE_ONDEVICE"] == "1"

    @Test func theRouterGetsAClientOnlyWhereTheSystemHasTheModel() async {
        guard let client = OnDeviceModel.client() else {
            if #available(macOS 26, *) { Issue.record("macOS 26 or later should have a client") }
            return
        }
        let abilities = await client.capabilities()
        #expect(abilities.provider == .apple)
        #expect(!abilities.images && !abilities.tools)
    }

    #if canImport(FoundationModels)
    @available(macOS 26, *)
    @Test func earlierTurnsBecomeQuestionsAndAnswers() {
        let call = LLMToolCall(id: "c1", name: "look_at_screen", arguments: [:])
        let turns = AppleOnDevice.turns([
            .user("one"), .assistant("first answer"),
            .user("left without an answer"),
            .user([.text("two,"), .text("in parts")]), .assistant("second answer"),
            .user([.text("a picture"), .jpeg(Data([1]))]), .assistant("about the picture"),
            .user("three"), .assistant(LLMAssistantTurn(text: "", toolCalls: [call])), .toolResults([LLMToolResult(id: "c1", text: "{}")]),
            .assistant("after the tool"),
            .user("four"), .assistant("fourth answer"),
        ])
        #expect(turns.map(\.asked) == ["one", "two,\nin parts", "four"])
        #expect(turns.map(\.answered) == ["first answer", "second answer", "fourth answer"])
    }

    @available(macOS 26, *)
    @Test func theTokenGuessIsOnTheHighSide() {
        // What `SystemLanguageModel.tokenCount(for:)` said for each text on macOS 27.3.
        let measured: [(String, Int)] = [
            (String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 40), 402),
            (String(repeating: "Съешь же ещё этих мягких французских булок, да выпей чаю. ", count: 40), 722),
            (String(repeating: "1234567890 ", count: 60), 661),
            (String(repeating: "🙂🚀✨", count: 60), 181),
            (#"{"type":"object","properties":{"claim":{"type":"string"},"denied":{"type":"boolean"}},"required":["claim","denied"],"additionalProperties":false}"#, 36),
            ("Local time: Thursday 24 December 2026, 15:04 (Europe/Helsinki, UTC+2)\nMusic is playing.\nClaude Code in tishka: waiting for you, "
                + "last: wants to run: rm -rf build now (29 min ago)\nCodex in api: working, last: running the tests (just now)", 83),
        ]
        for (text, tokens) in measured {
            let guess = AppleOnDevice.cost(text)
            #expect(guess >= tokens && guess < tokens * 4, "\(text.prefix(20)): \(guess) for \(tokens)")
        }
        #expect(AppleOnDevice.cost("") == 1)
    }

    @available(macOS 26, *)
    @Test func aFrameworkErrorIsKnownByItsCaseName() {
        enum Stand: Error { case contextSizeExceeded(String), refusal(Int, String), plain }
        #expect(AppleOnDevice.trouble(Stand.contextSizeExceeded("the prompt")) == "contextSizeExceeded")
        #expect(AppleOnDevice.trouble(Stand.refusal(1, "the prompt")) == "refusal")
        // Never the payload: only a name can reach the log.
        #expect(AppleOnDevice.trouble(Stand.plain).hasSuffix("Stand"))
        #expect(AppleOnDevice.trouble(CancellationError()).hasSuffix("CancellationError"))
    }

    #if compiler(>=6.2)   // a test in a process of its own needs Swift 6.2
    /// The language is one global (`L10n.language`): switched here, it would change under every other test.
    @available(macOS 26, *)
    @Test func everyTroubleHasItsSentenceInRussian() async {
        await #expect(processExitsWith: .success) {
            L10n.language = .ru
            #expect(AppleOnDevice.problem(.deviceNotEligible) == "Этот Mac не может запустить встроенную модель Apple.")
            #expect(AppleOnDevice.problem(.appleIntelligenceNotEnabled)
                == "Apple Intelligence выключен. Его включают в Системных настройках, но русского языка он пока не знает.")
            let getsReady = "Модель на этом Mac ещё готовится. Попробуйте чуть позже."
            #expect(AppleOnDevice.problem(.modelNotReady) == getsReady)

            // The same trouble has one name on macOS 26 and another on macOS 27.
            let expected: [(names: [String], kind: LLMError.Kind, sentence: String)] = [
                (["exceededContextWindowSize", "contextSizeExceeded"], .tooLong, "Для модели на этом Mac это слишком много за один раз."),
                (["unsupportedLanguageOrLocale"], .unsupported, "Модель на этом Mac пока не говорит на этом языке."),
                (["assetsUnavailable"], .unreachable, getsReady),
                (["rateLimited", "concurrentRequests", "timeout"], .rateLimited, "Модель на этом Mac занята. Попробуйте чуть позже."),
                (["Foundation.CocoaError"], .other, "В модели на этом Mac что-то пошло не так."),
            ]
            for (names, kind, sentence) in expected {
                let error = LLMError(kind: kind, provider: .apple, message: sentence)
                for name in names { #expect(AppleOnDevice.failure(name) == error, "\(name)") }
            }

            let picture = LLMRequest(messages: [.user([.text("Что это?"), .jpeg(Data([0xFF, 0xD8]))])])
            let onlyText = LLMError(kind: .unsupported, provider: .apple,
                                    message: "Модель на этом Mac понимает только текст: без картинок и инструментов.")
            await #expect(throws: onlyText) { try await AppleOnDevice().complete(picture) }
        }
    }
    #endif

    @available(macOS 26, *)
    @Test(.enabled(if: live)) func answersAQuestionAndStreamsIt() async throws {
        let model = AppleOnDevice()
        try #require(await model.capabilities().problem == nil, "Apple Intelligence is not ready on this Mac")
        let heard = Pieces()
        let reply = try await model.complete(LLMRequest(system: "Answer in two or three sentences.",
                                                        messages: [.user("Why is a clear daytime sky blue?")], maxTokens: 300)) { heard.take($0) }
        #expect(reply.stop == .end)
        #expect(reply.turn.provider == .apple && reply.turn.toolCalls.isEmpty)
        #expect(reply.text.lowercased().contains("blue"))
        #expect(heard.all.joined() == reply.text)
        #expect(heard.all.count > 1, "the reply should arrive in pieces, not \(heard.all.count)")
    }

    @available(macOS 26, *)
    @Test(.enabled(if: live)) func remembersEarlierTurnsAndTrimsAHistoryThatDoesNotFit() async throws {
        let model = AppleOnDevice()
        try #require(await model.capabilities().problem == nil, "Apple Intelligence is not ready on this Mac")
        let near = try await model.complete(LLMRequest(messages: [
            .user("My cat is called Biscuit."), .assistant("That is a lovely name."), .user("What is my cat called? Answer with the name only."),
        ], maxTokens: 100))
        #expect(near.text.contains("Biscuit"))

        // Far more than the context holds: the oldest turns are left out and the question is still answered.
        let filler = String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 40)
        var messages: [LLMMessage] = []
        for turn in 1...40 { messages += [.user("Note \(turn): \(filler)"), .assistant("Noted \(turn).")] }
        messages += [.user("My cat is called Biscuit."), .assistant("That is a lovely name."), .user("What is my cat called? Answer with the name only.")]
        let far = try await model.complete(LLMRequest(system: "You are a helpful assistant.", messages: messages, maxTokens: 100))
        #expect(far.text.contains("Biscuit"))
    }

    @available(macOS 26, *)
    @Test(.enabled(if: live)) func halvesTheHistoryWhenTheGuessWasTooKind() async throws {
        let model = AppleOnDevice()
        try #require(await model.capabilities().problem == nil, "Apple Intelligence is not ready on this Mac")
        // Chinese runs at about a token a character, three times the guess: what the guess keeps
        // is twice the window, the model says so, and the newer half is tried until it fits.
        let filler = String(repeating: "敏捷的棕色狐狸跳过了懒狗。", count: 40)
        var messages: [LLMMessage] = []
        for turn in 1...40 { messages += [.user("笔记 \(turn): \(filler)"), .assistant("已记录 \(turn)。")] }
        messages += [.user("My cat is called Biscuit."), .assistant("That is a lovely name."), .user("What is my cat called? Answer with the name only.")]
        let reply = try await model.complete(LLMRequest(system: "You are a helpful assistant.", messages: messages, maxTokens: 100))
        #expect(reply.text.contains("Biscuit"))
    }

    @available(macOS 26, *)
    @Test(.enabled(if: live)) func refusesWhatItCannotRead() async throws {
        let model = AppleOnDevice()
        try #require(await model.capabilities().problem == nil, "Apple Intelligence is not ready on this Mac")
        await #expect(throws: LLMError.self) {
            _ = try await model.complete(LLMRequest(messages: [.user([.text("What is this?"), .jpeg(Data([0xFF, 0xD8]))])]))
        }
        await #expect(throws: CancellationError.self) {
            let asking = Task { try await model.complete(LLMRequest(messages: [.user("Write a long story about a fox.")], maxTokens: 800)) }
            try await Task.sleep(nanoseconds: 300_000_000)
            asking.cancel()
            _ = try await asking.value
        }
    }

    /// The whole chat on the real model: router, persona, the "right now" note, streaming to the island.
    @available(macOS 26, *)
    @MainActor @Test(.enabled(if: live)) func theChatAnswersWithTheModelOnThisMac() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-kit-chat-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = SettingsStore(file: nil)
        settings.update { $0.provider = "apple" }
        let router = LLMRouter(settings: settings, keys: KeyStore(file: folder.appendingPathComponent(".env")), onDevice: OnDeviceModel.client())
        try #require(await router.capabilities().problem == nil, "Apple Intelligence is not ready on this Mac")
        let brain = Brain(llm: router, island: Island())
        brain.soulFile = folder.appendingPathComponent("soul.md")
        brain.meFile = folder.appendingPathComponent("me.md")

        let heard = Pieces()
        var ends = 0
        func ask(_ words: String) async -> String {
            let before = ends, said = heard.all.count
            brain.send(words, onText: { heard.take($0) }, onEnd: { ends += 1 })
            for _ in 0..<600 where ends == before { try? await Task.sleep(nanoseconds: 100_000_000) }
            return heard.all.dropFirst(said).joined()
        }
        #expect(await ask("What colour is a clear daytime sky? One short sentence.").lowercased().contains("blue"))
        // He follows the user into Russian (the colour itself comes out as синий as often as голубой).
        #expect(await ask("А теперь по-русски: какого цвета ясное небо днём?").contains { ("а"..."я").contains($0) })
        #expect(ends == 2 && !brain.isBusy)
    }
    #endif
}

private final class Pieces: @unchecked Sendable {
    private let lock = NSLock()
    private var pieces: [String] = []
    var all: [String] { lock.withLock { pieces } }
    func take(_ piece: String) { lock.withLock { pieces.append(piece) } }
}
