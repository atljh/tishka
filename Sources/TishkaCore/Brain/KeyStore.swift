import Foundation

/// API keys, looked up at the moment they are needed.
///
/// A key comes from the process environment or, failing that, from a dotenv-style file
/// (`~/.tishka/.env`). The file is checked on every read (one `stat`; it is parsed again only
/// when it changed), so a key pasted while the app runs works on the next message and a removed
/// one is gone. A blank value counts as missing, wherever it is. Values are never logged.
public final class KeyStore: @unchecked Sendable {
    /// The key file.
    public let file: URL

    private let environment: @Sendable () -> [String: String]
    private let lock = NSLock()
    private var stamp: Stamp?
    private var values: [String: String] = [:]

    private struct Stamp: Equatable {
        var modified: Date
        var size: Int
    }

    public convenience init(file: URL = Paths.keys) {
        self.init(file: file, environment: { ProcessInfo.processInfo.environment })
    }

    init(file: URL, environment: @escaping @Sendable () -> [String: String]) {
        self.file = file
        self.environment = environment
    }

    /// The value of `name`, trimmed; nil when it is missing or blank. The environment wins over the file.
    public func value(_ name: String) -> String? {
        KeyStore.present(environment()[name]) ?? KeyStore.present(fileValues()[name])
    }

    /// Creates the key file with a line per key to fill in, readable by the user only. Does nothing when it exists.
    public func createFileIfMissing() throws {
        let manager = FileManager.default
        guard !manager.fileExists(atPath: file.path) else { return }
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        let template = tr("# Paste a key after the = of the model you use. \(AppInfo.name) reads it on your next message.",
                          "# Вставьте ключ после знака = у той модели, которой пользуетесь. \(AppInfo.name) прочитает его при следующем сообщении.")
            + "\nANTHROPIC_API_KEY=\nGEMINI_API_KEY=\n"
        guard manager.createFile(atPath: file.path, contents: Data(template.utf8), attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    /// The file as the user would write its path ("~/.tishka/.env"), for the sentences that point at it.
    var shownPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return file.path.hasPrefix(home + "/") ? "~" + file.path.dropFirst(home.count) : file.path
    }

    private static func present(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private func fileValues() -> [String: String] {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        let seen = (attributes?[.modificationDate] as? Date).map {
            Stamp(modified: $0, size: (attributes?[.size] as? NSNumber)?.intValue ?? 0)
        }
        lock.lock()
        defer { lock.unlock() }
        guard seen != stamp else { return values }
        stamp = seen
        // A key file is a few lines: anything large is something else, and is not read.
        let text = seen.flatMap { $0.size <= 1 << 20 ? try? Data(contentsOf: file) : nil }.map { String(decoding: $0, as: UTF8.self) }
        values = text.map(KeyStore.parse) ?? [:]
        return values
    }

    /// Reads `NAME=value` lines.
    ///
    /// One line, one variable: a value never continues on the next line, so a blank value cannot
    /// swallow the line after it. `#` starts a comment at the start of a line, or after white
    /// space in an unquoted value (`a#b` is a value). `export NAME=value` is accepted; values may
    /// sit in single, double or back quotes (`\n`, `\"` and `\\` are read inside double quotes);
    /// the last duplicate wins; nothing is expanded; a byte-order mark is skipped.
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
            found[name] = value(line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces))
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
