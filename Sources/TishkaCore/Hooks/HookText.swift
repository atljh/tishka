import Foundation

/// Text from a hook payload, made fit to show: one line, nothing invisible, cut by `Character`.
/// Everything here is linear in its input, so a hostile payload costs time in proportion and no more.
enum HookText {
    /// Longest title the island takes.
    static let titleLimit = 60
    /// How much of a command or a prompt is looked at. What is shown is far shorter; the slack is for
    /// directories that get stripped and secrets that shrink to `***`.
    static let window = 2_000

    /// Whitespace runs become one space; control characters and the marks that reorder text on screen go.
    /// Stops after about `limit` characters, at a word's end: half a secret is still a secret, and what
    /// follows it may no longer be recognised as one.
    static func tidy(_ text: String, limit: Int = .max) -> String {
        var out = String.UnicodeScalarView()
        var count = 0, lastSpace: Int?, gap = false
        for scalar in text.unicodeScalars {
            if isSpace(scalar) { gap = true; continue }
            if isInvisible(scalar) { continue }
            if gap, count > 0 { out.append(" "); lastSpace = count; count += 1 }
            gap = false
            guard count < limit else { return String(String.UnicodeScalarView(out.prefix(lastSpace ?? count))) }
            out.append(scalar)
            count += 1
        }
        return String(out)
    }

    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII ? scalar == " " || (0x09...0x0D).contains(scalar.value) : scalar.properties.isWhitespace
    }

    /// Control characters, and the bidirectional marks that could make a command read as another one.
    private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.isASCII { return scalar.value < 0x20 || scalar.value == 0x7F }
        switch scalar.value {
        case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: return true
        default: return scalar.properties.generalCategory == .control
        }
    }

    /// The first `limit` characters, without the word the cut would split.
    static func head(_ text: String, _ limit: Int = window) -> String {
        guard let cut = text.index(text.startIndex, offsetBy: limit, limitedBy: text.endIndex), cut < text.endIndex else { return text }
        let kept = text[..<cut]
        guard let space = kept.lastIndex(where: \.isWhitespace) else { return String(kept) }
        return String(kept[..<space])
    }

    /// The first `limit` characters, fewer when they weigh more than four bytes each: one "character" may be a letter under a thousand accents.
    private static func cut(_ text: String, to limit: Int) -> Substring {
        var bytes = 0
        return text.prefix(limit).prefix {
            bytes += $0.utf8.count
            return bytes <= 4 * limit
        }
    }

    /// "abcdef…" when longer than `limit`.
    static func clip(_ text: String, to limit: Int) -> String {
        let kept = cut(text, to: limit)
        return kept.endIndex == text.endIndex ? text : kept + "…"
    }

    /// One line, masked.
    static func line(_ raw: String) -> String { redact(tidy(raw, limit: window)) }

    /// A name or a title: one line, masked, at most `titleLimit` characters, no ellipsis.
    static func short(_ raw: String) -> String { cut(line(raw), to: titleLimit).trimmingCharacters(in: .whitespaces) }

    /// What the user asked, for the session's tile: the prompt without its tagged blocks.
    static func title(prompt: String) -> String { short(stripTags(prompt)) }

    /// The last part of a path, for `/` and `\` alike. Empty for "/" and "".
    static func basename(_ path: String) -> String {
        guard let end = path.lastIndex(where: { !isSeparator($0) }) else { return "" }
        let trimmed = path[...end]
        let start = trimmed.lastIndex(where: isSeparator).map(trimmed.index(after:)) ?? trimmed.startIndex
        return String(trimmed[start...])
    }

    static func isSeparator(_ character: Character) -> Bool { character == "/" || character == "\\" }
}

// MARK: - Tagged blocks

