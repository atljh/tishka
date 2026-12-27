import Foundation

/// A control as somebody speaks of it: "the Share button", «кнопку Сохранить», «на корзину».
public struct SpokenName: Sendable, Equatable {
    /// The closest to what was said first; after that without the words that only say what kind of thing it is.
    private let ways: [String]
    private let words: [[String]]
    /// The same on a Mac in English. The words are Russian, and which of these is written there only the screen says.
    private let english: [String]
    /// As he repeats it.
    public var said: String { ways[ways.count - 1].trimmingCharacters(in: CharacterSet(charactersIn: "\"“”„«» ")) }

    public init(_ said: String) {
        var ways = [said]
        for shorter in [Self.article, Self.kindBefore, Self.kindAfter] {
            if let rest = shorter.group(1, in: ways[ways.count - 1]) { ways.append(rest) }
        }
        (self.ways, words) = (ways, ways.map(Self.words))
        english = words.reversed().lazy.compactMap { way in
            Self.inEnglish.first { $0.said == way } ?? Self.inEnglish.first { $0.said.count == way.count && zip($0.said, way).allSatisfy(Self.isSame) }
        }.first?.names ?? []
    }
    private static let article = HandsPattern(#"^(?:the|a|an)\s+(.+)$"#)
    private static let kindBefore = HandsPattern(
        #"^(?:кнопк[уае]|клавишу|ссылк[уае]|пункт(?:\s+меню)?|вкладк[уае]|меню|галочку|флажок|переключатель|значок|иконк[уе]|строк[уе]|строчк[уе]|пол[ея]|раздел|папк[уе]|файл)\s+(.+)$"#)
    private static let kindAfter = HandsPattern(
        #"^(.+?)\s+(?:button|key|link|tab|menu(?:\s+item)?|item|check\s?box|switch|toggle|icon|option|row|field|box|section|folder|file)$"#)

    /// How far a label is from what was said: 0 for the very words, more with every word left out, then where only the
    /// endings differ, as they do in Russian, and most in another language. nil: something else is called that.
    /// - Parameter field: it is one to write in. "Search mail" is where one searches.
    public func distance(to caption: String?, field: Bool = false) -> Int? {
        let label = Self.words(caption ?? ""), flat = label.joined()
        guard !label.isEmpty else { return nil }
        return words.firstIndex { $0.joined() == flat }
            ?? words.firstIndex { $0.count == label.count && zip($0, label).allSatisfy(Self.isSame) }.map { words.count + $0 }
            ?? (english.contains { AppMatch.flat($0) == flat } ? 2 * words.count : nil)
            ?? (field && (words.contains(["search"]) || english.contains("search")) && RiskRules.isSearch(caption) ? 2 * words.count + 1 : nil)
    }

    static let inEnglish: [(said: [String], names: [String])] = """
        сохранить: save; сохранить как: save as; не сохранять: don't save; отмена: cancel; отменить: cancel, undo; повторить: redo, retry, try again; попробовать снова: try again, retry
        применить: apply; готово: done; закрыть: close; открыть: open; далее: next, continue; дальше: next, continue; назад: back, previous; вперед: forward, next; продолжить: continue
        следующий: next; предыдущий: previous; пропустить: skip, skip ad, skip ads; пропустить рекламу: skip ad, skip ads, skip; удалить: delete, remove; убрать: remove; очистить: clear
        добавить: add; создать: create, new; новый: new; новая папка: new folder; новая заметка: new note; новое сообщение: new message, compose; новое письмо: new message, compose
        новые сообщения: new messages; новые письма: new messages, new emails
        написать: compose, new message; изменить: edit, change; редактировать: edit; переименовать: rename; заменить: replace; копировать: copy; скопировать: copy
        скопировать ссылку: copy link; вставить: paste, insert; вырезать: cut; выбрать: select, choose; выбрать все: select all; печать: print; напечатать: print; распечатать: print
        поделиться: share; скачать: download; загрузить: download, upload; прикрепить: attach; обновить: refresh, update, reload; установить: install; перезапустить: restart, relaunch
        войти: sign in, log in; вход: sign in, log in; выйти: sign out, log out; зарегистрироваться: sign up, register; регистрация: sign up, register; да: yes; нет: no; ок: ok; окей: ok
        подтвердить: confirm; принять: accept, agree; принять все: accept all; отклонить: decline, reject; отклонить все: reject all, decline all; разрешить: allow; запретить: don't allow, deny
        согласиться: agree; понятно: got it; отправить: send, submit; ответить: reply; ответить всем: reply all; переслать: forward; комментарий: comment, add a comment; комментарии: comments
        подписаться: subscribe, follow; лайк: like; нравится: like; присоединиться: join; покинуть: leave; позвонить: call; завершить: finish, end; остановить: stop; играть: play
        воспроизвести: play; пауза: pause; показать: show; показать еще: show more, load more, see more; еще: more; скрыть: hide; подробнее: learn more, more info, details
        развернуть: expand; свернуть: collapse, minimize; поиск: search; найти: search, find; искать: search, find; фильтр: filter; фильтры: filters; сортировка: sort
        настройки: settings, preferences; параметры: options; профиль: profile; аккаунт: account; уведомления: notifications; сообщения: messages; чаты: chats; звонки: calls; контакты: contacts
        главная: home; домой: home; избранное: favorites, favourites, starred; история: history; истории: stories; закладки: bookmarks; загрузки: downloads; входящие: inbox; отправленные: sent; черновики: drafts
        корзина: trash, bin, cart; файл: file; файлы: files; правка: edit; вид: view; окно: window; справка: help; помощь: help; вставка: insert; формат: format
        инструменты: tools; все: all; общие: general; звук: sound; экран: display, displays; клавиатура: keyboard; сеть: network; купить: buy, buy now; оплатить: pay, pay now
        добавить в корзину: add to cart, add to bag, add to basket; оформить заказ: checkout, place order; имя: name, first name; фамилия: last name; почта: email, email address
        телефон: phone, phone number; адрес: address; город: city; сообщение: message; тема: subject; кому: to; название: title, name; заголовок: title; описание: description; дата: date
        экспортировать: export; импортировать: import; дублировать: duplicate; закрепить: pin; открепить: unpin; архивировать: archive; жирный: bold; курсив: italic; подчеркнуть: underline
        """.split { $0 == ";" || $0 == "\n" }.map { entry in
            let sides = entry.split(separator: ":").map(String.init)
            return (words(sides[0]), sides[1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        }

    /// Speech is written down with its numbers in words as often as in figures.
    private static func words(_ text: String) -> [String] { AppMatch.words(text).map { numbers[$0] ?? $0 } }
    private static let numbers = [
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9", "ten": "10",
        "ноль": "0", "один": "1", "одну": "1", "два": "2", "две": "2", "три": "3", "четыре": "4", "пять": "5", "шесть": "6", "семь": "7", "восемь": "8",
        "девять": "9", "десять": "10",
        "twenty": "20", "thirty": "30", "forty": "40", "fifty": "50", "sixty": "60", "seventy": "70", "eighty": "80", "ninety": "90", "hundred": "100",
        "двадцать": "20", "тридцать": "30", "сорок": "40", "пятьдесят": "50", "шестьдесят": "60", "семьдесят": "70", "восемьдесят": "80", "девяносто": "90", "сто": "100",
    ]
    static func number(_ word: String) -> Int? { Int(numbers[word.lowercased()] ?? word) }

    /// The same word in another case, gender or number: «корзину» is «корзина», «новую» is «новая». A verb has to be the very
    /// same, for «принять» is not «принято», and so has every word of another language.
    static func isSame(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard [a, b].allSatisfy({ word in word.unicodeScalars.allSatisfy { ("а"..."я").contains($0) } && !["ть", "ти", "ться"].contains(where: word.hasSuffix) }) else { return false }
        let stem = zip(a, b).prefix { $0 == $1 }.count, ends = (a.count - stem, b.count - stem)
        return max(ends.0, ends.1) <= 2 && (stem > 3 || stem == 3 && ends.0 == ends.1)
    }

    /// What to search a page for, to find whatever is called that: its longest word, in Russian without what may end another way.
    public var clues: [String] {
        ([said] + english).map { name in
            let word = name.split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { Self.numbers[$0.lowercased()] == nil }.max { $0.count < $1.count } ?? name
            return RiskWords.fold(word).unicodeScalars.allSatisfy { ("а"..."я").contains($0) } ? String(word.prefix(max(3, word.count - 2))) : word
        }
    }

    /// "It", «эту»: that points at something, and only a model can work out at what.
    var isPointing: Bool { ways.contains(where: Self.pointing.matches) }
    private static let pointing = HandsPattern(#"^(?:it|this|that|them|these|those|here|there|это|этот|эту|эти|н?его|н?е[её]|н?их|сюда|туда|здесь|там|на|кнопку|ссылку|клавишу|пункт|значок|иконку)$"#)
    /// "The first video", «самый дешёвый»: that is hardly written on anything.
    var isRelative: Bool { ways.contains(where: Self.relative.matches) }
    private static let relative = HandsPattern(
        #"^(?:first|second|third|last|latest|newest|best|cheapest|closest|nearest|biggest|top)\s+\S|^(?:cheapest|closest|nearest|latest|newest|best|second|third|other)(?:\s+one)?$"#
            + #"|^(?:перв(?:ый|ая|ое|ую)|втор(?:ой|ая|ое|ую)|трет(?:ий|ья|ье|ью)|последн(?:ий|яя|ее|юю)|верхн(?:ий|яя|ее|юю)|нижн(?:ий|яя|ее|юю)|ближайш\w+|лучш\w+|сам(?:ый|ая|ое|ую))(?:\s|$)"#)

    /// The key of that name, as people say it: "cmd+t", "command shift t", "down arrow", «энтер», «стрелку вниз». nil: none.
    var combo: KeyCombo? {
        for way in ways {
            if way == "+" { return KeyCombo(key: way) }
            let parts = way.lowercased().split { $0 == "+" || $0.isWhitespace }.map { Self.keys[String($0)] ?? String($0) }.filter { !["arrow", "bar"].contains($0) }
            var keys = parts.joined(separator: "+").replacingOccurrences(of: "page+", with: "page").split(separator: "+").map(String.init)
            let held = keys.prefix { KeyCombo.modifierNames[$0] != nil }.count, last = keys[held...].joined(separator: " ")
            if held > 0, let letter = Self.letters[last] { keys[held...] = [letter] } else if last.count == 1, last.unicodeScalars.contains(where: { $0.value > 0x7F }) { continue }
            // "Next" is a key as well, to those who write programs, and Fn makes other keys of them all.
            guard let key = keys.last, !["next", "prior"].contains(key), KeyCombo.modifierNames[key] == nil,
                  keys.dropLast().allSatisfy({ $0 != "fn" && KeyCombo.modifierNames[$0] != nil }) else { continue }
            if let combo = try? KeyCombo.parse(keys.joined(separator: "+")), combo.key != nil { return combo }
        }
        return nil
    }
    private static let keys = [
        "энтер": "return", "интер": "return", "эндер": "return", "ender": "return", "ввод": "return", "пробел": "space", "эскейп": "escape", "таб": "tab", "бэкспейс": "backspace", "бекспейс": "backspace",
        "стрелка": "arrow", "стрелку": "arrow", "вверх": "up", "вниз": "down", "влево": "left", "вправо": "right", "плюс": "plus", "минус": "minus", "равно": "equals",
        "команд": "cmd", "команда": "cmd", "команду": "cmd", "команды": "cmd", "команде": "cmd", "контрол": "ctrl", "контроль": "ctrl", "шифт": "shift", "альт": "alt", "опшен": "alt",
        "commandee": "cmd+e", "commando": "cmd+o",
    ]
    /// The letter behind "command", by its name in either language, or as the recogniser writes that down: "command see", «команды Ц».
    /// Not «с», which is an S to the ear and a C to the eye, nor "end", which is a key.
    private static let letters: [String: String] = {
        let names = ["a": "ay эй а", "b": "be bee би бэ бе б", "c": "see sea си цэ це ц", "d": "dee ди дэ де д", "e": "е", "f": "ef эф ф", "g": "gee джи гэ", "h": "aitch эйч аш", "i": "eye ай",
                     "j": "jay джей йот", "k": "kay кей ка к", "l": "al el ell эл эль л", "m": "em эм м", "n": "en in эн н", "o": "oh оу о", "p": "pee pea пи пэ пе п", "q": "cue queue кью ку",
                     "r": "ar are ар эр", "s": "es ess эс", "t": "tee tea ти тэ те т", "u": "you ю", "v": "vee ви вэ ве в", "w": "double_u double_you дабл_ю дабл_вэ", "x": "ex икс", "y": "why уай игрек",
                     "z": "zee zed зет зэт з"]
        return Dictionary(uniqueKeysWithValues: names.flatMap { letter, names in names.split(separator: " ").map { ($0.replacingOccurrences(of: "_", with: " "), letter) } })
    }()
    /// What the recogniser is told to listen for. In Russian it makes «команды» of «команд си» otherwise; English it hears well,
    /// and hints only confuse it there: "Quit Chrome" became "Quick Chrome".
    public static func hints(in language: String) -> [String] {
        guard language.hasPrefix("ru") else { return [] }
        return ["эй", "си", "ви", "икс", "зет", "эс", "эн", "ти", "дабл ю", "кью", "эф", "ар", "пи", "о", "эл", "кей", "цэ", "вэ", "тэ"].map { "команд \($0)" } + ["энтер", "нажми энтер", "нажми на энтер", "и нажми энтер"]
    }
}
