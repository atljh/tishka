import Foundation

/// One tool call as one short line: "editing Island.swift", "running swift test".
/// A path is shown as its last part, a URL as its host, a command masked and cut: `tool_input` goes no further.
enum ToolLine {
    /// Characters of a command that are shown.
    static let commandLimit = 28
    /// Characters of a file, host or tool name that are shown.
    static let nameLimit = 40
    /// The tools that change a file.
    static let edits: Set<String> = ["Edit", "Write", "MultiEdit", "NotebookEdit"]

    /// What the call does ("reading Header.tsx"). With `asking`, how it reads after "needs your OK: ".
    static func line(tool: String, input: JSONValue?, asking: Bool = false) -> String {
        func text(_ key: String) -> String { input?[key]?.string ?? "" }
        func name(_ raw: String) -> String { HookText.clip(HookText.line(raw), to: nameLimit) }
        let line: String
        switch tool {
        case "Read":
            let file = name(HookText.basename(text("file_path")))
            line = tr("reading \(file)", asking ? "прочитать \(file)" : "читает \(file)")
        case "WebFetch":
            if let host = host(of: text("url")).map(name) {
                line = tr("reading \(host)", asking ? "открыть \(host)" : "читает \(host)")
            } else {
                line = tr("reading the web", asking ? "открыть сайт" : "читает сайт")
            }
        case "Grep", "Glob", "WebSearch":
            line = tr("searching", asking ? "поиск" : "ищет")
        case _ where edits.contains(tool):
            let path = text("file_path")
            let file = name(HookText.basename(path.isEmpty ? text("notebook_path") : path))
            line = tr("editing \(file)", asking ? "изменить \(file)" : "правит \(file)")
        case "Bash":
            let command = self.command(text("command"))
            line = tr("running \(command)", asking ? "запустить \(command)" : "запускает \(command)")
        case "Task", "Agent":
            line = tr("calling in help", asking ? "позвать помощников" : "зовёт помощников")
        case "ExitPlanMode":
            line = asking ? tr("the plan", "план") : tr("showing the plan", "показывает план")
        case "AskUserQuestion":
            line = tr("asking a question", "задаёт вопрос")
        default:
            line = name(prettify(tool))
        }
        return line.trimmingCharacters(in: .whitespaces)
    }

    /// The call as a question for the user.
    static func question(tool: String, input: JSONValue?) -> String {
        if tool == "AskUserQuestion" { return tr("has a question for you", "хочет кое-что спросить") }
        let what = line(tool: tool, input: input, asking: true)
        return what.isEmpty ? tr("needs your OK", "нужно разрешение") : tr("needs your OK: \(what)", "нужно разрешение: \(what)")
    }

    /// Tells one call from another without keeping its input: the tool and what it works on. Not the rest: the user may change an edit
    /// before saying yes to it.
    // ponytail: two calls of one MCP tool look the same. Its permission goes by the tool, so Claude Code asks about both or about neither,
    // unless a hook of the user's decides by the arguments; if that turns up, hash those of such a tool as well.
    static func key(tool: String, input: JSONValue?) -> Int {
        var hasher = Hasher()
        hasher.combine(tool)
        for field in ["command", "file_path", "notebook_path", "url", "pattern", "path", "filePath"] { hasher.combine(input?[field]?.string) }
        return hasher.finalize()
    }

    /// A command as shown: one line, masked, directories stripped, cut.
    static func command(_ raw: String) -> String {
        HookText.clip(stripDirectories(HookText.line(raw)), to: commandLimit)
    }

    /// `mcp__github__create_pull_request` -> "create pull request", `TodoWrite` -> "todo write".
    static func prettify(_ tool: String) -> String {
        var name = Substring(HookText.head(tool, 200))
        if name.hasPrefix("mcp__") {
            // The server's name may hold single underscores; the first "__" after it ends the prefix.
            let server = name.dropFirst(5)
            if let first = server.first, first != "_", let end = server.dropFirst().range(of: "__") { name = server[end.upperBound...] }
        }
        var out = ""
        var previous: Character?
        for character in name {
            if character == "_" || character == "-" {
                if out.last != " " { out.append(" ") }
            } else {
                if let previous, previous.isASCII, previous.isLowercase, character.isASCII, character.isUppercase { out.append(" ") }
                out.append(character)
            }
            previous = character
        }
        return HookText.tidy(out.lowercased())
    }

    /// The host of an absolute URL: lowercased, no port, no user. nil when there is none to show.
    static func host(of url: String) -> String? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.count <= 4_096, let parts = URLComponents(string: trimmed), let scheme = parts.scheme, !scheme.isEmpty else { return nil }
        let host = (parts.encodedHost ?? parts.host ?? "").lowercased()
        return host.isEmpty ? nil : host
    }
}

// MARK: - Directories

extension ToolLine {
    /// Keeps the last part of anything that looks like a path: `cat /Users/me/proj/src/a.ts` -> `cat a.ts`,
    /// `S=/private/tmp/x/out` -> `S=out`. URLs stay whole: the host is worth seeing and is no local path.
    // ponytail: a heuristic on slashes, as in the reference ("git checkout feature/login" loses "feature/").
    // A shell parser would know better; nothing here needs it.
    static func stripDirectories(_ command: String) -> String {
        stripWords(stripQuoted(command))
    }

    private static func isQuote(_ c: Character) -> Bool { c == "\"" || c == "'" }
    private static func endsRun(_ c: Character) -> Bool { c == "=" || c == "\"" || c == "'" || c == "`" }

    /// The last part of a path; the path itself when there is none ("/", "//").
    private static func lastPart(_ path: Substring) -> Substring {
        guard let end = path.lastIndex(where: { !HookText.isSeparator($0) }) else { return path }
        let trimmed = path[...end]
        let start = trimmed.lastIndex(where: HookText.isSeparator).map(trimmed.index(after:)) ?? trimmed.startIndex
        return trimmed[start...]
    }

    /// "a b/c.txt" -> "c.txt": a quoted string with a slash in it, closed by the quote that opened it.
    private static func stripQuoted(_ text: String) -> String {
        var out = ""
        var rest = text[...]
        while let open = rest.firstIndex(where: isQuote) {
            let inner = rest[rest.index(after: open)...]
            guard let close = inner.firstIndex(where: isQuote) else { break }
            let body = inner[..<close]
            if inner[close] == rest[open], body.contains(where: HookText.isSeparator) {
                out += rest[...open]
                out += body.contains("://") ? body : lastPart(body)
                out.append(inner[close])
                rest = inner[inner.index(after: close)...]
            } else {
                out += rest[...open]
                rest = inner
            }
        }
        return out + rest
    }

    /// Every word without "://": each run holding a slash (runs end at `=`, quotes and backticks) keeps its last part.
    private static func stripWords(_ text: String) -> String {
        var out = ""
        var rest = text[...]
        while !rest.isEmpty {
            let space = rest.prefix(while: \.isWhitespace)
            rest = rest[space.endIndex...]
            let word = rest.prefix(while: { !$0.isWhitespace })
            rest = rest[word.endIndex...]
            out += space
            guard word.contains(where: HookText.isSeparator), !word.contains("://") else { out += word; continue }
            var tail = word
            while !tail.isEmpty {
                let run = tail.prefix(while: { !endsRun($0) })
                out += run.contains(where: HookText.isSeparator) ? lastPart(run) : run
                tail = tail[run.endIndex...]
                let marks = tail.prefix(while: endsRun)
                out += marks
                tail = tail[marks.endIndex...]
            }
        }
        return out
    }
}
