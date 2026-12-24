import Foundation

/// A voice the system can speak with, reduced to what choosing one needs.
public struct VoiceOption: Sendable, Equatable {
    public var id: String
    /// "en-US", "ru-RU".
    public var language: String
    /// 1 compact, 2 enhanced, 3 premium.
    public var quality: Int
    /// Bells, Bad News and friends.
    public var novelty: Bool

    public init(id: String, language: String, quality: Int, novelty: Bool = false) {
        self.id = id; self.language = language; self.quality = quality; self.novelty = novelty
    }
}

/// Chooses the voice Tishka reads a language with.
public enum VoicePick {
    /// The voice to read `language` with: the user's own choice when it speaks that language,
    /// else the best enhanced or premium voice installed for it. nil: none stands out, so leave
    /// it to the system's default voice for the language (among compact voices that is the
    /// sensible one).
    public static func best(for language: String, among voices: [VoiceOption], chosen: String = "") -> String? {
        func code(_ id: String) -> Substring { id.lowercased().prefix { $0 != "-" && $0 != "_" } }
        let speaking = voices.filter { code($0.language) == code(language) }
        if let own = speaking.first(where: { $0.id == chosen }) { return own.id }
        return speaking.filter { $0.quality > 1 && !$0.novelty }
            .max { ($0.quality, $0.language.lowercased() == language.lowercased() ? 1 : 0)
                 < ($1.quality, $1.language.lowercased() == language.lowercased() ? 1 : 0) }?.id
    }
}
