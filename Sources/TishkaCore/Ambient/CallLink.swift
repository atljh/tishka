import Foundation

/// The link that joins a call, found in a calendar event. Only https, and only on hosts that are
/// call services: a calendar invitation can come from anyone, so nothing else is ever offered to open.
public enum CallLink {
    static let hosts = [
        "zoom.us", "zoom.com", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com",
        "whereby.com", "around.co", "facetime.apple.com", "meet.jit.si", "telemost.yandex.ru",
        "salutejazz.ru", "ktalk.ru", "dion.vc",
    ]

    /// The first call link in `texts`, searched in the order given (an event's URL, its location, its notes).
    public static func find(in texts: String?...) -> String? {
        // The host must follow "https://" directly (any number of subdomains), and a path must follow the host.
        let names = hosts.map { $0.replacingOccurrences(of: ".", with: "\\.") }.joined(separator: "|")
        guard let pattern = try? Regex("https://(?:[\\w-]+\\.)*(?:\(names))/[^\\s\"'<>]*").ignoresCase() else { return nil }
        for case let text? in texts {
            guard let match = text.firstMatch(of: pattern) else { continue }
            // Punctuation of the sentence around the link is not part of it.
            var link = text[match.range]
            while let last = link.last, ".,;:!?)]}".contains(last) { link.removeLast() }
            // A letter that only looks like, or folds to, one of a host's letters is not that host.
            guard link.dropFirst("https://".count).prefix(while: { $0 != "/" }).allSatisfy(\.isASCII) else { continue }
            return String(link)
        }
        return nil
    }

    /// `text` is exactly one call link, nothing more: what may be opened from a meeting's tile.
    public static func isCallLink(_ text: String) -> Bool { find(in: text) == text }
}
