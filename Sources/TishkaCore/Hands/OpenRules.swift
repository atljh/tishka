import Foundation

/// What `open` was asked for.
public enum OpenTarget: Sendable, Equatable {
    /// A web or mail link.
    case url(String)
    /// A file or a folder, fully resolved.
    case path(String)
    /// An app by name, still to be found.
    case app(String)
}

/// What a target means, and whether opening a path needs a yes first. The gate and the opener both
/// read it here, so they cannot disagree about where `open` goes.
public enum OpenRules {
    /// - Parameter home: the user's home folder (tests pass their own).
    public static func target(_ text: String, home: String) -> OpenTarget {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = t.first, first == "\"" || first == "'" { t.removeFirst() }
        if let last = t.last, last == "\"" || last == "'" { t.removeLast() }
        let lower = t.lowercased()
        // Only these are links. Any other scheme is an odd path or an app nobody has.
        if lower.hasPrefix("http:") || lower.hasPrefix("https:") || lower.hasPrefix("mailto:") { return .url(t) }
        if lower.hasPrefix("www.") { return .url("https://" + t) }
        if lower.hasPrefix("file:") {
            if let url = URL(string: t), url.isFileURL, ["", "localhost"].contains(url.host ?? ""), !url.path.isEmpty {
                return .path(real(url.path, home: home))
            }
            return .path(t)   // on another computer: judged as the odd path it is
        }
        if let folder = folders[lower.replacingOccurrences(of: "ё", with: "е")] { return .path(real(home + "/" + folder, home: home)) }
        if t == "~" { return .path(real(home, home: home)) }
        if t.contains("/") { return .path(real(t.hasPrefix("~/") ? home + t.dropFirst() : t, home: home)) }
        return .app(t)
    }

    private static let folders = [
        "desktop": "Desktop", "documents": "Documents", "downloads": "Downloads", "applications": "Applications",
        "pictures": "Pictures", "music": "Music", "movies": "Movies",
        "рабочий стол": "Desktop", "документы": "Documents", "загрузки": "Downloads", "изображения": "Pictures", "картинки": "Pictures",
    ]

    /// The path with every symlink and `..` followed, as the system would. A part that does not
    /// exist is only tidied, on top of wherever its closest existing folder really is. A path
    /// that does not start at the root starts at the home folder.
    public static func real(_ path: String, home: String) -> String {
        let absolute = tidy(path.hasPrefix("/") ? path : home + "/" + path)
        var existing = absolute.split(separator: "/").map(String.init)
        var missing: [String] = []
        while true {
            if let resolved = resolve("/" + existing.joined(separator: "/")) {
                return tidy(resolved + "/" + missing.reversed().joined(separator: "/"))
            }
            guard let last = existing.popLast() else { return absolute }
            missing.append(last)
        }
    }

    private static func tidy(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") where part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        return "/" + parts.joined(separator: "/")
    }

