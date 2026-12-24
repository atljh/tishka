import Foundation

/// API keys, looked up at the moment they are needed, in the one place where they were given to him: a dotenv-style
/// file (`~/.tishka/.env`). A key that a shell happens to export was meant for some other program: he does not take it.
///
/// The file is read anew every time (it is a few lines), so a key pasted while the app runs works on the next message
/// and a removed one is gone. A blank value counts as missing. Values are never logged.
public struct KeyStore: Sendable {
    /// The key file.
    public let file: URL

    public init(file: URL = Paths.keys) { self.file = file }

    /// The value of `name`, trimmed; nil when it is missing or blank.
    public func value(_ name: String) -> String? { KeyStore.present(fileValues()[name]) }

    /// The file as the user would write its path ("~/.tishka/.env"), for the sentences that point at it.
    var shownPath: String { Paths.shown(file.path) }

    private static func present(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private func fileValues() -> [String: String] {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return [:] }
        defer { try? handle.close() }
        // Anything larger than this is something else, and is left alone.
        let largest = 1 << 20
        guard let data = try? handle.read(upToCount: largest + 1), data.count <= largest else { return [:] }
        return KeyStore.parse(String(decoding: data, as: UTF8.self))
    }

    /// Reads `NAME=value` lines.
    ///
    /// One line, one variable: a value never continues on the next line, so a blank value cannot
    /// swallow the line after it. `#` starts a comment at the start of a line, or after white
    /// space in an unquoted value (`a#b` is a value). `export NAME=value` is accepted; values may
    /// sit in single, double or back quotes (`\n`, `\"` and `\\` are read inside double quotes);
    /// the last duplicate wins, but a blank one hides nothing; nothing is expanded; a byte-order
    /// mark is skipped.
    static func parse(_ text: String) -> [String: String] {
        var scalars = Substring(text).unicodeScalars
        if scalars.first == "\u{FEFF}" { scalars.removeFirst() }
        var found: [String: String] = [:]
        for raw in Substring(scalars).split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            if line.hasPrefix("export"), line.dropFirst(6).first?.isWhitespace == true {
                line = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            }
            guard let equals = line.firstIndex(of: "=") else { continue }
            let name = line[..<equals].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { continue }
            let typed = value(line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces))
            // The app's own file has a blank line for every key: one typed above it still counts.
            if present(typed) != nil || found[name] == nil { found[name] = typed }
        }
        return found
    }

    private static func value(_ text: String) -> String {
        if let quote = text.first, "\"'`".contains(quote) {
            var inner = ""
            var escaped = false
            for character in text.dropFirst() {
                if escaped {
                    inner += character == "n" ? "\n" : String(character)
                    escaped = false
                } else if character == "\\", quote == "\"" {
                    escaped = true
                } else if character == quote {
                    return inner
                } else {
                    inner.append(character)
                }
            }
            // No closing quote: the line is taken as written.
        }
        var end = text.endIndex
        var afterSpace = false
        for index in text.indices {
            if text[index] == "#", afterSpace { end = index; break }
            afterSpace = text[index].isWhitespace
        }
        return text[..<end].trimmingCharacters(in: .whitespaces)
    }
}