extension HookText {
    /// Removes `<tag …>…</tag>` blocks with their content (system reminders, pasted text, slash-command
    /// wrappers), then any tag left standing alone.
    static func stripTags(_ text: String) -> String {
        guard text.utf8.contains(UInt8(ascii: "<")) else { return text }
        let bytes = dropStrayTags(dropBlocks(Array(text.utf8)))
        return String(decoding: bytes, as: UTF8.self)
    }

    private static let lt = UInt8(ascii: "<"), gt = UInt8(ascii: ">"), slash = UInt8(ascii: "/"), space = UInt8(ascii: " ")

    private static func isLetter(_ byte: UInt8) -> Bool { (byte | 0x20) >= UInt8(ascii: "a") && (byte | 0x20) <= UInt8(ascii: "z") }
    private static func isTagName(_ byte: UInt8) -> Bool {
        isLetter(byte) || (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")) || byte == UInt8(ascii: "_") || byte == UInt8(ascii: "-")
    }

    /// Positions asked about only ever move forward, so the whole scan stays linear.
    private struct Closer {
        let bytes: [UInt8]
        private var found = -1
        init(_ bytes: [UInt8]) { self.bytes = bytes }
        /// The first ">" at or after `index`.
        mutating func next(from index: Int) -> Int? {
            if found < index { found = bytes[index...].firstIndex(of: HookText.gt) ?? bytes.count }
            return found < bytes.count ? found : nil
        }
    }

    /// The tag name starting at `index` (lowercased) and where it ends, or nil when no name starts there.
    private static func tagName(_ bytes: [UInt8], at index: Int) -> (name: [UInt8], end: Int)? {
        guard index < bytes.count, isLetter(bytes[index]) else { return nil }
        var end = index
        while end < bytes.count, isTagName(bytes[end]) { end += 1 }
        return (bytes[index..<end].map { isLetter($0) ? $0 | 0x20 : $0 }, end)
    }

    private static func dropBlocks(_ bytes: [UInt8]) -> [UInt8] {
        // Every closing tag, by name, in order. "</name>" and "</name id=…>" both close (Claude Code
        // writes the second form around pasted text).
        var closers: [[UInt8]: [(start: Int, end: Int)]] = [:]
        var closer = Closer(bytes)
        var index = 0
        while index + 2 < bytes.count {
            defer { index += 1 }
            guard bytes[index] == lt, bytes[index + 1] == slash, let (name, after) = tagName(bytes, at: index + 2),
                  after < bytes.count, bytes[after] == gt || bytes[after] == space || bytes[after] == 0x09 || bytes[after] == 0x0A || bytes[after] == 0x0D,
                  let end = closer.next(from: after) else { continue }
            closers[name, default: []].append((index, end))
        }
        guard !closers.isEmpty else { return bytes }

        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var used: [[UInt8]: Int] = [:]      // per name: closers before this index are behind us
        var opener = Closer(bytes)
        index = 0
        while index < bytes.count {
            guard bytes[index] == lt, let (name, after) = tagName(bytes, at: index + 1), let list = closers[name] else {
                out.append(bytes[index]); index += 1; continue
            }
            guard let open = opener.next(from: after) else { break }     // no ">" left: nothing more is a tag
            var candidate = used[name] ?? 0
            while candidate < list.count, list[candidate].start <= open { candidate += 1 }
            used[name] = candidate
            if candidate < list.count {
                out.append(space)
                index = list[candidate].end + 1
            } else {
                out.append(bytes[index]); index += 1
            }
        }
        if index < bytes.count { out.append(contentsOf: bytes[index...]) }
        return out
    }

    private static func dropStrayTags(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var closer = Closer(bytes)
        var index = 0
        while index < bytes.count {
            guard bytes[index] == lt else { out.append(bytes[index]); index += 1; continue }
            guard let end = closer.next(from: index + 1) else { break }
            if end == index + 1 { out.append(bytes[index]); index += 1; continue }       // "<>" is not a tag
            out.append(space)
            index = end + 1
        }
        if index < bytes.count { out.append(contentsOf: bytes[index...]) }
        return out
    }
}
