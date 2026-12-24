import Foundation

/// Cuts a reply into pieces to read out loud while it is still arriving, so he starts talking
/// before the reply is complete.
public struct SentenceSplitter: Sendable {
    private var pending = ""

    public init() {}

    /// Add text as it streams in. Returns everything up to the last finished sentence, or nil
    /// while there is none. A full stop counts only before a space, so "3.5" is never cut in two.
    // ponytail: abbreviations ("e.g. this") still end a piece, which costs a pause in his speech,
    // not a word. NLTokenizer in the shell is the upgrade if that is ever heard.
    public mutating func feed(_ text: String) -> String? {
        pending += text
        var cut: String.Index?
        var index = pending.startIndex
        while index < pending.endIndex {
            let next = pending.index(after: index)
            let character = pending[index]
            if "。！？\n".contains(character) || (".!?…".contains(character) && next < pending.endIndex && pending[next].isWhitespace) {
                cut = next
            }
            index = next
        }
        guard let cut else { return nil }
        let piece = pending[..<cut].trimmingCharacters(in: .whitespacesAndNewlines)
        pending = String(pending[cut...])
        return piece.isEmpty ? nil : piece
    }

    /// The reply is over: whatever is left.
    public mutating func flush() -> String? {
        let piece = pending.trimmingCharacters(in: .whitespacesAndNewlines)
        pending = ""
        return piece.isEmpty ? nil : piece
    }
}
