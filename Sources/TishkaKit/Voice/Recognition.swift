import AVFoundation
import Speech
import TishkaCore

/// The recognisers. Everything here runs off the main actor and reads frames from a stream
/// until it ends.
///
/// In order: `SpeechTranscriber` (macOS 26, the languages it knows), `DictationTranscriber`
/// (macOS 26, the rest of the system's dictation languages, Russian among them), and
/// `SFSpeechRecognizer` kept to the device (before macOS 26, or when neither has the language).
enum Recognition {
    typealias Partial = @MainActor @Sendable (String) -> Void

    static func run(_ frames: AsyncStream<[Float]>, language: String, vocabulary: [String], onPartial: Partial?) async -> Result<String, VoiceProblem> {
        if #available(macOS 26.0, *) {
            let locale = Locale(identifier: language)
            if SpeechTranscriber.isAvailable, let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
                let module = SpeechTranscriber(locale: supported, transcriptionOptions: [], reportingOptions: onPartial == nil ? [] : [.volatileResults, .fastResults],
                                               attributeOptions: [])
                if let result = await analyze(frames, with: module, text: { $0.text }, language: language, vocabulary: vocabulary, onPartial: onPartial) {
                    return result
                }
            }
            if let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
                let module = DictationTranscriber(locale: supported, contentHints: [], transcriptionOptions: [.punctuation],
                                                  reportingOptions: onPartial == nil ? [] : [.volatileResults], attributeOptions: [])
                if let result = await analyze(frames, with: module, text: { $0.text }, language: language, vocabulary: vocabulary, onPartial: onPartial) {
                    return result
                }
            }
        }
        return await recognize(frames, language: language, vocabulary: vocabulary, onPartial: onPartial)
    }

    // MARK: - SpeechAnalyzer (macOS 26)

    /// nil: this module's model cannot be had on this Mac, and no frame was read. Try the next one.
    @available(macOS 26.0, *)
    private static func analyze<Module: SpeechModule>(
        _ frames: AsyncStream<[Float]>, with module: Module, text: @escaping @Sendable (Module.Result) -> AttributedString,
        language: String, vocabulary: [String], onPartial: Partial?
    ) async -> Result<String, VoiceProblem>? {
        // The model may be on the Mac already and only need setting aside for this app (instant),
        // or need fetching from Apple (minutes). Wait a little; a fetch carries on without us.
        let fetch = Task { () -> Bool in
            do {
                try await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall()
                return true
            } catch {
                return false
            }
        }
        switch await withLimit(3, { await fetch.value }) {
        case true?: break
        case false?: return nil
        case nil: return .failure(.languagePreparing(language))
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]),
              let resampler = Resampler(from: Resampler.speech, to: format) else {
            Log.error("voice: the recogniser offers no audio format")
            return .failure(.failed)
        }

        let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .userInitiated, modelRetention: .lingering))
        // Results come as the audio is read: a passage first as a guess that may still change,
        // then once for good.
        let reading = Task { () throws -> String in
            var settled = ""
            for try await result in module.results {
                let passage = String(text(result).characters)
                if result.isFinal { settled += passage }
                await onPartial?(result.isFinal ? settled : settled + passage)
            }
            return settled
        }
        do {
            if !vocabulary.isEmpty {
                let context = AnalysisContext()
                context.contextualStrings[.general] = vocabulary
                try await analyzer.setContext(context)
            }
            let audio = frames.compactMap { frame in Resampler.buffer(frame).flatMap(resampler.convert).map { AnalyzerInput(buffer: $0) } }
            guard let end = try await analyzer.analyzeSequence(audio), !Task.isCancelled else {   // not one frame, or not wanted any more
                reading.cancel()
                await analyzer.cancelAndFinishNow()
                return .success("")
            }
            try await analyzer.finalizeAndFinish(through: end)
            return .success(try await reading.value)
        } catch {
            reading.cancel()
            await analyzer.cancelAndFinishNow()
            if Task.isCancelled { return .success("") }
            Log.error("voice: the recogniser failed")
            return .failure(.failed)
        }
    }

    // MARK: - SFSpeechRecognizer

    private enum Heard: Sendable {
        /// The text of the current stretch of speech. `settled`: it will not change, and the next one starts empty.
        case text(String, settled: Bool, last: Bool)
        case stopped(noSpeech: Bool)
    }

    private static func recognize(_ frames: AsyncStream<[Float]>, language: String, vocabulary: [String], onPartial: Partial?) async -> Result<String, VoiceProblem> {
        // Only a recogniser that works on the device will do: the server is never an option.
        guard let locale = recognizerLocale(for: language, among: SFSpeechRecognizer.supportedLocales().map { $0.identifier(.bcp47) }),
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)),
              recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            return .failure(.languageUnavailable(language))
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.contextualStrings = vocabulary

        let (events, sink) = AsyncStream<Heard>.makeStream()
        let task = Loose(recognizer.recognitionTask(with: request) { result, error in
            if let result {
                sink.yield(.text(result.bestTranscription.formattedString, settled: result.speechRecognitionMetadata != nil, last: result.isFinal))
                if result.isFinal { sink.finish() }
            } else {
                // 1110: "no speech detected", which is an answer and not a failure.
                sink.yield(.stopped(noSpeech: (error as NSError?)?.code == 1110))
                sink.finish()
            }
        })
        let audio = Loose(request)
        let feeding = Task {
            for await frame in frames { if let buffer = Resampler.buffer(frame) { audio.value.append(buffer) } }
            audio.value.endAudio()
        }
        defer { feeding.cancel() }

        return await withTaskCancellationHandler {
            // After a pause the recogniser may start its text again from nothing: what it had is
            // kept here. Where it keeps everything itself, the new text simply contains the old.
            var settled = "", current = ""
            func whole() -> String { current.hasPrefix(settled) ? current : [settled, current].filter { !$0.isEmpty }.joined(separator: " ") }
            for await event in events {
                switch event {
                case .text(let text, let isSettled, let last):
                    current = text
                    if isSettled || last {
                        settled = whole()
                        current = ""
                    }
                    await onPartial?(whole())
                    if last { return .success(settled) }
                case .stopped(let noSpeech):
                    let text = whole()
                    if !text.isEmpty || noSpeech || Task.isCancelled { return .success(text) }
                    Log.error("voice: the recogniser failed")
                    return .failure(.failed)
                }
            }
            return .success(whole())
        } onCancel: {
            task.value.cancel()
        }
    }

    /// The recogniser's locale for a language setting: the same locale, else the same language
    /// in its home region ("ru" and "ru-UA" both get "ru-RU"), else any region of it.
    static func recognizerLocale(for language: String, among supported: [String]) -> String? {
        func parts(_ id: String) -> (language: String?, region: String?) {
            let language = Locale.Language(identifier: id)
            return (language.languageCode?.identifier, language.region?.identifier)
        }
        let wanted = parts(language)
        let home = Locale.Language(identifier: wanted.language ?? language).maximalIdentifier
        let same = supported.filter { parts($0).language == wanted.language }.sorted()
        return same.first { parts($0).region == wanted.region } ?? same.first { parts($0).region == parts(home).region } ?? same.first
    }
}
