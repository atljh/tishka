import Foundation

extension Island {
    /// How the island treats words that came from outside, and the few facts it derives from them.
    public enum Text {
        /// The longest a line, a title, a question and a line's grey suffix may be, in Characters.
        /// Events are trusted to be redacted, not to be short.
        static let line = 80, title = 60, question = 240, meta = 40
        /// The most that Allow can be asked for, in code points: a letter may carry any number of marks, and the card has
        /// to show all of it with its buttons in sight.
        static let confirm = 500

        /// `text` without the white space around it, cut to `limit` Characters (the last one an
        /// ellipsis then). nil if nothing is left. One Character can be megabytes of combining
        /// marks: eight scalars for each is more than any writing needs, and all there is.
        static func clamp(_ text: String?, _ limit: Int) -> String? {
            guard let text else { return nil }
            var body = text.drop(while: \.isWhitespace)
            while body.last?.isWhitespace == true { body = body.dropLast() }
            guard !body.isEmpty else { return nil }
            let head = Substring(body.unicodeScalars.prefix(limit * 8)).prefix(limit)
            guard head.endIndex != body.endIndex else { return String(body) }
            var kept = head.dropLast()
            while kept.last?.isWhitespace == true { kept = kept.dropLast() }
            return String(kept) + "…"
        }

        /// The last of a text that grows at its end. Its beginning moves on by `step` Characters at a time and not with every
        /// word, or its lines would break anew each time.
        static func tail(_ text: String, step: Int = 300) -> String {
            let body = text.trimmingCharacters(in: .whitespacesAndNewlines), count = body.count
            guard count > 2 * step else { return body }
            let rest = body.dropFirst((count - step) / step * step)
            return "…" + (rest.firstIndex(where: \.isWhitespace).map { rest[$0...].dropFirst() } ?? rest)
        }

        /// A project's colour, 0…360: the same in every session of that project
        /// (docs/DESIGN.md, "Tokens": `hash * 31 + unit` over the UTF-16 units, then the golden angle).
        public static func hue(_ key: String) -> Double {
            var hash: UInt32 = 0
            for unit in key.utf16 { hash = hash &* 31 &+ UInt32(unit) }
            return (Double(hash) * 137.5).truncatingRemainder(dividingBy: 360)
        }

        /// The link, if it is one the island may hand to the shell: http or https, with a host.
        static func webLink(_ text: String?) -> String? {
            guard let text, text.utf8.count <= 2048, let parts = URLComponents(string: text),
                  let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  parts.host?.isEmpty == false else { return nil }
            return text
        }

        static func tint(_ mood: Mood) -> Tint {
            switch mood {
            case .idle, .sleep: .neutral
            case .working: .working
            case .listening: .listening
            case .done: .done
            case .needsYou: .attention
            case .failed: .failed
            case .dance: .accent
            }
        }

        /// The glyph a message gets from its mood: only the end of a turn and a dance have a line to say.
        static func icon(_ mood: Mood?) -> LineIcon {
            switch mood {
            case .done: .check
            case .failed: .xmark
            case .dance: .note
            default: .dot
            }
        }
    }
}
