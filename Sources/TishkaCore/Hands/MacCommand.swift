import Foundation

/// Quick Mac commands that need no model: "lock the screen", "dark mode", "what's on port 3000",
/// "pause the music", and the same in Russian.
public enum MacCommand: Sendable, Equatable {
    case lock, screenText, screenCode, sleepDisplay, emptyTrash, eject
    case dark, light, toggleDark, hideIcons, showIcons, desktop
    case music(Music)
    case sound(Sound)
    /// The window in front.
    case place(WindowPlace)
    case port(Int)
    case stopPort(Int)

    public enum Music: String, Sendable, Equatable { case play, pause, next, previous }
    /// How loud the Mac is; a level is in hundredths.
    public enum Sound: Sendable, Equatable { case louder, quieter, off, on, level(Int) }

    /// May stand in a row with others. The rest end what he is at, ask, or have something to tell.
    var joins: Bool {
        switch self {
        case .lock, .screenText, .screenCode, .sleepDisplay, .emptyTrash, .port, .stopPort: false
        default: true
        }
    }

    /// nil: not one of them. "stop" alone is deliberately none (it may be meant for Tishka), and a
    /// port outside 1...65535 is no command at all.
    public static func match(_ text: String) -> MacCommand? {
        let t = bare(text).lowercased().replacingOccurrences(of: "ё", with: "е")
        for (pattern, make) in rules {
            guard let groups = pattern.groups(t) else { continue }
            return make(groups.dropFirst().compactMap { $0 }.first)
        }
        return nil
    }

    /// What he was asked, without his name and "please" before it, nor the "and then" of somebody who goes on. «Можешь закрыть»
    /// is «закрой», and the recogniser writes the one for the other as well.
    static func asked(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let hello = lead.group(0, in: t), !hello.isEmpty { t.removeFirst(hello.count) }
        let verb = t.prefix { $0.isLetter }
        if !t.hasSuffix("?") || text.lowercased().contains("можешь"), let order = orders[verb.lowercased()] { t.replaceSubrange(verb.startIndex..<verb.endIndex, with: order) }
        return t
    }
    /// What people tell him to do in Russian, and the same as a dictionary has it.
    static let orders = [
        "нажать": "нажми", "кликнуть": "кликни", "щёлкнуть": "щёлкни", "щелкнуть": "щелкни", "тапнуть": "тапни", "ткнуть": "ткни", "выбрать": "выбери", "открыть": "открой", "запустить": "запусти",
        "перейти": "перейди", "переключиться": "переключись", "вернуться": "вернись", "зайти": "зайди", "закрыть": "закрой", "выйти": "выйди", "прокрутить": "прокрути", "пролистать": "пролистай",
        "ввести": "введи", "напечатать": "напечатай", "впечатать": "впечатай", "написать": "напиши", "записать": "запиши", "найти": "найди", "поискать": "поищи", "загуглить": "загугли",
        "создать": "создай", "сделать": "сделай", "поставить": "поставь", "включить": "включи", "выключить": "выключи", "отключить": "отключи", "сохранить": "сохрани", "скопировать": "скопируй",
        "вставить": "вставь", "вырезать": "вырежи", "выделить": "выдели", "удалить": "удали", "отправить": "отправь", "отменить": "отмени", "обновить": "обнови", "показать": "покажи",
        "скрыть": "скрой", "спрятать": "спрячь", "убрать": "убери", "свернуть": "сверни", "развернуть": "разверни", "переместить": "перемести", "передвинуть": "передвинь", "сдвинуть": "сдвинь",
        "увеличить": "увеличь", "уменьшить": "уменьши", "прибавить": "прибавь", "убавить": "убавь", "добавить": "добавь", "остановить": "останови", "пропустить": "пропусти",
        "заблокировать": "заблокируй", "очистить": "очисти", "перенести": "перенеси", "перетащить": "перетащи", "переключить": "переключи", "стереть": "сотри",
        "вруби": "включи", "врубить": "включи", "выруби": "выключи", "вырубить": "выключи",
    ]

