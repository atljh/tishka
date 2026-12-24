import Foundation

// MARK: - Redaction

extension HookText {
    /// Masks what looks like a credential.
    ///
    /// By its name: `NAME=value`, `--name value`, `"name": "value"`, the secret headers of a `-H`, for names that say key, token,
    /// secret, pass, auth and the like. By its place: the login in a URL or before a host, `-u user:pass`, `mysql -ppass`,
    /// "my password is hunter2". By its looks: tokens with a well-known prefix, and long runs too mixed to be a name.
    ///
    /// One pass over whitespace-separated words. Run it once, on the whole text, before cutting: a cut
    /// text has lost the context that says what is a secret.
    // ponytail: names and looks, no shell parser. A secret that is a plain word where nothing says so ("log in with sunshine") stays.
    static func redact(_ text: String) -> String {
        var redactor = Redactor()
        var rest = text[...]
        while !rest.isEmpty {
            let space = rest.prefix(while: \.isWhitespace)
            rest = rest[space.endIndex...]
            let word = rest.prefix(while: { !$0.isWhitespace })
            rest = rest[word.endIndex...]
            redactor.take(word, after: space)
        }
        return maskRandom(maskTokens(redactor.out))
    }

    private static let secretNames = ["key", "token", "secret", "pass", "pwd", "credential", "cookie", "jwt", "signature",
                                      "парол", "токен", "секрет", "ключ"]

    /// Names that hold a secret. "author" is a name, "Authorization" is not, and `KeyError: 'user_id'` says what went wrong.
    static func isSecretName(_ name: Substring) -> Bool {
        let name = name.lowercased()
        if name.hasSuffix("error") { return false }
        if name == "sig" || secretNames.contains(where: name.contains) { return true }
        var rest = name[...]
        while let hit = rest.range(of: "auth") {
            rest = rest[hit.upperBound...]
            if !rest.hasPrefix("or") || rest.hasPrefix("ori") { return true }
        }
        return false
    }

