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

    /// It has to be found on the screen first.
    var looks: Bool {
        switch self {
        case .press, .window, .type(_, .some): true
        default: false
        }
    }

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
                if let rest = after[last + 1], let one = match(String(text[starts[first]..<ends[last]])) { after[first] = [one] + rest }
            }
        }
        return after[0]
    }

    /// What a sentence opens before it goes on with something that takes a model: "open Notes and write a list".
    static func opening(_ text: String) -> [InstantCommand]? {
        let text = MacCommand.asked(text)
        guard let cut = joint.ranges(in: text).first, case .open(let target)? = match(String(text[..<cut.lowerBound])) else { return nil }
        return [.open(target)]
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
        return !goesOn.matches(MacCommand.bare(text)) && steps(text)?.allSatisfy { if case .type = $0 { false } else { true } } == true
    }
    private static let goesOn = HandsPattern(#"\b(?:and|then|or|the|an?|to|on|in|и|а|или|затем|потом|в|во|на|с|по)$"#)

    /// One such command. A sentence that only begins like one ("open my email to Ana") is left to the model.
    static func match(_ text: String) -> InstantCommand? {
        // What is to be typed may end with "please".
        let asked = MacCommand.asked(text)
        if let m = typing.groups(asked), let what = m[2] ?? m[3] { return typed(what, into: m[1]) }

        let t = MacCommand.bare(text)
        if let command = fixed.first(where: { $0.0.matches(t) })?.1 { return command }
        if let m = scroll.groups(t), let way = m[1] ?? m[2] {
            return .scroll(["up", "вверх", "выше"].contains(way.lowercased()) ? .up : .down, amount: little.matches(t) ? 2 : lot.matches(t) ? 20 : 6)
        }
        if let what = pressing.group(1, in: t) { return pressed(what) }
        if let menu = menu.groups(t)?.dropFirst().compactMap({ $0 }).first { return .press(menu) }
        if let app = quit.group(1, in: t) ?? quitRU.group(1, in: t), !quitStops.matches(app) { return .quit(app) }
        if let target = open.group(1, in: t) ?? openRU.group(1, in: t), !openStops.matches(target) { return .open(tail.group(1, in: target) ?? target) }
        return nil
    }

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

    /// nil: it only says what text is meant ("my address", «этот номер»), and that is for a model to know.
    private static func typed(_ said: String, into place: String?) -> InstantCommand? {
        var text = said, field = place
        if field == nil, let m = intoField.groups(said), let what = m[1] { (text, field) = (what, m[2] ?? m[3]) }
        if let quoted = quotation.group(1, in: text) { return .type(quoted, into: field) }
        text = textItself.group(1, in: text) ?? text
        guard !described.matches(text) else { return nil }
        // A sentence that was spoken gets a full stop of its own.
        if text.hasSuffix("."), !text.hasSuffix("..") { text.removeLast() }
        return text.isEmpty ? nil : .type(text, into: field)
    }
    private static let typing = HandsPattern(
        #"^(?:(?:in(?:to)?\s+(?:the\s+)?|в\s+(?:поле|строку|графу)\s+)(.+?)(?:\s+(?:field|box))?,?\s+(?:type|введи|напечатай|впечатай)(?::\s*|\s+)(.+)"#
            + #"|(?:type(?:\s+in(?!\s+(?:the|my|this)\b))?|введи|напечатай|печатай|впечатай)(?::\s*|\s+)(.+))$"#)
    private static let intoField = HandsPattern(#"^(.+?)\s+(?:in(?:to)?\s+(?:the\s+)?(.+?)\s+(?:field|box)|в\s+(?:поле|строку|графу)\s+(.+?))[.!]?$"#)
    private static let quotation = HandsPattern(#"^["“„«](.+)["”“»][.!]?$"#)
    private static let textItself = HandsPattern(#"^(?:the\s+(?:text|words?|phrase):?|(?:text|words?|phrase|текст):|(?:слов[оа]|фразу):?)\s+(.+)$"#)
    private static let described = HandsPattern(
        #"^(?:my|your|his|her|their|our|this|that|these|those|the|it|them|some|in|into|on|today'?s|current"#
            + #"|мо[йеёяию]|сво[йеёяию]|наш\w*|ваш\w*|его|е[её]|их|эт\w+|тот|та|то|те|ту|в|во|на|сюда|туда|сегодняшн\w+|текущ\w+|текст)\b"#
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
    private static let scroll = HandsPattern(
        #"^scroll (up|down)(?: a (?:bit|little|lot))?$"#
            + #"|^(?:(?:прокрути|пролистай|листай|промотай|мотай)\s+)?(?:ещ[её]\s+)?(?:(?:немного|чуть-чуть|чуть|сильно)\s+)?(вниз|вверх|ниже|выше)(?:\s+(?:немного|чуть-чуть|чуть|сильно))?$"#)
    private static let little = HandsPattern("bit|little|немного|чуть"), lot = HandsPattern("lot|сильно")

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
        (#"(?:(?:enter|exit|leave|toggle|go) )?full ?screen(?: mode)?|(?:(?:разверни|раскрой) (?:окно )?)?(?:на|во) весь экран|(?:включи )?полноэкранный режим|выйди из полноэкранного режима"#,
         .window("AXFullScreenButton")),
        (#"(?:go )?back|(?:(?:вернись|перейди|иди) )?назад"#, shortcut(.command, "[")),
        (#"(?:go )?forward|(?:(?:перейди|иди) )?впер[её]д"#, shortcut(.command, "]")),
        (#"(?:reload|refresh) (?:the |this )?page|(?:обнови|обновить|перезагрузи) (?:эту )?страницу"#, shortcut(.command, "r")),
        (#"copy(?: (?:this|that|it))?|с?копир(?:уй|овать)(?: это)?"#, shortcut(.command, "c")),
        (#"paste(?: (?:this|that|it))?|встав(?:ь|ить)(?: это)?"#, shortcut(.command, "v")),
        (#"cut(?: (?:this|that|it))?|вырежи(?: это)?|вырезать(?: это)?"#, shortcut(.command, "x")),
        // "Отмена" alone is a word that stops him.
        (#"undo(?: (?:this|that|it))?|отмени(?:ть)? (?:последнее |это )?действие|верни как было"#, shortcut(.command, "z")),
        (#"redo(?: (?:this|that|it))?|(?:верни|повтори(?:ть)?) (?:последнее |это )?действие"#, shortcut([.command, .shift], "z")),
        (#"save(?: (?:this|it|(?:the |this )?(?:file|document)))?|сохрани(?:ть)?(?: (?:это|изменения|(?:этот )?(?:файл|документ)))?"#, shortcut(.command, "s")),
        (#"select (?:all|everything)(?: the text)?|(?:выдели|выделить|выбери|выбрать) (?:вс[её]|весь текст)"#, shortcut(.command, "a")),
        (#"(?:(?:scroll|go) )?(?:all the way )?to the (?:very )?top(?: of the page)?|(?:(?:прокрути|пролистай|листай|перейди) )?(?:в (?:самое )?начало|в самый верх|наверх)(?: страницы)?"#,
         shortcut([], "home")),
        (#"(?:(?:scroll|go) )?(?:all the way )?to the (?:very )?(?:bottom|end)(?: of the page)?|(?:(?:прокрути|пролистай|листай|перейди) )?(?:в (?:самый )?конец|в самый низ)(?: страницы)?"#,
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
