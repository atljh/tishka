import Foundation

// MARK: - Redaction

extension HookText {
    /// Masks what looks like a credential: `NAME=value` and `--name value` for names that say key, token,
    /// secret, pass or auth; `Authorization:` and other secret headers of a `-H`; `-u user:pass`; the
    /// user part of a URL; tokens with a well-known prefix.
    ///
    /// One pass over whitespace-separated words. Run it once, on the whole text, before cutting: a cut
    /// text has lost the context that says what is a secret.
    static func redact(_ text: String) -> String {
        var redactor = Redactor()
        var rest = text[...]
        while !rest.isEmpty {
            let space = rest.prefix(while: \.isWhitespace)
            rest = rest[space.endIndex...]
            let word = rest.prefix(while: { !$0.isWhitespace })
            rest = rest[word.endIndex...]
            if word.isEmpty { redactor.out += space } else { redactor.take(word, after: space) }
        }
        return maskTokens(redactor.out)
    }

    /// Names that hold a secret. "author" is a name, "Authorization" is not.
    static func isSecretName(_ name: Substring) -> Bool {
        let name = name.lowercased()
        if ["key", "token", "secret", "pass"].contains(where: name.contains) { return true }
        var rest = name[...]
        while let hit = rest.range(of: "auth") {
            rest = rest[hit.upperBound...]
            if !rest.hasPrefix("or") || rest.hasPrefix("ori") { return true }
        }
        return false
    }

    private static func isNameCharacter(_ c: Character) -> Bool {
        c.isASCII && (c.isLetter || c.isNumber || c == "_" || c == "." || c == "-")
    }
    private static func isQuote(_ c: Character) -> Bool { c == "\"" || c == "'" }

    /// Tokens that give themselves away by their prefix. The prefix stays, so the line still says what it was.
    private static let tokenPattern = try? NSRegularExpression(pattern:
        "(?<![A-Za-z0-9_-])(?:(gh[pousr]_|github_pat_|xox[abprs]-)[A-Za-z0-9_-]+|(sk-)[A-Za-z0-9_-]{20,}|(AKIA)[0-9A-Z]{16}(?![A-Za-z0-9]))")

    private static func maskTokens(_ text: String) -> String {
        guard let tokenPattern else { return text }
        return tokenPattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1$2$3***")
    }

    private struct Redactor {
        enum Pending {
            case nothing
            /// After `--token`: the next word is the value, unless it is another flag.
            case value
            /// After `Authorization:`: an optional scheme word, then the credential, up to `closing` when the header is quoted.
            case header(scheme: Bool, closing: Character?)
            /// After a bare "Bearer" or "Basic": masked only if the next word looks like a credential.
            case credential
            /// After `-u`: masked if it is `user:password`.
            case userPass
            /// Inside a quoted secret that runs over several words.
            case swallow(until: Character, keep: Bool)
        }

        var out = ""
        var pending = Pending.nothing
        /// A `-H` was seen: `Name: value` pairs and scheme words are header values from here on.
        var inHeaders = false

        mutating func take(_ word: Substring, after space: Substring) {
            let was = pending
            pending = .nothing
            switch was {
            case .swallow(let quote, let keep):
                guard let end = word.firstIndex(of: quote) else { pending = was; return }
                out += keep ? word[end...] : word[word.index(after: end)...]
                return
            case .value where !word.hasPrefix("-"):
                out += space; out += mask(word)
                return
            case .header(let scheme, let closing):
                if scheme, HookText.schemes.contains(word.lowercased()) {
                    out += space; out += word
                    pending = .header(scheme: false, closing: closing)
                } else if let closing {
                    out += space; out += "***"
                    if let end = word.firstIndex(of: closing) { out += word[end...] } else { pending = .swallow(until: closing, keep: true) }
                } else {
                    out += space; out += mask(word)
                    // An unknown scheme word reads like a plain word: mask what follows it as well.
                    if scheme, case .nothing = pending, word.allSatisfy({ $0.isASCII && $0.isLetter }) { pending = .header(scheme: false, closing: nil) }
                }
                return
            case .credential where HookText.looksLikeCredential(word):
                out += " "; out += mask(word)
                return
            case .userPass where word.contains(":"):
                out += space; out += mask(word)
                return
            default: break
            }
            out += space
            out += plain(word)
        }

