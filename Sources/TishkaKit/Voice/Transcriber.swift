import Foundation
import TishkaCore

/// Turns recordings into text with Apple's speech recognition, on this Mac only: nothing is
/// ever sent to a server. It makes one session per recording.
@MainActor final class Transcriber {
    private let settings: SettingsStore

    init(settings: SettingsStore) { self.settings = settings }

    func session(onPartial: (@MainActor @Sendable (String) -> Void)?) -> any TranscriptSession {
        let value = settings.value, language = Self.language(value.voiceLanguage)
        return SpeechSession(language: language, vocabulary: Self.terms(value.vocabulary) + SpokenName.hints(in: language), onPartial: onPartial)
    }

    /// The settings file is edited by hand: only so many terms, of a sane length, reach the recogniser.
    static func terms(_ vocabulary: [String]) -> [String] {
        vocabulary.lazy.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)) }.filter { !$0.isEmpty }.prefix(200).map { $0 }
    }

    /// The language to listen in: the user's choice, else the first of the system's languages.
    static func language(_ setting: String) -> String {
        setting.isEmpty || setting == "system" ? Locale.preferredLanguages.first ?? "en-US" : setting
    }
}

/// One recording on its way to text. Frames queue up as they come; the recogniser, which may
/// still be loading its model, reads them at its own pace and has most of the text ready by the
/// time the recording ends.
@MainActor final class SpeechSession: TranscriptSession {
    /// Enough for a model to load and for the tail of a long dictation to be read. Past it the
    /// session is given up, so nothing ever waits on a recogniser that hangs.
    static let patience: TimeInterval = 20

    private let frames: AsyncStream<[Float]>.Continuation
    private let work: Task<Result<String, VoiceProblem>, Never>

    init(language: String, vocabulary: [String], onPartial: (@MainActor @Sendable (String) -> Void)?) {
        let (stream, frames) = AsyncStream<[Float]>.makeStream()
        self.frames = frames
        work = Task.detached(priority: .userInitiated) {
            await Recognition.run(stream, language: language, vocabulary: vocabulary, onPartial: onPartial)
        }
    }

    func feed(_ frame: [Float]) { frames.yield(frame) }

    func finish() async -> Result<String, VoiceProblem> {
        frames.finish()
        let work = self.work
        if let result = await withLimit(Self.patience, { await work.value }) { return result }
        work.cancel()
        Log.error("voice: the recogniser took too long")
        return .failure(.failed)
    }

    func cancel() {
        frames.finish()
        work.cancel()
    }
}