    /// Nor "please" and a full stop behind it. Nothing, if it only asks: «удалить весь текст?»
    static func bare(_ text: String) -> String {
        var t = asked(text)
        if orders[t.prefix { $0.isLetter }.lowercased()] != nil { return "" }   // or it would be an order by now
        while let last = t.last, ".!?".contains(last) { t.removeLast() }
        if let polite = trailingPlease.group(0, in: t) { t.removeLast(polite.count) }
        return t
    }

    private static let name = AppInfo.name.lowercased()
    private static let lead = HandsPattern("^(?:hey \(name),?\\s*|please\\s+|can you\\s+|\(name),?\\s*|эй,? тишка,?\\s*|тишка,?\\s*|пожалуйста,?\\s+|(?:ты )?можешь\\s+"
        + "|(?:and|then|now|и|а|затем|потом|теперь|дальше),?\\s+)")
    private static let trailingPlease = HandsPattern(#",?\s+(?:please|пожалуйста)$"#)

    private static func port(_ make: @escaping @Sendable (Int) -> MacCommand) -> @Sendable (String?) -> MacCommand? {
        { $0.flatMap { Int($0) }.flatMap { (1...65535).contains($0) ? make($0) : nil } }
    }
    private static func just(_ command: MacCommand) -> @Sendable (String?) -> MacCommand? { { _ in command } }

    /// What sends a window somewhere.
    static let moves = (en: "put|move|place|snap|tile|send|push", ru: "поставь|перемести|передвинь|сдвинь|подвинь|двигай|прижми|отправь|помести|перенеси|перетащи")
    private static let window = (en: "(?:(?:the|this|my) )?window", ru: "(?:это |текущее )?окно")
    private static let side = (en: "(left|right|top|bottom)(?: (?:half|side|edge))?(?: of (?:the|my) screen)?",
                               ru: #"(?:(?:на|в|к) )?(влево|налево|вправо|направо|наверх|вверх|вниз|(?:лев|прав)(?:ую|ой|ый|ому)|(?:верхн|нижн)(?:юю|ей|ий|ему))(?: (?:половину|сторону|часть|край|краю))?(?: экрана)?"#)

    /// The first rule that matches wins.
    private static let rules: [(HandsPattern, @Sendable (String?) -> MacCommand?)] = [
        (HandsPattern(#"^lock (?:the |my )?(?:screen|mac|computer)$|^(?:заблокируй|заблокировать|блокируй) (?:экран|мак|компьютер)$"#), just(.lock)),
        (HandsPattern(#"^(?:copy|grab) (?:the |all the |all )?text (?:on|from) (?:the |my )?screen$|^(?:скопируй|копируй|возьми) (?:весь )?текст (?:с|на) экран[ае]$"#), just(.screenText)),
        (HandsPattern(#"^(?:read|scan) (?:the |this )?(?:qr(?: code)?|barcode)(?: on (?:the |my )?screen)?$"#
            + #"|^(?:прочитай|считай|отсканируй|сканируй) (?:этот )?(?:qr[- ]?код|куар[- ]?код|штрих[- ]?код)(?: (?:с|на) экран[ае])?$"#), just(.screenCode)),
        (HandsPattern(#"^(?:sleep|turn off) (?:the |my )?(?:display|screen)$|^(?:усыпи|выключи|погаси) (?:экран|дисплей)$"#), just(.sleepDisplay)),
        (HandsPattern(#"^empty (?:the |my )?(?:trash|bin)$|^(?:очисти|очистить|опустоши) корзину$"#), just(.emptyTrash)),
        (HandsPattern(#"^eject (?:all|everything|all (?:the )?(?:disks|drives))$|^(?:извлеки|извлечь) (?:все|все диски|все накопители)$"#), just(.eject)),
        (HandsPattern(#"^(?:turn on |switch to |use )?dark mode(?: on)?$|^(?:включи |поставь |сделай )?темн(?:ая тема|ую тему|ый режим|ое оформление)$"#), just(.dark)),
        (HandsPattern(#"^(?:turn on |switch to |use )?light mode(?: on)?$|^turn off dark mode$"#
            + #"|^(?:включи |поставь |сделай )?светл(?:ая тема|ую тему|ый режим|ое оформление)$|^(?:выключи|отключи) темн(?:ую тему|ый режим)$"#), just(.light)),
        (HandsPattern(#"^toggle dark mode$|^(?:переключи|смени) (?:тему|оформление|темн(?:ую тему|ый режим))$"#), just(.toggleDark)),
        (HandsPattern(#"^(?:hide|clean up) (?:the |my )?desktop(?: icons)?$|^(?:скрой|спрячь|убери) (?:значки|иконки)(?: (?:с|на) рабоче(?:го|м) стол[ае])?$"#), just(.hideIcons)),
        (HandsPattern(#"^show (?:the |my )?desktop icons$|^(?:покажи|верни) (?:значки|иконки)(?: (?:с|на) рабоч(?:его|ем|ий) стола?е?)?$"#), just(.showIcons)),
        // "The window on the right" only says which one is meant, and "it" is a window only where one has just been opened (InstantCommand).
        (HandsPattern(#"^(?:\#(moves.en)) \#(window.en) (?:over )?(?:(?:to|on|in|at) the )?\#(side.en)$|^\#(window.en) (?:to the )?\#(side.en)$"#
            + #"|^(?:snap|tile) (?:to the )?(left|right)$|^(left|right|top|bottom) half(?: of the screen)?$"#
            + #"|^(?:\#(moves.ru)) \#(window.ru) (?:\#(side.ru)|(слева|справа|сверху|снизу))$|^\#(window.ru) \#(side.ru)$"#
            + #"|^(?:на |в )?((?:лев|прав|верхн|нижн)(?:ая|яя|ую|юю)) половин[ау](?: экрана)?$"#), { $0.flatMap(WindowPlace.init(said:)).map { .place($0) } }),
        (HandsPattern(#"^maximi[sz]e(?: \#(window.en))?$|^(?:make \#(window.en) )?fill the screen$|^(?:разверни|раскрой)(?: \#(window.ru))?$"#), just(.place(.full))),
        (HandsPattern(#"^cent(?:er|re) \#(window.en)(?: on (?:the|my) screen)?$|^(?:\#(moves.en)) \#(window.en) in the (?:middle|cent(?:er|re))(?: of the screen)?$"#
            + #"|^(?:(?:\#(moves.ru)) )?\#(window.ru) (?:по центру|в центр|посередине)(?: экрана)?$"#), just(.place(.center))),
        (HandsPattern(#"^show (?:me )?(?:the |my )?desktop$|^(?:minimi[sz]e|hide) (?:everything|all(?: (?:the |my )?(?:windows|apps))?)$"#
            + #"|^(?:bring|get) (?:all )?(?:the |my )?windows back$|^bring back (?:all )?(?:the |my )?windows$"#
            + #"|^(?:покажи|показать) (?:мне )?рабочий стол$|^(?:сверни|свернуть|скрой|спрячь) все(?: окна| программы| приложения)?$|^верни (?:все )?окна(?: обратно| назад)?$"#), just(.desktop)),
        (HandsPattern(#"^(?:pause(?: the)?(?: music| song| spotify)?|(?:stop|turn off)(?: the)? (?:music|song|spotify))$"#
            + #"|^(?:пауза|(?:поставь )?(?:(?:музыку|песню|трек) )?на паузу(?: музыку| песню| трек)?|(?:останови|приостанови|выключи|отключи) (?:музыку|песню|трек))$"#), just(.music(.pause))),
        (HandsPattern(#"^(?:play|resume)(?: the)?(?: music| song| spotify)?$|^(?:играй|(?:включи|поставь) музыку|продолжи(?: музыку| песню)?|воспроизведи(?: музыку)?)$"#), just(.music(.play))),
        (HandsPattern(#"^(?:next|skip)(?: (?:song|track))?$|^skip (?:this )?(?:song|track)$"#
            + #"|^(?:включи |поставь )?(?:следующ(?:ая|ий|ую)(?: песн[яю]| трек)?|друг(?:ую|ой) (?:песню|трек))$|^пропусти$|^(?:пропусти|переключи) (?:(?:эту )?песню|(?:этот )?трек)$"#), just(.music(.next))),
        (HandsPattern(#"^previous(?: (?:song|track))?$|^(?:go )?back a (?:song|track)$|^(?:включи |поставь )?предыдущ(?:ая|ий|ую)(?: песн[яю]| трек)?$|^верни предыдущ(?:ую песню|ий трек)$|^(?:вернись )?на (?:песню|трек) назад$"#), just(.music(.previous))),
        (HandsPattern(#"^(?:turn (?:it|the (?:volume|sound|music)) up|turn up the (?:volume|sound|music)|volume up|(?:make it )?louder)(?: a (?:bit|little))?$"#
            + #"|^(?:сделай )?(?:звук |музыку )?(?:немного |чуть(?:-чуть)? )?(?:по)?громче(?: звук| музыку)?$|^прибавь(?: звука?| громкост[ьи])?$|^увеличь (?:звук|громкость)$"#), just(.sound(.louder))),
        (HandsPattern(#"^(?:turn (?:it|the (?:volume|sound|music)) down|turn down the (?:volume|sound|music)|volume down|(?:make it )?quieter)(?: a (?:bit|little))?$"#
            + #"|^(?:сделай )?(?:звук |музыку )?(?:немного |чуть(?:-чуть)? )?(?:по)?тише(?: звук| музыку)?$|^убавь(?: звука?| громкост[ьи])?$|^уменьши (?:звук|громкость)$"#), just(.sound(.quieter))),
        (HandsPattern(#"^mute(?: the (?:sound|volume|mac|speakers?))?$|^turn off the sound$|^(?:turn )?(?:the )?sound off$|^(?:выключи|отключи|убери|без) звука?$"#), just(.sound(.off))),
        (HandsPattern(#"^unmute(?: the (?:sound|volume|mac|speakers?))?$|^turn on the sound$|^(?:turn )?(?:the )?sound (?:back )?on$|^(?:включи|верни) звук(?: обратно| назад)?$"#), just(.sound(.on))),
        (HandsPattern(#"^(?:(?:full|maximum|max) volume|volume to the max(?:imum)?|(?:полная|максимальная) громкость)$"#), just(.sound(.level(100)))),
        (HandsPattern(#"^(half) volume$|^(?:(?:set|turn) )?(?:the )?volume (?:to |at )?([^\s%]+)(?: ?%| percent)?$|^(?:поставь |сделай )?(?:громкость|звук) (?:на )?([^\s%]+)(?: ?%| процент(?:а|ов)?)?$"#),
         { $0.flatMap { ["half": 50, "половину": 50, "минимум": 0, "максимум": 100, "полную": 100, "всю": 100][$0] ?? SpokenName.number($0) }.flatMap { (0...100).contains($0) ? .sound(.level($0)) : nil } }),
        (HandsPattern(#"^(?:what'?s|what is|who'?s) (?:running )?on port (\d{1,5})$|^(?:что|кто)(?: работает| запущено| слушает| висит)? на порту (\d{1,5})$"#), port { .port($0) }),
        (HandsPattern(#"^(?:kill|stop|free) (?:whatever'?s on |the process on )?port (\d{1,5})$"#
            + #"|^(?:убей|останови|освободи|заверши) (?:процесс на |то,? что на )?порт[уе]? (\d{1,5})$"#), port { .stopPort($0) }),
    ]
}

/// A process listening on a TCP port.
public struct PortListener: Sendable, Equatable {
    public var pid: Int32
    public var name: String
    public var user: String
    public init(pid: Int32, name: String, user: String) { self.pid = pid; self.name = name; self.user = user }

    /// Reads `lsof -nP -iTCP:<port> -sTCP:LISTEN -FpcL`: one field per line, `p` starting a process.
    public static func parse(_ output: String) -> [PortListener] {
        var list: [PortListener] = []
        for line in output.split(separator: "\n") {
            let field = String(line.dropFirst())
            switch line.first {
            case "p": if let pid = Int32(field) { list.append(PortListener(pid: pid, name: "", user: "")) }
            case "c": if !list.isEmpty { list[list.count - 1].name = field }
            case "L": if !list.isEmpty { list[list.count - 1].user = field }
            default: break
            }
        }
        return list
    }
}