        /// A word nothing before it has claimed: it may itself start something.
        private mutating func plain(_ word: Substring) -> String {
            if word == "-H" || word == "--header" { inHeaders = true; return String(word) }
            if word == "-u" || word == "--user" { pending = .userPass; return String(word) }
            if let equals = assignment(in: word) {
                return word[...equals] + mask(word[word.index(after: equals)...])
            }
            if word.hasPrefix("-"), word.allSatisfy(HookText.isNameCharacter), HookText.isSecretName(word) {
                pending = .value
                return String(word)
            }
            let bare = word.drop(while: HookText.isQuote)
            if bare.last == ":" {
                let name = bare.dropLast()
                if !name.isEmpty, name.allSatisfy(HookText.isNameCharacter),
                   name.lowercased().contains("authorization") || (inHeaders && HookText.isSecretName(name)) {
                    pending = .header(scheme: true, closing: bare.startIndex == word.startIndex ? nil : word.first)
                    return String(word)
                }
            }
            if ["bearer", "basic"].contains(bare.lowercased()) {
                pending = inHeaders ? .header(scheme: false, closing: nil) : .credential
                return String(word)
            }
            return HookText.maskUserInfo(word)
        }

        /// The "=" of the first `NAME=value` in the word whose name holds a secret and whose value is not empty.
        private func assignment(in word: Substring) -> Substring.Index? {
            var from = word.startIndex
            while let equals = word[from...].firstIndex(of: "=") {
                from = word.index(after: equals)
                var start = equals
                while start > word.startIndex, HookText.isNameCharacter(word[word.index(before: start)]) { start = word.index(before: start) }
                if start < equals, from < word.endIndex, HookText.isSecretName(word[start..<equals]) { return equals }
            }
            return nil
        }

        /// `***` for a value. A value that opens a quote runs to where the quote closes, over later
        /// words if need be; a quote that only closes belongs to the text around the secret and stays.
        private mutating func mask(_ value: Substring) -> String {
            if let quote = value.first, HookText.isQuote(quote) {
                let inner = value.dropFirst()
                guard let end = inner.firstIndex(of: quote) else { pending = .swallow(until: quote, keep: false); return "***" }
                return "***" + inner[inner.index(after: end)...]
            }
            return "***" + String(value.reversed().prefix(while: HookText.isQuote).reversed())
        }
    }

    /// Words that may stand between `Authorization:` and the credential, and stay readable.
    private static let schemes: Set<String> = ["bearer", "basic", "token", "digest", "negotiate"]

    /// Long, from the alphabet credentials are written in, and not a plain word: a digit, a capital
    /// inside, or base64 punctuation. "Basic dXNlcjpwYXNz" yes, "basic authentication" no.
    private static func looksLikeCredential(_ word: Substring) -> Bool {
        let core = word.drop(while: isQuote)
        guard core.count >= 12, core.allSatisfy({ isNameCharacter($0) || "~+/=\"'".contains($0) }) else { return false }
        return core.contains(where: { $0.isNumber || "+/=".contains($0) }) || core.dropFirst().contains(where: \.isUppercase)
    }

    /// `scheme://user:password@host` keeps its scheme and host.
    private static func maskUserInfo(_ word: Substring) -> String {
        var out = ""
        var rest = word
        while let scheme = rest.range(of: "://") {
            let after = rest[scheme.upperBound...]
            let end = after.firstIndex(where: { "/?#\"'".contains($0) }) ?? after.endIndex
            out += rest[..<scheme.upperBound]
            if let at = after[..<end].lastIndex(of: "@") { out += "***"; out += after[at..<end] } else { out += after[..<end] }
            rest = after[end...]
        }
        return out + rest
    }
}
