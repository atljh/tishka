import Foundation

/// What a shell command that just ran means for its session's badge: a pull request opened or merged,
/// tests or a build that passed or failed. Decided from the command text; its output is searched for one
/// thing only, the pull request's address.
enum BashResult {
    enum BuildKind: Equatable { case build, deploy }

    /// Commands longer than this are judged by their start.
    private static let window = 20_000

    // \b is written out as ASCII look-arounds: ICU's own \b follows Unicode, the commands do not.
    private static let before = "(?<![A-Za-z0-9_])", after = "(?![A-Za-z0-9_])"

    /// Matches any of the alternatives as whole words.
    private static func words(_ alternatives: String..., then rest: String = "") -> NSRegularExpression? {
        try? NSRegularExpression(pattern: alternatives.map { before + $0 + after + rest }.joined(separator: "|"))
    }

    private static let test = words(#"(?:npm|pnpm|yarn|bun)\s+(?:run\s+)?test"#, "(?:vitest|jest|pytest|mocha|playwright test)",
                                    #"(?:go|cargo|swift|mix|dotnet)\s+test"#, #"make\s+test"#)
    private static let build = words(#"(?:npm|pnpm|yarn|bun)\s+(?:run\s+)?(?:build|deploy)"#, "(?:next|vite|tsc|webpack|xcodebuild)",
                                     #"(?:cargo|go|swift|docker)\s+build"#, "(?:vercel|netlify|fly|wrangler|firebase|railway)")
    private static let deploy = words("(?:deploy|vercel|netlify|fly|wrangler|firebase|railway)")
    private static let prCreate = words(#"gh\s+pr\s+create"#)
    /// Captures the rest of that command, up to `;`, `&` or `|`.
    private static let prMerge = words(#"gh\s+pr\s+merge"#, then: "([^;&|]*)")
    private static let prURL = try? NSRegularExpression(pattern: #"https://github\.com/[A-Za-z0-9_.-]{1,39}/[A-Za-z0-9_.-]{1,100}/pull/([0-9]{1,9})(?![0-9])"#)

    private static func first(_ regex: NSRegularExpression?, in text: String) -> NSTextCheckingResult? {
        regex?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
    }

    static func isTest(_ command: String) -> Bool { first(test, in: command) != nil }

    static func buildKind(_ command: String) -> BuildKind? {
        guard first(build, in: command) != nil else { return nil }
        return first(deploy, in: command) != nil ? .deploy : .build
    }

    /// A command that ran and succeeded. First hit wins: a pull request opened, one merged, tests or a build passing.
    static func finished(command raw: String, response: JSONValue?) -> (badge: BadgeChange?, merged: IslandEvent.MergedPR?) {
        let command = HookText.head(raw, window)
        if first(prCreate, in: command) != nil, let response, let pr = pullRequest(in: response) {
            return (.set(Badge(kind: .pr, text: tr("PR #\(pr.number) ready", "PR #\(pr.number) готов"), url: pr.url)), nil)
        }
        if let merge = first(prMerge, in: command), let arguments = Range(merge.range(at: 1), in: command) {
            return (nil, IslandEvent.MergedPR(number: mergedNumber(command[arguments])))
        }
        if isTest(command) || buildKind(command) != nil { return (.clearFailures, nil) }
        return (nil, nil)
    }

    /// A command that failed: tests, a build or a deploy get a badge.
    static func failed(command raw: String) -> BadgeChange? {
        let command = HookText.head(raw, window)
        if isTest(command) { return .set(Badge(kind: .tests, text: tr("Tests failed", "Тесты упали"))) }
        switch buildKind(command) {
        case .build: return .set(Badge(kind: .build, text: tr("Build failed", "Сборка упала")))
        case .deploy: return .set(Badge(kind: .build, text: tr("Deploy failed", "Деплой упал")))
        case nil: return nil
        }
    }

    /// The first github.com pull request address in a tool's response, wherever in it the text sits.
    private static func pullRequest(in value: JSONValue) -> (url: String, number: Int)? {
        switch value {
        case .string(let text):
            guard let match = first(prURL, in: text), let whole = Range(match.range, in: text), let digits = Range(match.range(at: 1), in: text),
                  let number = Int(text[digits]) else { return nil }
            return (String(text[whole]), number)
        case .array(let items):
            for item in items { if let found = pullRequest(in: item) { return found } }
        case .object(let members):
            for member in members { if let found = pullRequest(in: member.value) { return found } }
        default: break
        }
        return nil
    }

    /// Which pull request `gh pr merge <arguments>` names: a bare number or a pull request address.
    /// nil: none given, so the branch's own. Quoted text (a subject line) and redirections (`2>&1`) are not arguments.
    static func mergedNumber(_ arguments: Substring) -> Int? {
        var quote: Character?
        for word in arguments.split(whereSeparator: \.isWhitespace) {
            if let open = quote {
                if word.contains(open) { quote = nil }
                continue
            }
            if let first = word.first, first == "\"" || first == "'" {
                if !word.dropFirst().contains(first) { quote = first }
                continue
            }
            if word.contains(">") || word.contains("<") { continue }
            if word.count <= 9, word.allSatisfy({ $0.isASCII && $0.isNumber }) { return Int(word) }
            if let pull = word.range(of: "/pull/") {
                let rest = word[pull.upperBound...]
                let digits = rest.prefix(while: { $0.isASCII && $0.isNumber })
                let next = rest[digits.endIndex...].first
                let wordish = next.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") } ?? false
                if !digits.isEmpty, digits.count <= 9, !wordish { return Int(digits) }
            }
        }
        return nil
    }
}
