import AVFoundation
import Foundation
import Speech
import Testing
@testable import TishkaCore
@testable import TishkaKit

/// The guards, and the parts of the shell that are plain logic. No microphone is opened, no
/// recogniser is run, nothing is played and no permission is asked for.
@MainActor @Suite struct VoiceTests {
    /// Takes a message, and is told by the test what to answer.
    final class Chat: ChatPort {
        var sent: [String] = []
        var isBusy = false
        private var onText: (@MainActor (String) -> Void)?
        private var onEnd: (@MainActor () -> Void)?
        func send(_ text: String, onText: (@MainActor (String) -> Void)?, onEnd: (@MainActor () -> Void)?) {
            sent.append(text)
            isBusy = true
            self.onText = onText
            self.onEnd = onEnd
        }
        func interject(_ text: String) -> Bool { false }
        func cancel() {}
        func reply(_ text: String) { onText?(text) }
        func end() {
            isBusy = false
            onEnd?()
        }
    }

    struct NoModel: LLMClient {
        func capabilities() async -> LLMCapabilities { LLMCapabilities(provider: .claude, images: false, tools: false) }
        func complete(_ request: LLMRequest, onText: (@Sendable (String) -> Void)?) async throws -> LLMReply {
            throw LLMError(kind: .noKey, provider: .claude, message: "no model in tests")
        }
    }

    /// The test runner is a bare binary: it has no usage strings, so it may never touch the
    /// microphone or the recogniser, whatever was granted to the terminal it runs in.
    private var bare: Bool {
        Bundle.main.object(forInfoDictionaryKey: VoiceAccess.microphoneUsage) == nil
            && Bundle.main.object(forInfoDictionaryKey: VoiceAccess.speechUsage) == nil
    }

    @Test func aBareBinaryIsToldApartBeforeAnythingIsTouched() async {
        guard bare else { return }
        #expect(VoiceAccess.microphone() == .needsAppBundle)
        #expect(VoiceAccess.speech() == .needsAppBundle)
        // Opening the microphone gives the reason and opens nothing.
        #expect(await AudioCapture().open() == .needsAppBundle)
    }

    @Test func withoutAccessNothingStartsAndNothingCrashes() async {
        guard bare else { return }
        let chat = Chat()
        let voice = Voice(island: Island(), settings: SettingsStore(file: nil), chat: chat, llm: NoModel())
        #expect(!voice.handsFree)
        #expect(!voice.speaking)
        voice.toggleHandsFree()   // refused: the island is told why
        #expect(!voice.handsFree)
        voice.talk()
        voice.cancel()
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(!voice.handsFree)
        #expect(chat.sent.isEmpty)
    }

    @Test func theLanguageIsTheUsersChoiceOrTheSystems() {
        #expect(Transcriber.language("ru-RU") == "ru-RU")
        #expect(Transcriber.language("system") == (Locale.preferredLanguages.first ?? "en-US"))
        #expect(Transcriber.language("") == Transcriber.language("system"))
    }

    @Test func onlyASaneVocabularyReachesTheRecogniser() {
        #expect(Transcriber.terms([" Tishka ", "", "  ", "SwiftPM"]) == ["Tishka", "SwiftPM"])
        let terms = Transcriber.terms(Array(repeating: String(repeating: "x", count: 500), count: 1000))
        #expect(terms.count == 200)
        #expect(terms.allSatisfy { $0.count == 80 } == true)
    }

    @Test func theRecogniserGetsTheNearestLocaleItKnows() {
        let known = ["en-US", "en-GB", "en-AU", "ru-RU", "uk-UA", "zh-CN", "zh-TW", "pt-BR", "pt-PT", "de-DE"]
        #expect(Recognition.recognizerLocale(for: "ru-RU", among: known) == "ru-RU")
        #expect(Recognition.recognizerLocale(for: "ru", among: known) == "ru-RU")
        #expect(Recognition.recognizerLocale(for: "ru-UA", among: known) == "ru-RU")     // Russian as spoken in Ukraine: still Russian
        #expect(Recognition.recognizerLocale(for: "en-GB", among: known) == "en-GB")
        #expect(Recognition.recognizerLocale(for: "en", among: known) == "en-US")
        #expect(Recognition.recognizerLocale(for: "en-IE", among: known) == "en-US")
        #expect(Recognition.recognizerLocale(for: "pt", among: known) == "pt-BR")
        #expect(Recognition.recognizerLocale(for: "zh-Hans-CN", among: known) == "zh-CN")
        #expect(Recognition.recognizerLocale(for: "de_DE", among: known) == "de-DE")
        #expect(Recognition.recognizerLocale(for: "ja-JP", among: known) == nil)
        #expect(Recognition.recognizerLocale(for: "", among: known) == nil)
    }

    @Test func aReplyIsReadInItsOwnLanguage() {
        #expect(Speaker.language(of: "Готово, файл сохранён на рабочем столе.") == "ru")
        #expect(Speaker.language(of: "Done, the file is saved on your desktop.") == "en")
        #expect(Speaker.language(of: "") == nil)
    }
}
