import Foundation

/// Tells a transcript worth acting on from what a recogniser writes for a room with nobody talking.
public enum NoiseFilter {
    /// The sounds people make while they think: as a whole utterance they are never a question
    /// and never worth typing.
    static let fillers: Set<String> = ["um", "uh", "er", "erm", "hm", "hmm", "mm", "ah", "oh", "э", "ээ", "эм", "хм", "мм", "а", "ну"]

    /// Things said in passing, often to somebody else in the room (and what speech models tend
    /// to write for silence). Hands-free, which hears everything, lets them go by; said on
    /// purpose, in a question or a dictation, they are the user's own words.
    static let asides: Set<String> = ["thank you", "thanks", "thanks for watching", "you", "bye", "спасибо", "пока"]

    /// True when there is no letter or digit of any script outside brackets, or when all of it
    /// is a filler. "[BLANK_AUDIO]", "(music)" and "Hmm." are noise; "Привет" and "你好" are not.
    /// - Parameter overheard: the utterance came from hands-free listening, where a passing
    ///   "thank you" or "bye" is noise too.
    public static func isNoise(_ text: String, overheard: Bool = false) -> Bool {
        let said = words(text)
        let whole = said.joined(separator: " ")
        return said.isEmpty || fillers.contains(whole) || (overheard && asides.contains(whole))
    }

    /// The words of an utterance: lower-cased runs of letters and digits, sound tags like
    /// "[music]" and "(laughs)" removed, apostrophes dropped ("don't" is one word, "dont").
    static func words(_ text: String) -> [String] {
        withoutBracketed(text).lowercased()
            .filter { !"'’ʼ".contains($0) }
            .split { !($0.isLetter || $0.isNumber) }
            .map(String.init)
    }

    /// Replaces every "[…]" and "(…)" span with a space. A bracket that never closes stays.
    private static func withoutBracketed(_ text: String) -> String {
        var out = ""
        var rest = Substring(text)
        while let open = rest.firstIndex(where: { $0 == "[" || $0 == "(" }) {
            let closer: Character = rest[open] == "[" ? "]" : ")"
            out.append(contentsOf: rest[..<open])
            let inside = rest[rest.index(after: open)...]
            if let close = inside.firstIndex(of: closer) {
                out += " "
                rest = inside[inside.index(after: close)...]
            } else {
                out.append(rest[open])
                rest = inside
            }
        }
        out.append(contentsOf: rest)
        return out
    }
}
