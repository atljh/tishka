import Foundation

/// Which app someone meant: "chrome" is Google Chrome, "vs code" Visual Studio Code, "notions" Notion.
public enum AppMatch {
    /// The first tier with any match wins; inside a tier the shortest name does ("chrome" is Google
    /// Chrome, not Chrome Remote Desktop), and among equals the one listed first.
    ///  1. the same name, punctuation and spaces aside
    ///  2. the name starts with what was said, or ends with it at a word ("code" is Visual Studio Code, not Xcode)
    ///  3. one word of the name is what was said
    ///  4. a slip of the tongue: one letter off from five letters, two from eight
    public static func pick<T>(_ said: String, among candidates: [(name: String, value: T)]) -> T? {
        let want = spoken[flat(said)] ?? flat(said)
        guard !want.isEmpty, !pointing.contains(want) else { return nil }
        let all = candidates.map { (flat: flat($0.name), words: words($0.name), value: $0.value) }
        func first(_ fits: ((flat: String, words: [String], value: T)) -> Bool) -> T? {
            all.enumerated().filter { fits($0.element) }
                .min { ($0.element.flat.count, $0.offset) < ($1.element.flat.count, $1.offset) }?.element.value
        }
        return first { $0.flat == want }
            ?? first { $0.flat.hasPrefix(want) || ($0.flat.hasSuffix(want) && $0.words.contains(where: want.hasPrefix)) }
            ?? first { $0.words.contains(want) }
            ?? (want.count >= 5 ? first { edits($0.flat, want) <= (want.count >= 8 ? 2 : 1) } : nil)
    }

    /// "Close it" points at something that only a model can work out. No app is called that, though iTerm begins with it.
    private static let pointing: Set<String> = ["it", "this", "that", "them", "these", "those", "all", "everything",
                                                "это", "этот", "эту", "эти", "все", "его", "ее", "их"]

    /// What people say, for the names no rule above can reach. Apple's own apps answer to their
    /// Russian names whatever language the system is in.
    private static let spoken = [
        "vscode": "visualstudiocode", "settings": "systemsettings", "preferences": "systemsettings", "iterm": "iterm2",
        "настройки": "systemsettings", "системныенастройки": "systemsettings", "сафари": "safari", "хром": "googlechrome",
        "почта": "mail", "почту": "mail", "заметки": "notes", "календарь": "calendar", "калькулятор": "calculator",
        "терминал": "terminal", "музыка": "music", "музыку": "music", "сообщения": "messages", "фото": "photos",
        "карты": "maps", "напоминания": "reminders", "файндер": "finder", "контакты": "contacts", "погода": "weather",
        "погоду": "weather", "часы": "clock", "книги": "books", "диктофон": "voicememos", "телеграм": "telegram",
    ]

    static func flat(_ text: String) -> String {
        String(RiskWords.fold(text).filter { $0.isLetter || $0.isNumber })
    }

    private static func words(_ text: String) -> [String] {
        RiskWords.fold(text).split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    /// Letters to change, add or drop to turn one word into the other.
    static func edits(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 0..<a.count {
            var next = [i + 1]
            for j in 0..<b.count {
                next.append(min(row[j + 1] + 1, next[j] + 1, row[j] + (a[i] == b[j] ? 0 : 1)))
            }
            row = next
        }
        return row[b.count]
    }
}

/// Every app on this Mac, read fresh each time so a new install counts at once.
public enum InstalledApps {
    public static func roots(home: String) -> [String] {
        ["/Applications", home + "/Applications", "/System/Applications", "/System/Library/CoreServices/Applications"]
    }

    /// App name and bundle path, the first hit per name winning. Looks two folders deep
    /// (Utilities, Setapp, vendor folders) and skips hidden ones.
    public static func scan(_ roots: [String], depth: Int = 2) -> [(name: String, value: String)] {
        var found: [(name: String, value: String)] = []
        var seen: Set<String> = []
        func scan(_ folder: String, _ depth: Int) {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return }
            for name in names.sorted() {
                let full = folder + "/" + name
                if name.hasSuffix(".app") {
                    if seen.insert(String(name.dropLast(4))).inserted { found.append((String(name.dropLast(4)), full)) }
                } else if depth > 0, !name.hasPrefix(".") {
                    var isFolder: ObjCBool = false
                    if FileManager.default.fileExists(atPath: full, isDirectory: &isFolder), isFolder.boolValue { scan(full, depth - 1) }
                }
            }
        }
        for root in roots { scan(root, depth) }
        return found
    }
}
