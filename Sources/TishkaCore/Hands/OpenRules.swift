import Foundation

/// What `open` was asked for.
enum OpenTarget: Sendable, Equatable {
    /// A web or mail link.
    case url(String)
    /// A file or a folder, fully resolved.
    case path(String)
    /// An app by name, still to be found.
    case app(String)
}

/// What a target means, and whether opening a path needs a yes first. The gate and the opener both
/// read it here, so they cannot disagree about where `open` goes.
enum OpenRules {
    /// - Parameter home: the user's home folder (tests pass their own).
    static func target(_ text: String, home: String) -> OpenTarget {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = t.first, first == "\"" || first == "'" { t.removeFirst() }
        if let last = t.last, last == "\"" || last == "'" { t.removeLast() }
        let lower = t.lowercased()
        // Only these are links. Any other scheme is an odd path or an app nobody has.
        if lower.hasPrefix("http:") || lower.hasPrefix("https:") || lower.hasPrefix("mailto:") { return .url(t) }
        if lower.hasPrefix("www.") || address.matches(t) { return .url("https://" + t) }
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

    /// "github.com", as people say it. Only with endings that are rare in names of files: "readme.md" and "run.sh" could be addresses too.
    private static let address = HandsPattern(#"^(?:[\p{L}\d](?:[\p{L}\d-]*[\p{L}\d])?\.)+(?:com|org|net|edu|gov|io|ai|dev|tv|me|info|eu|uk|de|fr|es|it|pl|bg|ua|by|kz|ru|su|рф)(?:/\S*)?$"#)

    /// What people call by its name, and what has no app on most Macs. An app of that name comes first.
    static let sites: [String: String] = [
        "youtube": "https://www.youtube.com", "ютуб": "https://www.youtube.com", "ютьюб": "https://www.youtube.com", "ютюб": "https://www.youtube.com",
        "google": "https://www.google.com", "гугл": "https://www.google.com", "gmail": "https://mail.google.com", "джимейл": "https://mail.google.com",
        "googlemaps": "https://www.google.com/maps", "гуглкарты": "https://www.google.com/maps", "googledrive": "https://drive.google.com", "гуглдиск": "https://drive.google.com",
        "googledocs": "https://docs.google.com", "гуглдокументы": "https://docs.google.com", "googletranslate": "https://translate.google.com", "переводчик": "https://translate.google.com",
        "github": "https://github.com", "гитхаб": "https://github.com", "wikipedia": "https://www.wikipedia.org", "википедию": "https://ru.wikipedia.org",
        "reddit": "https://www.reddit.com", "реддит": "https://www.reddit.com", "twitter": "https://x.com", "твиттер": "https://x.com",
        "instagram": "https://www.instagram.com", "инстаграм": "https://www.instagram.com", "facebook": "https://www.facebook.com", "фейсбук": "https://www.facebook.com",
        "linkedin": "https://www.linkedin.com", "netflix": "https://www.netflix.com", "нетфликс": "https://www.netflix.com", "amazon": "https://www.amazon.com",
        "chatgpt": "https://chatgpt.com", "чатгпт": "https://chatgpt.com", "claude": "https://claude.ai", "клод": "https://claude.ai",
        "yandex": "https://ya.ru", "яндекс": "https://ya.ru", "вконтакте": "https://vk.com", "вк": "https://vk.com",
    ]

    /// The page of System Settings that is called that: "sound settings", «настройки звука». Two are asked for by their bare names.
    static func settings(_ name: String) -> String? {
        var words = AppMatch.words(name)
        let all = words.count
        words.removeAll { ["settings", "preferences", "настройки", "системные"].contains($0) }
        let page = words.joined()
        guard words.count < all || ["wifi", "bluetooth", "вайфай", "блютуз"].contains(page) else { return nil }
        return pages[page].map { settingsPage + $0 }
    }
    private static let settingsPage = "x-apple.systempreferences:com.apple."
    private static let pages: [String: String] = [
        "Sound-Settings.extension": "sound audio звука звук", "BluetoothSettings": "bluetooth блютуз блютуза", "wifi-settings-extension": "wifi вайфай вайфая",
        "Network-Settings.extension": "network сети сеть", "Displays-Settings.extension": "display displays monitor screen экрана дисплея монитора",
        "Battery-Settings.extension": "battery батареи аккумулятора", "Keyboard-Settings.extension": "keyboard клавиатуры", "Mouse-Settings.extension": "mouse мыши мышки",
        "Trackpad-Settings.extension": "trackpad трекпада тачпада", "Notifications-Settings.extension": "notification notifications уведомлений",
        "Wallpaper-Settings.extension": "wallpaper обоев", "Appearance-Settings.extension": "appearance оформления темы",
        "settings.PrivacySecurity.extension": "privacy security privacysecurity конфиденциальности безопасности приватности",
        "Accessibility-Settings.extension": "accessibility универсальногодоступа", "Desktop-Settings.extension": "dock desktop desktopdock дока рабочегостола",
        "Lock-Screen-Settings.extension": "lockscreen экранаблокировки", "Focus-Settings.extension": "focus фокусирования", "systempreferences.GeneralSettings": "general основные",
        "Software-Update-Settings.extension": "softwareupdate update обновления обновлений", "settings.Storage": "storage хранилища",
        "Date-Time-Settings.extension": "date time datetime даты времени", "Localization-Settings.extension": "language languageregion языка",
        "Print-Scan-Settings.extension": "printer printers принтера принтеров", "LoginItems-Settings.extension": "loginitems автозапуска",
    ].reduce(into: [:]) { pages, page in
        for name in page.value.split(separator: " ") { pages[String(name)] = page.key }
    }

    private static let folders = [
        "desktop": "Desktop", "documents": "Documents", "downloads": "Downloads", "applications": "Applications",
        "pictures": "Pictures", "movies": "Movies",   // and Music is the app
        "рабочий стол": "Desktop", "документы": "Documents", "загрузки": "Downloads", "изображения": "Pictures", "картинки": "Pictures",
    ]

    /// The path with every symlink and `..` followed, as the system would. A part that does not
    /// exist is only tidied, on top of wherever its closest existing folder really is. A path
    /// that does not start at the root starts at the home folder.
    static func real(_ path: String, home: String) -> String {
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
    /// where it leads and how long it is. A mailto: link only makes a draft, a page of the settings only shows itself, and the
    /// front page of a site in the list above says nothing to anybody.
    static func link(_ url: String) -> Verdict {
        if url.lowercased().hasPrefix("mailto:") || url.hasPrefix(settingsPage) || sites.values.contains(url) { return .allow }
        let host = URL(string: url)?.host.flatMap { hostName.matches($0) ? $0 : nil }
        return .decide(description: "open a web page on \(host ?? "an unreadable host") (the address is \(url.count) characters long)",
                       fallback: tr("Open \(url.named)?", "Открыть \(url.named)?"))
    }
    private static let hostName = HandsPattern(#"^[a-z0-9.-]{1,80}$"#)

    /// The check for a path already resolved by `target`: the very one that gets opened. It lists what is free: a plain
    /// document with the app every document of its kind opens with, a folder, and an installed app.
    /// - Parameter opener: nil when nobody can tell which app would open it.
    static func check(path: String, home: String, opener: HandsOpener?) -> Verdict {
        func inside(_ folders: [String]) -> Bool {
            folders.contains { (path + "/").hasPrefix(real($0, home: home) + "/") }
        }
        let root = real(home, home: home) + "/"
        let shown = (path.hasPrefix(root) ? "~/" + path.dropFirst(root.count) : path).named   // whoever made the file chose its name
        let ending = URL(fileURLWithPath: path, isDirectory: false).pathExtension.lowercased()
        if ending == "app" {
            return inside(trustedApps) && approved(path) ? .allow
                : .ask(tr("Open \(shown)? It can run or install something.", "Открыть \(shown)? Это может что-то запустить или установить."))
        }
        guard let opener else {
            return .ask(tr("Open \(shown)? I can't tell which app would open it.", "Открыть \(shown)? Я не знаю, какое приложение это откроет."))
        }
        if opener.usual, opener.folder || documents.contains(ending), path + "/" == root || inside(usual) { return .allow }
        return .ask(tr("Open \(shown) with \(opener.name)?", "Открыть \(shown) в \(opener.name)?"))
    }

    static let documents: Set<String> = [
        "pdf", "txt", "rtf", "csv", "docx", "xlsx", "pptx", "pages", "numbers", "key", "epub", "png", "jpg", "jpeg", "gif", "heic", "webp",
        "tif", "tiff", "bmp", "mp3", "m4a", "wav", "aac", "aif", "aiff", "flac", "mp4", "m4v", "mov",
    ]
    /// The system's folders, and those of the home folder. Not all of /System: /System/Volumes/Data is the whole user disk.
    /// Safari really lives in Cryptexes.
    private static let trustedApps = ["/Applications", "/System/Applications", "/System/Library", "/System/Cryptexes", "/System/Volumes/Preboot/Cryptexes", "Applications"]
    private static let usual = ["/Applications", "/System/Applications", "Desktop", "Documents", "Downloads", "Applications", "Pictures", "Music", "Movies", "Public",
                                "Library/Mobile Documents/com~apple~CloudDocs"]

    /// Whether the user has opened this app before, or it never came from the web: what did is marked, and stays marked
    /// wherever it is moved, until he agrees to open it.
    private static func approved(_ path: String) -> Bool {
        #if canImport(Darwin)
        var mark = [UInt8](repeating: 0, count: 256)
        let size = getxattr(path, "com.apple.quarantine", &mark, mark.count, 0, 0)
        guard size >= 0 else { return errno == ENOATTR || errno == ENOENT }
        let flags = String(decoding: mark[..<size], as: UTF8.self).prefix { $0 != ";" }
        return Int(flags, radix: 16).map { $0 & 0x40 != 0 } ?? false
        #else
        return true
        #endif
    }
}
