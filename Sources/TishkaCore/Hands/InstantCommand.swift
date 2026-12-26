import Foundation

/// Requests the hands carry out at once, with no model: "open Safari", "press Save", "new tab", "type hello", "scroll down",
/// several of them in one sentence, and the same in Russian.
public enum InstantCommand: Sendable, Equatable {
    case quit(String)
    case open(String)
    case scroll(ScrollDirection, amount: Int)
    case key(KeyCombo)
    /// What is called that in the app in front: in its windows, or in its menus, though they are closed.
    case press(String)
    /// A button that every window has and none of them names: its subrole.
    case window(String)
    /// Word for word: into the field of that name, or into what has the keyboard.
    case type(String, into: String?)
    /// What the Mac does by itself, in a row with others: "next song and volume 30".
    case mac(MacCommand)

    /// It has to be found on the screen first.
    var looks: Bool {
        switch self {
        case .press, .window, .type(_, .some): true
        default: false
        }
    }
    var byMac: MacCommand? { if case .mac(let command) = self { command } else { nil } }

    /// A sentence that is nothing but such commands, one after the other: "open Notes and press cmd+n". nil: it is none, or
    /// only a part of it is one ("open Calendar and move standup to 3"), and that is for a model.
    public static func steps(_ text: String) -> [InstantCommand]? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Where one may end and the next begin. Never inside a quotation: "type «one and press two»".
        var cuts = joint.ranges(in: text).filter { cut in text[..<cut.lowerBound].count { "\"“”„«»".contains($0) }.isMultiple(of: 2) }
        if cuts.count > 12 { cuts = [] }   // a letter, not a list of commands
        let starts = [text.startIndex] + cuts.map(\.upperBound), ends = cuts.map(\.lowerBound) + [text.endIndex]
        // From the end: the commands that follow each cut, as many as there are.
        var after: [[InstantCommand]?] = starts.map { _ in nil } + [[]]
        for first in starts.indices.reversed() {
            for last in first..<ends.count where after[first] == nil {
                guard let rest = after[last + 1], let these = match(String(text[starts[first]..<ends[last]])) else { continue }
                // "Google copy and paste": there one word is no command of its own.
                if case .open(let place)? = these.first, sought(place) != nil, last + 1 < ends.count, !text[starts[last + 1]..<ends[last + 1]].contains(" ") { continue }
                after[first] = these + rest
            }
        }
        return after[0]
    }

    /// What a sentence opens before it goes on with something that takes a model: "open Notes and write a list".
    static func opening(_ text: String) -> [InstantCommand]? {
        let text = MacCommand.asked(text)
        guard let cut = joint.ranges(in: text).first, let first = match(String(text[..<cut.lowerBound])), case .open(let place)? = first.first, sought(place) == nil else { return nil }
        return first
    }

    /// Whether a sentence is for his hands beyond doubt, by the word it begins with. Not a question; and not one that speaks
    /// of what the file about the user may tell, `me`: of something of theirs, or of somebody whose name stands in it.
    static func isForHands(_ text: String, me: String) -> Bool {
        let t = MacCommand.asked(text)
        guard byHand.matches(t), !t.contains("?") else { return false }
        if me.allSatisfy(\.isWhitespace) { return true }
        // In Russian a name ends differently from case to case.
        let names = t.split { !$0.isLetter }.dropFirst().filter { $0.count > 2 && $0.first?.isUppercase == true }.map { String($0.dropLast()) }
        return !theirs.matches(t) && !names.contains { me.localizedCaseInsensitiveContains($0) }
    }
    private static let byHand = HandsPattern(
        #"^(?!open[- ]source\b|type\s+of\b|press\s+(?:release|conference)|close\s+(?:to\b|friend|relative))"#
            + #"(?:open|launch|press|click|tap|(?:double|right|triple)[- ]click|type|scroll|close|quit|minimi[sz]e|maximi[sz]e|drag|paste"#
            + #"|turn\s+(?:on|off)|enable|disable"#
            + #"|откр(?:ой|ыть)|запуст(?:и|ить)|наж(?:ми|ать)|жми|клик(?:ни|нуть)|щ[её]лкн(?:и|уть)|тапни|ткни|введи|ввести|(?:на|в)печата(?:й|ть)"#
            + #"|прокрути(?:ть)?|пролиста(?:й|ть)|листай|промота(?:й|ть)|закр(?:ой|ыть)|сверн(?:и|уть)|разверн(?:и|уть)|включи(?:ть)?|выключи(?:ть)?"#
            + #"|отключи(?:ть)?|перетащи(?:ть)?|встав(?:ь|ить))(?:те)?\s"#)
    private static let theirs = HandsPattern(#"\b(?:my|mine|our|мо(?:й|я|[её]|ю|и|его|ей|ему|им|их)|наш\w*|сво\w+)\b"#)

    /// Whether what has been said so far is such a sentence already, so that nobody has to wait for more of it. Not where
    /// more of the same may follow, as in a text to type.
    static func isWhole(_ text: String) -> Bool {
        if MacCommand.match(text) != nil { return true }
        return !goesOn.matches(MacCommand.bare(text)) && steps(text)?.allSatisfy {
            switch $0 {
            case .type: false
            case .open(let place): sought(place) == nil
            default: true
            }
        } == true
    }
    private static let goesOn = HandsPattern(#"\b(?:and|then|or|the|an?|to|on|in|и|а|или|затем|потом|в|во|на|с|по)$"#)

    /// One of them, or a few words that take several: "press Tab three times", "new note", "Safari on the left".
    static func match(_ text: String) -> [InstantCommand]? {
        let t = MacCommand.bare(text)
        if newNote.matches(t) { return [.open("Notes"), shortcut(.command, "n")] }
        if let what = onPage.groups(t)?.dropFirst().compactMap({ $0 }).first, let words = typed(what, into: nil) { return [shortcut(.command, "f"), words] }
        if let command = MacCommand.match(text), command.joins { return [.mac(command)] }
        if let m = aside.groups(t)?.dropFirst().compactMap({ $0 }), let side = WindowPlace(said: m[1]) {
            let first: [InstantCommand] = [.open(m[0]), .mac(.place(side))]
            return m.count < 3 ? first : match(m[2]).map { first + $0 }   // nobody hears a comma between them
        }
        if let m = beside.groups(t)?.dropFirst().compactMap({ $0 }) { return [.open(m[0]), .mac(.place(.left)), .open(m[1]), .mac(.place(.right))] }
        guard let m = again.groups(t), let one = m[1].flatMap(one), one.canRepeat else { return one(text).map { [$0] } }
        let times = m[2].map { SpokenName.number($0) ?? 0 } ?? (m[3] == nil ? 3 : 2)
        return (1...20).contains(times) ? Array(repeating: one, count: times) : nil
    }
    private var canRepeat: Bool {
        switch self {
        case .key, .press, .scroll: true
        default: false
        }
    }
    private static let again = HandsPattern(#"^(.+?)\s+(?:(\S+)\s+(?:times|раза?)|(twice|дважды)|thrice|трижды)$"#)
    private static let newNote = HandsPattern(#"^(?:(?:make |create |start )?(?:a )?new note|(?:make|create|start) a note|нов(?:ая|ую) заметк[ау]|(?:создай|сделай|начни|добавь) (?:новую )?заметку)$"#)

    /// An app and where its window goes. "Press the button on the right" names no app, and "what is on the left" is a question.
    private static let aside = HandsPattern(
        #"^\#(named.en)(?:(?:open|show) )?(?:the )?"#
            + #"(?:(?:put|move|place|snap|tile) (.+?) (?:(?:to|on) the )?|(.+?) (?:to|on) the )(left|right)(?: (?:half|side))?(?: of the screen)?(?:,? (?:and )?(.+))?$"#
            + #"|^\#(named.ru)(?:(?:поставь|перемести|помести|размести|открой|покажи) )?(.+?) (слева|справа|влево|вправо|налево|направо)(?:,? (?:(?:а|и) )?(.+))?$"#)
    private static let beside = HandsPattern(
        #"^\#(named.en)(?:(?:put|open|show|place|tile|arrange) )?(?:(.+?) and (.+?) side by side|(.+?) next to (.+))$|^split (?:the )?screen (?:between |with )?(.+?) and (.+)$"#
            + #"|^\#(named.ru)(?:(?:открой|поставь|покажи|размести|расположи) )?(?:(.+?) и (.+?) (?:рядом|бок о бок)|рядом (.+?) и (.+))$"#)
    private static let named = (en: #"(?!(?:press|click|tap|hit|choose|select|type|write|scroll|look|go|turn|align|compare|what|who|which|where|it|is)\b)"#,
                                ru: #"(?!(?:наж|жм|клик|щ[её]лк|тапн|ткн|выб|введ|напеч|напиш|прокр|лист|посм|повер|срав|ид|что|кто|как|где|это)\w*)"#)

    /// Only where words are meant: "find the cheapest one on this page" takes a model.
    private static let onPage = HandsPattern(
        #"^search \#(page.en) for (.+)$|^(?:find|look for|search for) ((?:the )?(?:words?|text|phrase) .+|["“].+["”]) (?:on|in) \#(page.en)$"#
            + #"|^(?:найди|поищи) (?:на|в) \#(page.ru) (\#(page.words))$|^(?:найди|поищи) (\#(page.words)) (?:на|в) \#(page.ru)$"#)
    private static let page = (en: "(?:this|the) (?:page|document|text|note|file)", ru: "(?:эт(?:ой|ом) )?(?:странице|документе|тексте|заметке|файле)", words: #"(?:слов[оа]|фразу|текст) .+|[«"“].+[»"”]"#)

    /// A sentence that only begins like a command ("open my email to Ana") is left to the model.
    private static func one(_ text: String) -> InstantCommand? {
        // What is to be typed may end with "please".
        let asked = MacCommand.asked(text)
        if let m = typing.groups(asked), let what = m[2] ?? m[3] { return typed(what, into: m[1]) }

        let t = MacCommand.bare(text)
        if let command = fixed.first(where: { $0.0.matches(t) })?.1 { return command }
        if let m = scroll.groups(t) {
            let up = m.dropFirst().contains { $0.map { ["up", "вверх", "выше"].contains($0.lowercased()) } == true }
            return .scroll(up ? .up : .down, amount: little.matches(t) ? 2 : lot.matches(t) ? 20 : 6)
        }
        if let tab = tab.groups(t)?.dropFirst().compactMap({ $0 }).first.flatMap(key(ofTab:)) { return shortcut(.command, tab) }
        if let place = search(t) { return .open(place) }
        if let what = pressing.group(1, in: t) { return pressed(what) }
        if let menu = menu.groups(t)?.dropFirst().compactMap({ $0 }).first { return .press(menu) }
        if let app = quit.group(1, in: t) ?? quitRU.group(1, in: t), !quitStops.matches(app) { return .quit(app) }
        if let target = open.group(1, in: t) ?? openRU.group(1, in: t), !openStops.matches(target) { return .open(tail.group(1, in: target) ?? target) }
        // «Включи свет» is no app.
        if let what = turnOn.group(1, in: t), OpenRules.sites[AppMatch.flat(what)] != nil || AppMatch.spoken[AppMatch.flat(what)] != nil { return .open(what) }
        return nil
    }

    // MARK: - On the web

    /// Where the very words are searched for. nil: they point at something, or more is to be done than to search, and that only
    /// a model can work out.
    private static func search(_ t: String) -> String? {
        let said = placeFirst.groups(t).map { (words: $0[4], youtube: $0[1] ?? $0[2] ?? $0[3]) } ?? placeLast.groups(t).map { (words: $0[1], youtube: $0[2]) }
        guard let said, let words = said.words else { return nil }
        if OpenRules.sites[AppMatch.flat(t)] != nil { return t }   // "Google Maps"
        guard !points.matches(words), !(actsOnIt.matches(words) || actsOnFound.matches(words)),
              let query = words.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return (said.youtube == nil ? google : youtube) + query
    }
    /// What is searched for, if that is what the place is.
    static func sought(_ place: String) -> String? {
        [google, youtube].first(where: place.hasPrefix).flatMap { String(place.dropFirst($0.count)).removingPercentEncoding }
    }
    private static let google = "https://www.google.com/search?q=", youtube = "https://www.youtube.com/results?search_query="
    private static let there = "(?:(youtube|ютубе?|ютьюбе?|ютюбе?)|google|гугле?|интернете|сети|the web|the internet)"
    private static let placeFirst = HandsPattern(
        #"^(?:google|(?:за|по|на)гугли|search \#(there) for|(?:найди|поищи)(?: мне)? (?:в|на) \#(there)"#
            + #"|(?:open|go to|открой|зайди (?:в|на)|перейди (?:в|на)) \#(there)(?:,| and| и),?(?: then| потом)? (?:search for|look up|find|найди|поищи)(?: мне)?(?: там)?)\s+(.+)$"#)
    private static let placeLast = HandsPattern(#"^(?:(?:найди|поищи)(?: мне)?|search for|look up) (.+) (?:в|на|on) \#(there)$"#)
    private static let points = HandsPattern(#"^(?:it|this|that|these|those|them|его|е[её]|их|эт\w+)\b"#)

    /// A text without an end that goes on with something to do: "type hello and send it". Which part is the text only a model can tell.
    private static let actsOnIt = HandsPattern(andThen + "(?:send|submit|post|publish|search|save|delete|copy|select|translate|reply"
        + "|отправь|отправить|пошли|перешли|опубликуй|запости|поищи|найди|сохрани|удали|скопируй|выдели|переведи|ответь)" + #"\b"#)
    private static let actsOnFound = HandsPattern(andThen + "(?:play|watch|listen|open|click|press|choose|pick|read|show|tell|give|write|make|create|add|put|buy|order|book|download|compare|summari[sz]e"
        + "|включи|запусти|посмотри|послушай|открой|нажми|выбери|прочитай|прочти|покажи|скажи|расскажи|дай|напиши|запиши|сделай|создай|добавь|поставь|купи|закажи|скачай|сравни)" + #"\b"#)
    private static let andThen = #"(?:[,;.!]|\b(?:and|then|и|а|затем|потом))\s+(?:(?:and|then|и|а|затем|потом)\s+)*"#

    // MARK: - Pressing

    /// A key where it can be nothing else. "Delete", "home", "5" or "option 2" may be written on a button as well: that is
    /// looked for first.
    private static func pressed(_ what: String) -> InstantCommand? {
        let name = SpokenName(what), written = what.contains("+")
        guard let combo = name.combo else { return name.isPointing || written ? nil : .press(what) }
        return !written && (combo.modifiers == .option || combo.modifiers.isEmpty && onButtons.matches(combo.key ?? "")) ? .press(what) : .key(combo)
    }
    private static let pressing = HandsPattern(
        #"^(?:(?:press|click|tap|hit|choose|select)(?:\s+on)?|(?:нажми|нажать|нажимай|жми|кликни|кликнуть|щ[её]лкни|тапни|ткни|выбери|выбрать)(?:\s+(?:на|по))?)\s+(.+)$"#)
    private static let onButtons = HandsPattern(#"^(.|home|end|backspace|forwarddelete)$"#)
    private static let menu = HandsPattern(#"^open\s+(?:the\s+)?(.+?)\s+menu$|^(?:открой|открыть)\s+меню\s+(.+)$"#)

    // MARK: - Typing

    /// nil: it only says what text is meant ("my address", «этот номер», "a letter to Ana"), and that is for a model to know or to write.
    private static func typed(_ said: String, into place: String?) -> InstantCommand? {
        var text = said, field = place
        if field == nil, let m = intoField.groups(said), let what = m[1] { (text, field) = (what, m[2] ?? m[3]) }
        if let quoted = quotation.group(1, in: text) { return .type(quoted, into: field) }
        text = textItself.group(1, in: text) ?? text
        guard !described.matches(text), !actsOnIt.matches(text) else { return nil }
        // A sentence that was spoken gets a full stop of its own.
        if text.hasSuffix("."), !text.hasSuffix("..") { text.removeLast() }
        return text.isEmpty ? nil : .type(text, into: field)
    }
    private static let typing = HandsPattern(
        #"^(?:(?:in(?:to)?\s+(?:the\s+)?|в\s+(?:поле|строку|графу)\s+)(.+?)(?:\s+(?:field|box))?,?\s+(?:type|введи|напечатай|впечатай)(?::\s*|\s+)(.+)"#
            // To write is to compose, unless the very words are there.
            + #"|(?:type(?:\s+in(?!\s+(?:the|my|this)\b))?|введи|напечатай|печатай|впечатай|(?:write|напиши)(?=:?\s+(?:["“„«]|(?:the )?(?:words?|phrase)\s|(?:слов[оа]|фразу)\s)))(?::\s*|\s+)(.+))$"#)
    private static let intoField = HandsPattern(#"^(.+?)\s+(?:in(?:to)?\s+(?:the\s+)?(.+?)\s+(?:field|box)|в\s+(?:поле|строку|графу)\s+(.+?))[.!]?$"#)
    private static let quotation = HandsPattern(#"^["“„«](.+)["”“»][.!]?$"#)
    private static let textItself = HandsPattern(#"^(?:the\s+(?:text|words?|phrase):?|(?:text|words?|phrase|текст):|(?:слов[оа]|фразу):?)\s+(.+)$"#)
    private static let described = HandsPattern(
        #"^(?:my|your|his|her|their|our|this|that|these|those|the|it|them|some|in|into|on|today'?s|current"#
            + #"|мо[йеёяию]|сво[йеёяию]|наш\w*|ваш\w*|его|е[её]|их|эт\w+|тот|та|то|те|ту|в|во|на|сюда|туда|сегодняшн\w+|текущ\w+|текст"#
            + #"|an? (?:\w+ )?(?:letter|e-?mail|message|reply|answer|note|list|summary|text|poem|story|joke|sentence|paragraph)"#
            + #"|(?:\w+(?:ый|ий|ой|ое|ую) )?(?:письмо|сообщение|ответ|список|стих\w*|рассказ|анекдот|пост|заметку|отч[её]т))\b"#
            + #"|^(?:password|passcode|login|code|name|address|email|date|time|пароль|логин|код|имя|фамилию|адрес|почту|дату|время|номер|документ|файл|страницу|письмо)\W*$"#)

    // MARK: - Everything else

    private static let quit = HandsPattern(#"^(?:close|quit|exit)\s+(?:the\s+)?(.+?)(?:\s+app)?$"#)
    private static let quitRU = HandsPattern(#"^(?:закрой|закрыть|выйди из|выйти из|заверши|завершить)\s+(?:приложение\s+|программу\s+)?(.+)$"#)
    private static let quitStops = HandsPattern(#"\b(and|then|to|in|with|tab|window|и|затем|потом|в|с|на|вкладк[уаи]|окн[оа])\b"#)
    private static let open = HandsPattern(#"^(?:open|launch|start|(?:switch|go)\s+(?:back\s+)?to)\s+(?:the\s+)?(.+)$"#)
    private static let openRU = HandsPattern(
        #"^(?:открой|открыть|запусти|запустить|(?:перейди|переключись|вернись|зайди)\s+(?:в|во|на))\s+(?:приложение\s+|программу\s+|папку\s+|сайт\s+)?(.+)$"#)
    private static let openStops = HandsPattern(#"\b(and|then|to|in|with|и|затем|потом|в|с|на|для)\b"#)
    /// "the Calculator app" is Calculator, "the Downloads folder" is Downloads.
    private static let tail = HandsPattern(#"^(.+?)\s+(?:app|folder)$"#)
    private static let turnOn = HandsPattern(#"^(?:включи|включить)\s+(.+)$"#)
    private static let scroll = HandsPattern(
        #"^(?:(?:keep )?scroll(?:ing)?(?: (?:the|this) page)?(?: (up|down))?|(up|down))(?: more| again| further)?(?: a (?:bit|little|lot))?(?: more)?$"#
            + "|^(?:(?:прокрути|прокручивай|пролистай|полистай|листай|промотай|мотай)(?: (?:эту )?страницу)?(?: \(more))*(?: (вниз|вверх|ниже|выше))?|(?:\(more) )*(вниз|вверх|ниже|выше))(?: \(more))*$")
    private static let more = "(?:ещ[её]|дальше|немного|чуть-чуть|чуть|сильно)"
    private static let little = HandsPattern("bit|little|немного|чуть"), lot = HandsPattern("lot|сильно")

    /// The key that brings up a tab: "second", "2nd", «третью», "5". A browser takes the first eight by their number, and the last by 9.
    private static func key(ofTab said: String) -> String? {
        if let n = SpokenName.number(said) { return (1...8).contains(n) ? "\(n)" : nil }
        return nth.groups(said).map { $0.dropFirst().firstIndex { $0 != nil }.map { "\($0)" } ?? "9" }
    }
    /// Not «пятница», and not "lastfm".
    private static let nth = HandsPattern(
        "^(?:(first|1st|перв..)|(second|2nd|втор..)|(third|3rd|треть.)|(fourth|4th|четв[её]рт..)|(fifth|5th|пят..)|(sixth|6th|шест..)|(seventh|7th|седьм..)|(eighth|8th|восьм..)|last|последн..)$")
    private static let tab = HandsPattern(
        #"^(?:(?:(?:go|switch) to|open|show) )?(?:the )?(?:(\S+) tab|tab (?:number )?(\S+))$"#
            + #"|^(?:(?:(?:перейди|переключись) )?(?:на|в) |открой |покажи )?(?:(\S+) вкладк[ауе]|вкладк[ауе] (?:номер )?(\S+))$"#)

    /// What has one key for it in every app, or one button on every window.
    private static let fixed: [(HandsPattern, InstantCommand)] = ([
        (#"(?:open )?(?:a )?new tab|(?:(?:открой|создай) )?нов(?:ая|ую) вкладк[ау]"#, shortcut(.command, "t")),
        (#"close (?:the |this )?(?:current )?tab|закр(?:ой|ыть) (?:эту |текущую )?вкладку"#, shortcut(.command, "w")),
        (#"reopen (?:the )?(?:last |closed )*tab|(?:верни|открой) (?:последнюю )?закрытую вкладку"#, shortcut([.command, .shift], "t")),
        (#"(?:go to )?(?:the )?next tab|следующая вкладка|(?:(?:перейди |переключись )?на )?следующую вкладку"#, shortcut(.control, "tab")),
        (#"(?:go to )?(?:the )?previous tab|предыдущая вкладка|(?:(?:перейди |переключись )?на )?предыдущую вкладку"#, shortcut([.control, .shift], "tab")),
        (#"(?:open )?(?:a )?new window|(?:(?:открой|создай) )?новое окно"#, shortcut(.command, "n")),
        (#"close (?:the |this )?(?:current )?window|закр(?:ой|ыть) (?:это |текущее )?окно"#, .window("AXCloseButton")),
        (#"minimi[sz]e(?: (?:the |this )?(?:current )?window)?|сверни(?:ть)?(?: (?:это |текущее )?окно)?"#, .window("AXMinimizeButton")),
        (#"(?:(?:enter|exit|leave|toggle|go|make (?:it|(?:the|this) window)) )?full ?screen(?: mode)?|(?:включи )?полноэкранный режим"#
            + #"|(?:(?:разверни|раскрой) )?(?:окно )?(?:(?:на|во) весь|(?:на )?полный) экран|выйди из (?:полноэкранного режима|полного экрана)"#,
         .window("AXFullScreenButton")),
        (#"mission control|show (?:me )?all (?:(?:the|my|open) )*windows|покажи все (?:открытые )?окна"#, .open("Mission Control")),
        (#"(?:go )?back|(?:(?:вернись|перейди|иди) )?назад"#, shortcut(.command, "[")),
        (#"(?:go )?forward|(?:(?:перейди|иди) )?впер[её]д"#, shortcut(.command, "]")),
        (#"(?:reload|refresh)(?: (?:the |this )?page)?|(?:обнови|обновить)(?: (?:эту )?страницу)?|перезагрузи (?:эту )?страницу"#, shortcut(.command, "r")),
        (#"zoom in|(?:увеличь|увеличить) (?:масштаб|страницу)|приблизь"#, shortcut(.command, "+")),
        (#"zoom out|(?:уменьши|уменьшить) (?:масштаб|страницу)|отдали"#, shortcut(.command, "-")),
        (#"(?:take )?(?:a )?screen ?shot|(?:сделай )?(?:скрин|скриншот|снимок экрана)|сними экран"#, shortcut([.command, .shift], "3")),
        (#"enter|return|энтер|интер|ввод"#, shortcut([], "return")), (#"escape|эскейп"#, shortcut([], "escape")), (#"space|пробел"#, shortcut([], "space")), (#"tab|таб"#, shortcut([], "tab")),
        (#"copy(?: (?:this|that|it))?|с?копир(?:уй|овать)(?: это)?"#, shortcut(.command, "c")),
        (#"paste(?: (?:this|that|it))?|встав(?:ь|ить)(?: это)?"#, shortcut(.command, "v")),
        (#"cut(?: (?:this|that|it))?|вырежи(?: это)?|вырезать(?: это)?"#, shortcut(.command, "x")),
        // "Отмена" alone is a word that stops him.
        (#"undo(?: (?:this|that|it))?|отмени(?:ть)? (?:последнее |это )?действие|верни как было"#, shortcut(.command, "z")),
        (#"redo(?: (?:this|that|it))?|(?:верни|повтори(?:ть)?) (?:последнее |это )?действие"#, shortcut([.command, .shift], "z")),
        (#"save(?: (?:this|it|(?:the |this )?(?:file|document)))?|сохрани(?:ть)?(?: (?:это|изменения|(?:этот )?(?:файл|документ)))?"#, shortcut(.command, "s")),
        (#"select (?:all|everything)(?: the text)?|(?:выдели|выделить|выбери|выбрать) (?:вс[её]|весь текст)"#, shortcut(.command, "a")),
        (#"(?:(?:scroll|go) )?(?:all the way )?(?:back )?to (?:the )?(?:very )?top(?: of the page)?"#
            + #"|(?:(?:прокрути|пролистай|листай|перейди) )?(?:в (?:самое )?начало|в самый верх|наверх|до (?:самого )?(?:верха|начала))(?: страницы)?"#,
         shortcut([], "home")),
        (#"(?:(?:scroll|go) )?(?:all the way )?to (?:the )?(?:very )?(?:bottom|end)(?: of the page)?"#
            + #"|(?:(?:прокрути|пролистай|листай|перейди) )?(?:в (?:самый )?конец|в самый низ|до (?:самого )?(?:низа|конца))(?: страницы)?"#,
         shortcut([], "end")),
        (#"page down|(?:на )?страницу вниз"#, shortcut([], "pagedown")),
        (#"page up|(?:на )?страницу вверх"#, shortcut([], "pageup")),
    ] as [(String, InstantCommand)]).map { (HandsPattern("^(?:\($0.0))$"), $0.1) }

    private static func shortcut(_ modifiers: KeyModifiers, _ key: String) -> InstantCommand { .key(KeyCombo(modifiers: modifiers, key: key)) }

    /// Between one command and the next: a comma, a full stop, "and", "then", or some of them.
    private static let joint = HandsPattern(
        #"\s*[,;]\s+(?:(?:and|и|а)\s+)?(?:(?:then|after that|затем|потом|после этого)\s+)?|\s*[.!]\s+(?:(?:then|затем|потом)\s+)?"#
            + #"|\s+(?:(?:and|и|а)\s+)?(?:then|after that|затем|потом|после этого)\s+|\s+(?:and|и)\s+"#)
}
