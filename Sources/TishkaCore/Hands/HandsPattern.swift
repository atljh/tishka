import Foundation

/// A regular expression that can sit in a `static let`: compiled once, safe from any thread.
struct HandsPattern: @unchecked Sendable {   // NSRegularExpression is immutable
    private let regex: NSRegularExpression

    /// Patterns are literals of this module, so one that does not compile is a programming error
    /// that the first test touching it reports.
    init(_ pattern: String, caseInsensitive: Bool = true) {
        do { regex = try NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) }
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

    /// Capture group `n` of the first match (0 is the whole match); nil when nothing matches or the group took no part.
    func group(_ n: Int, in text: String) -> String? {
        groups(text).flatMap { $0.indices.contains(n) ? $0[n] : nil }
    }

    /// Every match, in order.
    func all(_ text: String) -> [String] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }
}

extension String {
    /// At most `limit` characters, ending in "…" when cut. Counts `Character`s, so nothing is split.
    func clipped(_ limit: Int) -> String {
        count > limit ? String(prefix(max(0, limit - 1))) + "…" : self
    }

    /// One line: line breaks and runs of spaces become a single space.
    var oneLine: String {
        split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// As a double-quoted JSON string: quotes, backslashes and control characters escaped, the rest as is.
    var jsonQuoted: String { JSONValue.string(self).serialized() }
}
