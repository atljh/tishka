import Foundation

/// Text from outside this app (a song, a meeting's title) on its way to the island.
enum AmbientText {
    /// How much of a text is looked at, in code points: a title may arrive megabytes long, and
    /// this runs on the thread that received it.
    static let readLimit = 65_536
    /// Code points kept for every character allowed. A character may carry any number of
    /// combining marks, so a count of characters alone does not bound the size.
    static let scalarsPerCharacter = 4

    /// One safe line: line breaks and control characters become single spaces, characters that
    /// reorder the text around them are dropped, and the result is shortened. Never interpreted.
    /// The work and the size of the result are bounded, whatever comes in.
    static func clean(_ text: String, limit: Int = 80) -> String {
        var out = String.UnicodeScalarView()
        var gap = false, read = 0, kept = 0, more = false
        for scalar in text.unicodeScalars {
            guard read < readLimit, kept < scalarsPerCharacter * limit else {
                more = true
                break
            }
            read += 1
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator, .spaceSeparator:
                gap = true
            default:
                // Direction overrides and isolates: a title must not be able to rearrange the line it sits in.
                if (0x202A...0x202E).contains(scalar.value) || (0x2066...0x2069).contains(scalar.value) { continue }
                if gap, !out.isEmpty {
                    out.append(" ")
                    kept += 1
                }
                gap = false
                out.append(scalar)
                kept += 1
            }
        }
        return short(String(out), limit, cut: more)
    }

    /// At most `limit` characters, the last one an ellipsis when something was cut. Counted in
    /// `Character`s, what the reader sees, so an emoji or an accented letter is never split.
    /// - Parameter cut: `text` is already the start of something longer.
    static func short(_ text: String, _ limit: Int, cut: Bool = false) -> String {
        guard limit > 0, cut || text.count > limit else { return text }
        var head = text.prefix(limit - 1)
        // Cut by size before it was long enough to cut by length: its last character may be half of one.
        if cut, head.endIndex == text.endIndex { head = head.dropLast() }
        while head.last == " " { head.removeLast() }
        return head + "…"
    }
}