    private static func resolve(_ path: String) -> String? {
        #if os(Windows)
        return FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path).resolvingSymlinksInPath().path : nil
        #else
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
        #endif
    }

    // MARK: - Whether it needs a yes

    /// A link the model wrote. Its address alone can carry off what he has read, so the quick check hears
    /// where it leads and how long it is. A mailto: link only makes a draft.
    public static func link(_ url: String) -> Verdict {
        if url.lowercased().hasPrefix("mailto:") { return .allow }
        let host = URL(string: url)?.host.flatMap { hostName.matches($0) ? $0 : nil }
        return .decide(description: "open a web page on \(host ?? "an unreadable host") (the address is \(url.count) characters long)",
                       fallback: tr("Open \(url)?", "Открыть \(url)?"))
    }
    private static let hostName = HandsPattern(#"^[a-z0-9.-]{1,80}$"#)

    /// The check for a path already resolved by `target`: the very one that gets opened.
    public static func check(path: String, home: String) -> Verdict {
        guard let why = risk(path, home: home) else { return .allow }
        let root = real(home, home: home) + "/"
        let shown = path.hasPrefix(root) ? "~/" + path.dropFirst(root.count) : path
        return .ask(tr("Open \(shown)? \(why)", "Открыть \(shown)? \(why)"))
    }

    /// Opening one of these runs it, installs it, or changes settings. A .terminal file can carry a command, a .webloc any link at all.
    private static let runs: Set<String> = [
        ".app", ".command", ".tool", ".sh", ".bash", ".zsh", ".csh", ".ksh", ".fish", ".terminal", ".pkg", ".mpkg", ".dmg", ".jar",
        ".py", ".pyw", ".workflow", ".action", ".prefpane", ".saver", ".mobileconfig", ".inetloc", ".fileloc", ".webloc", ".url",
    ]
    /// Whether something with this name is one of those, as far as a name tells: a list may show an app without its ".app".
    static func isProgram(_ name: String) -> Bool { runs.contains(ending(name)) }

    /// ".command" for "x.command", empty when there is none.
    private static func ending(_ name: String) -> String { name.dropFirst().lastIndex(of: ".").map { name[$0...].lowercased() } ?? "" }

    /// Not all of /System: /System/Volumes/Data is the whole user disk. Safari really lives in Cryptexes.
    private static let trustedApps = ["/Applications", "/System/Applications", "/System/Library", "/System/Cryptexes",
                                      "/System/Volumes/Preboot/Cryptexes", "~/Applications"]
    private static let usual = ["/Applications", "/System/Applications", "~/Desktop", "~/Documents", "~/Downloads", "~/Applications",
                                "~/Pictures", "~/Music", "~/Movies", "~/Public", "~/Library/Mobile Documents/com~apple~CloudDocs"]
    private static let programs: [[UInt8]] = [[0x23, 0x21], [0xCF, 0xFA, 0xED, 0xFE], [0xCE, 0xFA, 0xED, 0xFE],
                                              [0xCA, 0xFE, 0xBA, 0xBE], [0xCA, 0xFE, 0xBA, 0xBF]]
    // ponytail: every Finder alias asks; resolve it and judge where it leads if that proves noisy. Pre-10.6 aliases have no such header.
    private static let alias = Array("book".utf8) + [0, 0, 0, 0] + Array("mark".utf8)

    /// Why opening this path needs a yes, or nil for an ordinary file, folder or installed app.
    private static func risk(_ path: String, home: String) -> String? {
        func inside(_ folders: [String]) -> Bool {
            folders.contains { folder in
                let root = real(folder.hasPrefix("~/") ? home + folder.dropFirst() : folder, home: home)
                return (path + "/").lowercased().hasPrefix((root + "/").lowercased())
            }
        }
        let name = path.split(separator: "/").last.map(String.init) ?? ""
        let ext = ending(name)
        if ext == ".app", inside(trustedApps) { return nil }
        // A program with no extension, or a version for one (tool-1.2), runs in Terminal. Other files can be
        // marked executable and still be documents (everything on a USB stick is), so those count only if
        // they start like a program.
        let file = peek(path)
        let versionLike = ext.isEmpty || (ext.dropFirst().first?.isNumber ?? false)
        let program = file.head.map { head in programs.contains { head.starts(with: $0) } } ?? false
        if isProgram(name) || (file.executable && (versionLike || program)) {
            return tr("It can run or install something.", "Это может что-то запустить или установить.")
        }
        guard let head = file.head else { return tr("I can't read it to check what it is.", "Я не могу прочитать его и проверить, что это.") }
        if head.starts(with: alias) { return tr("It's an alias, so it can open something else.", "Это псевдоним: он может открыть что-то другое.") }
        if path == real(home, home: home) || inside(usual) { return nil }
        return tr("It's outside your usual folders.", "Это за пределами ваших обычных папок.")
    }

    /// Whether a file is marked executable, and its first bytes. `head` is nil when they cannot be
    /// read, and empty for a folder or a file that is not there.
    private static func peek(_ path: String) -> (executable: Bool, head: [UInt8]?) {
        #if os(Windows)
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), !isFolder.boolValue else { return (false, []) }
        let executable = false
        #else
        var info = stat()
        guard stat(path, &info) == 0 else { return (false, errno == ENOENT || errno == ENOTDIR ? [] : nil) }
        guard info.st_mode & 0o170000 == 0o100000 else { return (false, []) }   // not a regular file
        let executable = info.st_mode & 0o111 != 0
        #if canImport(Darwin)
        // Still in iCloud (a size, but nothing on disk): reading it would wait for the download.
        if info.st_size > 0, info.st_blocks == 0 { return (executable, nil) }
        #endif
        #endif
        guard let handle = FileHandle(forReadingAtPath: path) else { return (executable, nil) }
        defer { try? handle.close() }
        do { return (executable, Array(try handle.read(upToCount: 12) ?? Data())) }   // nil is an empty file, not a failure
        catch { return (executable, nil) }
    }
}
