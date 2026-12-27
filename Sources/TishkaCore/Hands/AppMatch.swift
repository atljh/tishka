import Foundation

/// Which app someone meant: "chrome" is Google Chrome, "vs code" Visual Studio Code, "notions" Notion.
public enum AppMatch {
    /// The first tier with any match wins; inside a tier the shortest name does ("chrome" is Google
    /// Chrome, not Chrome Remote Desktop), and among equals the one listed first.
    ///  1. the same name, punctuation and spaces aside
    ///  2. the name starts with what was said, or ends with it at a word ("code" is Visual Studio Code, not Xcode)
    ///  3. one word of the name is what was said
    ///  4. a slip of the tongue: one letter off from five letters, two from eight
    /// - Parameter whole: only the name itself, or its end at a word, a year or a version behind it aside. For quitting:
    ///   "close the note" is not Notes, and nothing asks before what the user said himself is done. What is spelled by its
    ///   sound may still have a slip in it: «текст эдит».
    public static func pick<T>(_ said: String, among candidates: [(name: String, value: T)], whole: Bool = false) -> T? {
        // As it was said first: Apple's apps go by their Russian names on a Mac in Russian, and by the English ones elsewhere.
        var want: String? = flat(said), heard = false, tried: Set<String> = []
        while let name = want, tried.insert(name).inserted {   // there are Cyrillic letters that no transform spells, and they come back as they were
            if let app = find(name, candidates, whole, heard) { return app }
            want = spoken[name]
            if want == nil { (want, heard) = (latin(name), true) }
        }
        return nil
    }

    /// Whether the app at `path` is called that, and not only something like it.
    static func isCalled(_ said: String, _ path: String) -> Bool {
        pick(said, among: [(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent, ())], whole: true) != nil
    }

    /// - Parameter heard: spelled by its sound, so that a part of a name says nothing: «логи» is not Logi Options, nor «диск» Disk Utility.
    private static func find<T>(_ want: String, _ candidates: [(name: String, value: T)], _ whole: Bool, _ heard: Bool) -> T? {
        guard !want.isEmpty, !pointing.contains(want) else { return nil }
        let all = candidates.map { app in
            let words = words(app.name), end = whole ? words.lastIndex { !$0.allSatisfy(\.isNumber) }.map { $0 + 1 } ?? 0 : words.count
            return (flat: words[..<end].joined(), words: words, value: app.value)
        }
        func first(_ fits: ((flat: String, words: [String], value: T)) -> Bool) -> T? {
            all.enumerated().filter { fits($0.element) }
                .min { ($0.element.flat.count, $0.offset) < ($1.element.flat.count, $1.offset) }?.element.value
        }
        return first { $0.flat == want }
            ?? (heard ? nil : first { !whole && $0.flat.hasPrefix(want) || ($0.flat.hasSuffix(want) && $0.words.contains(where: want.hasPrefix)) })
            ?? (whole || heard ? nil : first { $0.words.contains(want) })
            ?? ((heard || !whole) && want.count >= 5 ? first { edits($0.flat, want) <= (want.count >= 8 ? 2 : 1) } : nil)
    }

    /// "Close it" points at something that only a model can work out. No app is called that, though iTerm begins with it.
    static let pointing: Set<String> = ["it", "this", "that", "them", "these", "those", "all", "everything", "one",
                                                "это", "этот", "эту", "эти", "все", "его", "ее", "их", "тот", "ту"]

    /// What else a name can be looked for under, one step after the other: "почту" is Почта, and that is Mail.
    static let spoken = [
        "vscode": "visualstudiocode", "settings": "systemsettings", "preferences": "systemsettings", "iterm": "iterm2", "zoom": "zoomus",
        "настройки": "системныенастройки", "системныенастройки": "systemsettings", "сафари": "safari", "хром": "googlechrome", "гуглхром": "googlechrome",
        "почту": "почта", "почта": "mail", "заметки": "notes", "календарь": "calendar", "калькулятор": "calculator",
        "терминал": "terminal", "музыку": "музыка", "музыка": "music", "сообщения": "messages", "фото": "photos",
        "карты": "maps", "напоминания": "reminders", "файндер": "finder", "контакты": "contacts", "погоду": "погода",
        "погода": "weather", "часы": "clock", "книги": "books", "диктофон": "voicememos", "просмотр": "preview", "фейстайм": "facetime",
        "аппстор": "appstore", "вскод": "vscode", "ворд": "word", "эксель": "excel", "дискорд": "discord", "слак": "slack", "ноушен": "notion",
        "ватсап": "whatsapp", "вотсап": "whatsapp", "вайбер": "viber", "скайп": "skype", "зум": "zoom", "фотошоп": "photoshop", "файрфокс": "firefox",
        "фотографии": "photos", "словарь": "dictionary", "локатор": "findmy", "пароли": "passwords", "подкасты": "podcasts", "быстрыекоманды": "shortcuts", "заметок": "заметки",
        "записки": "stickies", "шрифты": "fontbook", "дневник": "journal", "шахматы": "chess", "телефон": "phone",
        "мониторингсистемы": "activitymonitor", "диспетчерзадач": "activitymonitor", "дисковаяутилита": "diskutility", "дисковуюутилиту": "diskutility",
        "связкаключей": "keychainaccess", "связкуключей": "keychainaccess", "редакторскриптов": "scripteditor", "видеоповторiphone": "iphonemirroring",
        "телегу": "telegram", "телега": "telegram", "тг": "telegram", "яндексбраузер": "yandex", "визуалстудиокод": "visualstudiocode", "вижуалстудиокод": "visualstudiocode", "кейноут": "keynote",
        "эдж": "edge", "клод": "claude", "чатгпт": "chatgpt", "курсор": "cursor", "стим": "steam", "телеграм": "telegram", "варп": "warp", "айтерм": "iterm",
    ]

    /// «В хроме», «из почты»: the name as it stands above, whatever its ending. Not for what is opened, where «заметку» is one note,
    /// and «контакт» and «курс» are not Contacts and Cursor.
    static func base(_ said: String) -> String {
        let name = flat(said)
        func isIt(_ key: String) -> Bool {
            let many = "ыия".contains(key.suffix(1)), stem = many || "аь".contains(key.suffix(1)) ? key.dropLast() : key[...]
            return SpokenName.isSame(key, name) && name.hasPrefix(stem) && (!many || ["", "й", "ов", "ев", "ей", "ах", "ях"].contains(name.dropFirst(stem.count)))
        }
        return spoken[name] != nil ? said : spoken.keys.filter(isIt).min() ?? said
    }

    /// By its sound: "дискорд" is diskord, and that is a slip away from Discord. nil: it is in Latin letters already.
    private static func latin(_ name: String) -> String? {
        guard name.unicodeScalars.contains(where: { (0x400...0x4FF).contains($0.value) }) else { return nil }
        return name.applyingTransform(.toLatin, reverse: false).map { flat($0.folding(options: .diacriticInsensitive, locale: nil)) }
    }

    static func flat(_ text: String) -> String {
        String(RiskWords.fold(text).filter { $0.isLetter || $0.isNumber })
    }

    static func words(_ text: String) -> [String] {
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
