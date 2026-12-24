import AVFoundation
import NaturalLanguage
import TishkaCore

/// Tishka's voice: the system synthesiser, one sentence after another, in the language of what
/// he is saying.
@MainActor final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    /// A little above the voice's own pitch: small and friendly.
    static let pitch: Float = 1.12

    /// Sound is coming out: from the first word of what is queued to the last.
    private(set) var speaking = false {
        didSet { if speaking != oldValue { onSpeaking?(speaking) } }
    }
    var onSpeaking: ((Bool) -> Void)?
    /// Everything given to `say` has been said to the end. Not called after `stop`.
    var onEnd: (() -> Void)?

    // Made at the first sentence: an app that never talks never starts the synthesiser.
    private var synthesizer: AVSpeechSynthesizer?
    private var queued: [AVSpeechUtterance] = []
    /// What has been said since he last fell silent: a short sentence is in the language of its reply.
    private var said = ""
    // ponytail: read once; a voice installed while Tishka runs is found after a relaunch.
    // Follow AVSpeechSynthesizer.availableVoicesDidChangeNotification if that matters.
    private var installed: [VoiceOption]?
    private var loading = false
    private var voices: [String: AVSpeechSynthesisVoice] = [:]

    /// Read the list of installed voices, off the main actor (it takes about a tenth of a second).
    /// Worth calling when a reply is on its way; until it is there, the system's own choice speaks.
    func prepare() {
        guard installed == nil, !loading else { return }
        loading = true
        Task.detached(priority: .utility) { [weak self] in
            let installed = AVSpeechSynthesisVoice.speechVoices().map {
                VoiceOption(id: $0.identifier, language: $0.language, quality: $0.quality.rawValue, novelty: $0.voiceTraits.contains(.isNoveltyVoice))
            }
            await MainActor.run { [weak self] in
                self?.installed = installed
                self?.loading = false
            }
        }
    }

    /// Say `sentence` after whatever is already queued.
    /// - Parameters:
    ///   - chosen: `Settings.voice`, a voice identifier, or "" for the best one installed.
    ///   - fallback: the language to assume when the text does not give its own away.
    func say(_ sentence: String, chosen: String, fallback: String) {
        said = String((said + " " + sentence).suffix(400))
        let language = Self.language(of: said) ?? fallback
        let utterance = AVSpeechUtterance(string: sentence)
        utterance.voice = voice(for: language, chosen: chosen)
        utterance.pitchMultiplier = Self.pitch
        let synthesizer = self.synthesizer ?? AVSpeechSynthesizer()
        if self.synthesizer == nil {
            synthesizer.delegate = self
            self.synthesizer = synthesizer
        }
        queued.append(utterance)
        synthesizer.speak(utterance)
    }

    /// Fall silent at once; what was queued is forgotten.
    func stop() {
        queued = []
        said = ""
        speaking = false
        synthesizer?.stopSpeaking(at: .immediate)
    }

    /// The language a text is written in, as a code ("ru", "en"); nil when it cannot be told.
    static func language(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        // The user's languages and the two he speaks himself are by far the likeliest: "OK." is English here, not Catalan,
        // and a short Russian sentence is not Kazakh (macOS 26 takes it for that, left alone).
        let likely = Locale.preferredLanguages.compactMap { Locale.Language(identifier: $0).languageCode?.identifier } + ["en", "ru"]
        recognizer.languageHints = Dictionary(likely.map { (NLLanguage($0), 1.0 / Double(likely.count)) }, uniquingKeysWith: +)
        recognizer.processString(text)
        return recognizer.dominantLanguage.flatMap { $0 == .undetermined ? nil : $0.rawValue }
    }

    /// The user's own voice if it speaks this language, else the best one installed for it, else
    /// whatever the system reads that language with.
    private func voice(for language: String, chosen: String) -> AVSpeechSynthesisVoice? {
        let key = language + "|" + chosen
        if let known = voices[key] { return known }
        let picked = installed.flatMap { VoicePick.best(for: language, among: $0, chosen: chosen) }.flatMap(AVSpeechSynthesisVoice.init(identifier:))
        let voice = picked ?? AVSpeechSynthesisVoice(language: language)
        if installed != nil { voices[key] = voice }   // a choice made without the list is not kept
        return voice
    }

    private func changed(_ utterance: AVSpeechUtterance, began: Bool) {
        guard let index = queued.firstIndex(where: { $0 === utterance }) else { return }   // stopped: that was said already
        if began {
            speaking = true
            return
        }
        queued.remove(at: index)
        guard queued.isEmpty else { return }
        said = ""
        speaking = false
        onEnd?()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        hop(utterance, began: true)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        hop(utterance, began: false)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        hop(utterance, began: false)
    }

    /// The utterance itself travels to the main actor, alive: an address could belong to a newer one by then.
    private nonisolated func hop(_ utterance: AVSpeechUtterance, began: Bool) {
        let held = Loose(utterance)
        DispatchQueue.main.async { MainActor.assumeIsolated { self.changed(held.value, began: began) } }
    }
}