    private static func isNameCharacter(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" || c == "." || c == "-" }
    private static func isQuote(_ c: Character) -> Bool { c == "\"" || c == "'" }

    // MARK: Word by word

    private struct Redactor {
        enum Pending {
            case nothing
            /// After `--token` or `"token":`: the next word is the value, unless it is another flag.
            case value
            /// After `Authorization:`: an optional scheme word, then the credential, up to `closing` when the header is quoted.
            case header(scheme: Bool, closing: Character?)
            /// After "Bearer", "password" or "key:" in a sentence: the next word is masked if it looks the part, given the `link` between them.
            case maybe((Substring, _ link: String?) -> Bool, link: String?)
            /// After `-u`: masked if it is `user:password`.
            case userPass
            /// Inside a quoted secret that runs over several words.
            case swallow(until: Character, keep: Bool)
        }

        var out = ""
        var pending = Pending.nothing
        /// A `-H` was seen: `Name: value` pairs and scheme words are header values from here on.
        var inHeaders = false
        /// The option a program named earlier takes its password with.
        var passwordOption: String?

        mutating func take(_ word: Substring, after space: Substring) {
            if case .swallow = pending {} else { out += space }
            var rest = word
            while !rest.isEmpty { rest = next(rest) }
            if let option = HookText.passwordOptions[HookText.basename(String(word))] { passwordOption = option }
        }

        /// Deals with the start of a word, and returns what is left to look at.
        private mutating func next(_ word: Substring) -> Substring {
            let was = pending
            pending = .nothing
            switch was {
            case .swallow(let quote, let keep):
                guard let end = word.firstIndex(of: quote) else { pending = was; return "" }
                if keep { out.append(quote) }
                return word[word.index(after: end)...]
            case .value where !word.hasPrefix("-"):
                return mask(word)
            case .header(scheme: true, let closing) where HookText.schemes.contains(word.lowercased()):
                out += word
                pending = .header(scheme: false, closing: closing)
                return ""
            case .header(_, let closing?):
                out += "***"
                pending = .swallow(until: closing, keep: true)
                return word
            case .header(let scheme, nil):
                let rest = mask(word)
                // An unknown scheme word reads like a plain word: mask what follows it as well.
                if scheme, case .nothing = pending, word.allSatisfy({ $0.isASCII && $0.isLetter }) { pending = .header(scheme: false, closing: nil) }
                return rest
            case .maybe(let looksThePart, _) where HookText.links.contains(word.lowercased()):
                out += word
                pending = .maybe(looksThePart, link: word.lowercased())
                return ""
            case .maybe(let looksThePart, let link) where looksThePart(word, link) && !HookText.isPlace(word):
                return mask(word)
            case .userPass where word.contains(":"):
                return mask(word)
            default:
                return plain(word)
            }
        }

        /// A word nothing before it has claimed: it may itself start something.
        private mutating func plain(_ word: Substring) -> Substring {
            if word.hasPrefix("-H") || word.hasPrefix("--header") { inHeaders = true }
            if let option = ["--proxy-user", "--user", "-u", "-U"].first(where: word.hasPrefix) {
                let value = word.dropFirst(option.count)
                if value.isEmpty { pending = .userPass }
                if value.contains(":"), value.hasPrefix("=") || option.count == 2 {
                    out += option + (value.hasPrefix("=") ? "=" : "")
                    return mask(value.drop { $0 == "=" })
                }
            }
            if let option = passwordOption, word.hasPrefix(option) {
                passwordOption = nil
                out += option
                if word.count > option.count { return mask(word.dropFirst(option.count)) }
                pending = .value
                return ""
            }
            if let rest = named(word) { return rest }

            out += HookText.maskUserInfo(word)
            let bare = word.drop(while: HookText.isQuote), name = bare.prefix(while: HookText.isNameCharacter)
            if ["bearer", "basic"].contains(bare.lowercased()) {
                pending = inHeaders ? .header(scheme: false, closing: nil) : .maybe({ word, _ in HookText.looksLikeCredential(word) }, link: nil)
            } else if HookText.isSecretName(name) {
                pending = name.hasPrefix("-") ? .value : .maybe(HookText.value(of: name), link: nil)
            }
            return ""
        }

        /// The first `NAME=value`, `Name: value` or `"name": value` in the word whose name holds a secret. nil: there is none.
        private mutating func named(_ word: Substring) -> Substring? {
            var from = word.startIndex
            while let separator = word[from...].firstIndex(where: { $0 == "=" || $0 == ":" }) {
                let value = word[word.index(after: separator)...]
                from = value.startIndex
                // Quotes between the name and the separator are how JSON writes a name; a shell adds backslashes.
                let quoted = word[..<separator].reversed().prefix { HookText.isQuote($0) || $0 == "\\" }.count
                let end = word.index(separator, offsetBy: -quoted)
                let name = word[word[..<end].reversed().prefix(while: HookText.isNameCharacter).endIndex.base..<end]
                guard !name.isEmpty, HookText.isSecretName(name) else { continue }
                let before = word[..<name.startIndex].last
                // `grep "token="`: a quote that closes, not a value. But a shell takes `"TOKEN="abc` for one word.
                if quoted == 0, let quote = value.first, HookText.isQuote(quote), quote == before {
                    let glued = value.dropFirst()
                    guard HookText.begins(glued) else { continue }
                    out += HookText.maskUserInfo(word[..<glued.startIndex])
                    return mask(glued)
                }

                if word[separator] == "=" {
                    if value.isEmpty { continue }
                } else if value.isEmpty || inHeaders || name.lowercased().contains("authorization") {
                    out += HookText.maskUserInfo(word[..<value.startIndex])
                    if quoted > 0 {
                        pending = .value
                    } else if inHeaders || name.lowercased().contains("authorization") {
                        pending = .header(scheme: true, closing: before.flatMap { HookText.isQuote($0) ? $0 : nil })
                    } else {
                        pending = .maybe(HookText.value(of: name), link: ":")
                    }
                    return value
                } else if value.hasPrefix(":") || before == "/" || before == "@" {
                    continue            // `Auth::login`, or a host and its port
                } else if quoted == 0, !HookText.isQuote(value.first!), !HookText.looksMadeUp(value, as: name) {
                    continue            // `npm run auth:dev`
                }
                out += HookText.maskUserInfo(word[..<value.startIndex])
                return mask(value)
            }
            return nil
        }

        /// Writes `***` for a value and returns what follows it. A value that opens a quote runs to where the quote closes, over later
        /// words if need be; a quote that only closes belongs to the text around the secret and stays.
        private mutating func mask(_ value: Substring) -> Substring {
            out += "***"
            if let quote = value.first, HookText.isQuote(quote) {
                let inner = value.dropFirst()
                guard let end = inner.firstIndex(of: quote) else { pending = .swallow(until: quote, keep: false); return "" }
                return inner[inner.index(after: end)...]
            }
            out += String(value.reversed().prefix(while: HookText.isQuote).reversed())
            return ""
        }
    }

    /// Words that may stand between `Authorization:` and the credential, and stay readable.
    private static let schemes: Set<String> = ["bearer", "basic", "token", "digest", "negotiate"]
    /// Words that may stand between "password" and the password.
    private static let links: Set<String> = ["is", "=", ":", ":=", "=>", "-", "–", "—", "это"]
    /// Programs that take a password behind a one-letter option. "login" is docker's and its like.
    private static let passwordOptions = ["login": "-p", "sshpass": "-p", "mysql": "-p", "mysqldump": "-p", "mysqladmin": "-p", "mariadb": "-p", "redis-cli": "-a"]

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

    // MARK: By its looks

    private static func isPassword(_ name: Substring) -> Bool {
        let name = name.lowercased()
        return ["password", "passwd", "passphrase", "passcode", "pwd", "парол"].contains(where: name.contains)
    }

    /// What will do as the value of `name`, going by what links the two. "The key is …" goes on in many ways, "the password is …" and
    /// `key = …` in one: there anything in quotes will do, and a "/" does not make it a path.
    private static func value(of name: Substring) -> (_ word: Substring, _ link: String?) -> Bool {
        let password = isPassword(name)
        return { word, link in
            guard password && link != nil || ["=", ":", ":=", "=>"].contains(link) else { return password ? looksLikePassword(word) : looksLikeKey(word) }
            return word.first.map(isQuote) == true && begins(word) || isMixed(word) && (password || word.contains(where: \.isLetter))
        }
    }

    /// Whether a value starts here, maybe with a quote of its own, and not what follows one: `,`, a bracket, a quote that closes, nothing.
    private static func begins(_ rest: Substring) -> Bool { rest.first { !isQuote($0) }.map { !",;:.)]}|&>`»".contains($0) } ?? false }

    /// A URL, or a path from here or from home: where a secret is, not the secret.
    // ponytail: not `/etc/key2`, for one key in 64 starts with a "/" too.
    private static func isPlace(_ word: Substring) -> Bool { word.contains("://") || ["~/", "./", "../"].contains(where: word.drop(while: isQuote).hasPrefix) }

    /// What people make up as a password has a digit or a sign in it: "hunter2" and "12345", not "reset" or "sign-in?".
    private static func isMixed(_ word: Substring) -> Bool {
        let core = word.reversed().drop { ".,;:!?)»\"'".contains($0) }.reversed()
        return core.count >= 4 && core.contains { $0.isNumber || "@#$%^&*!".contains($0) }
    }

    /// The same where nothing says that this is the password: right after the name alone. There a "/" makes it a path.
    private static func looksLikePassword(_ word: Substring) -> Bool { isMixed(word) && !word.contains("/") }

    /// `name:value` in one word: a bare number is a port there, or a line of a file. With a "/" it is a path (`git show auth:src/v2/a.swift`),
    /// unless the name is a password's or it is too mixed for one.
    private static func looksMadeUp(_ word: Substring, as name: Substring) -> Bool {
        isMixed(word) && word.contains(where: \.isLetter) && (!word.contains("/") || !isPlace(word) && (isPassword(name) || looksRandom(word)))
    }

    /// After "token" or "key" without so much as a colon, where the next word is mostly just a word: letters and digits in turns.
    private static func looksLikeKey(_ word: Substring) -> Bool { word.count >= 12 && Mix(word).aroundDigits >= 3 }

    /// Long, from the alphabet credentials are written in, and not a plain word: a digit, a capital
    /// inside, or base64 punctuation. "Basic dXNlcjpwYXNz" yes, "basic authentication" no.
    private static func looksLikeCredential(_ word: Substring) -> Bool {
        let core = word.drop(while: isQuote)
        guard core.count >= 12, core.allSatisfy({ isNameCharacter($0) || "~+/=\"'".contains($0) }) else { return false }
        return core.contains(where: { $0.isNumber || "+/=".contains($0) }) || core.dropFirst().contains(where: \.isUppercase)
    }

    /// Tokens that give themselves away by their prefix, which stays, so the line still says what it was; and `user:password@host`.
    private static let tokenPattern = try? NSRegularExpression(pattern:
        "(?<![A-Za-z0-9_-])(?:(gh[pousr]_|github_pat_|xox[abeprs]-|xapp-|glpat-)[A-Za-z0-9_-]+|(sk-)[A-Za-z0-9_-]{20,}"
        + "|(A[KS]IA)[0-9A-Z]{16}(?![A-Za-z0-9])|([a-z]{2,8}_(?:[a-z0-9]{1,8}_)?)[A-Za-z0-9]{24,}|([0-9]{8,10}:)[A-Za-z0-9_-]{35}"
        + "|(eyJ)[A-Za-z0-9_-]{10,}(?:\\.[A-Za-z0-9_-]+)*)|(?<![^\\s\"'=(,])[^\\s\"'=(,:/@]+:[^\\s\"',:/@]+(?=@[A-Za-z0-9])")

    private static func maskTokens(_ text: String) -> String {
        guard let tokenPattern else { return text }
        return tokenPattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1$2$3$4$5$6***")
    }

    /// Small letters, capitals and digits that change places far more often than in any name or path.
    private static func looksRandom(_ word: Substring) -> Bool {
        let mix = Mix(word)
        return mix.hasAll && mix.aroundDigits >= 3 && mix.changes * 5 >= word.count * 2
    }

    /// Long runs that look random. That spares commit hashes and UUIDs (no capitals) and finds 19 in 20 random tokens of 32 characters and more.
    private static func maskRandom(_ text: String) -> String {
        func isPart(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber || c == "_" || c == "-" || c == "+") }
        var out = "", rest = text[...]
        while let start = rest.firstIndex(where: isPart) {
            let run = rest[start...].prefix(while: isPart)
            out += rest[..<start]
            out += run.count >= 24 && looksRandom(run) ? "***" : run
            rest = rest[run.endIndex...]
        }
        return out + rest
    }

    /// How often neighbours in a word are of different kinds: small letters, capitals, digits.
    private struct Mix {
        var changes = 0
        /// Those with a digit on one side.
        var aroundDigits = 0
        var hasAll: Bool { seen == 7 }
        private var seen: UInt8 = 0

        init(_ word: Substring) {
            var last: UInt8 = 0
            for byte in word.utf8 {
                let kind: UInt8
                switch byte {
                case UInt8(ascii: "a")...UInt8(ascii: "z"): kind = 1
                case UInt8(ascii: "A")...UInt8(ascii: "Z"): kind = 2
                case UInt8(ascii: "0")...UInt8(ascii: "9"): kind = 4
                default: kind = 0
                }
                if kind != last, kind != 0, last != 0 {
                    changes += 1
                    if kind == 4 || last == 4 { aroundDigits += 1 }
                }
                last = kind
                seen |= kind
            }
        }
    }
}
