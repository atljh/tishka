import Foundation

/// A regular expression that can sit in a `static let`: compiled once, safe from any thread.
struct HandsPattern: @unchecked Sendable {   // NSRegularExpression is immutable
    private let regex: NSRegularExpression

    /// Patterns are literals of this module, so one that does not compile is a programming error
    /// that the first test touching it reports.
    init(_ pattern: String) {
        do { regex = try NSRegularExpression(pattern: pattern, options: .caseInsensitive) }
        catch { preconditionFailure("bad pattern \(pattern): \(error)") }
    }

    func matches(_ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// The capture groups of the first match (index 0 is the whole match); nil when nothing matches.
    func groups(_ text: String) -> [String?]? {
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }

    /// Every place it matches.
    func ranges(in text: String) -> [Range<String.Index>] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
    }

    /// Capture group `n` of the first match (0 is the whole match); nil when nothing matches or the group took no part.
    func group(_ n: Int, in text: String) -> String? {
        groups(text).flatMap { $0.indices.contains(n) ? $0[n] : nil }
    }
}

extension String {
    /// At most `limit` code points, ending in "…" when cut. No character is split, however many marks it carries.
    func clipped(_ limit: Int) -> String {
        guard unicodeScalars.count > limit else { return self }
        var room = limit - 1
        return prefix { character in
            room -= character.unicodeScalars.count
            return room >= 0
        } + "…"
    }

    /// One line: line breaks and runs of spaces become a single space.
    var oneLine: String {
        split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// A control's name inside one of his sentences. Curly quotes in it become straight ones, so that
    /// no name can close the quotation and go on in his voice.
    var named: String {
        let name = String(map { "“”„«»".contains($0) ? "\"" : $0 })
        return tr("“\(name)”", "«\(name)»")
    }

    /// With every character spelled out that shows nothing, breaks the line or turns the text around it,
    /// so that what the user reads is what is there, all of it. The joiners inside emoji stay.
    var visible: String {
        unicodeScalars.map { scalar in
            let hidden = scalar.properties.isDefaultIgnorableCodePoint
                || [.control, .format, .privateUse, .unassigned, .lineSeparator, .paragraphSeparator].contains(scalar.properties.generalCategory)
            return hidden && ![0x200C, 0x200D, 0xFE0F].contains(scalar.value) ? "\\u{\(String(scalar.value, radix: 16))}" : String(scalar)
        }.joined()
    }

    /// Whether the island can show all of it as a question. Spelling out never makes it shorter, so a whole document needs none.
    var fitsAQuestion: Bool { unicodeScalars.count <= HandsLimits.questionScalars && visible.unicodeScalars.count <= HandsLimits.questionScalars }

    /// As a double-quoted JSON string: quotes, backslashes and control characters escaped, the rest as is.
    var jsonQuoted: String { JSONValue.string(self).serialized() }
}
