import Foundation

/// Requests the hands carry out at once, with no model: "open Safari", "press Save", "new tab", "type hello", "scroll down",
/// several of them in one sentence, and the same in Russian.
public enum InstantCommand: Sendable, Equatable {
    case quit(String)
    /// - whole: only what is called just that: "the message" is not Messages.
    case open(String, whole: Bool = false)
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
    /// Word for word into the search field that ⌘F has just brought up, and nowhere else.
    case seek(String)
    /// A key that brings up a tab or loads the page again. Elsewhere the same one answers a mail or fills the cells of a table.
    case inBrowser(KeyCombo)
    /// One of those that clear a field. In a document they would take all of it away.
    case inField(KeyCombo)

    /// It has to be found on the screen first.
    var looks: Bool {
        switch self {
        case .press, .window, .type(_, .some), .seek, .inBrowser, .inField: true
        default: false
        }
    }
    var byMac: MacCommand? { if case .mac(let command) = self { command } else { nil } }
    /// It moves a window, and that takes a permission and the right one in front.
    var places: Bool { if case .mac(.place) = self { true } else { false } }
    private var isOfWindow: Bool { if case .window = self { true } else { places } }

    /// A sentence that is nothing but such commands, one after the other: "open Notes and press cmd+n". nil: it is none, or
    /// only a part of it is one ("open Calendar and move standup to 3"), and that is for a model.
    public static func steps(_ text: String) -> [InstantCommand]? {
        if ChessRequest(text, sure: true) != nil { return nil }   // «покажи лучший ход» opens nothing
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Where one may end and the next begin. Never inside a quotation: "type «one and press two»".
        var cuts = joint.ranges(in: text).filter { cut in text[..<cut.lowerBound].count { "\"“”„«»".contains($0) }.isMultiple(of: 2) }
        if cuts.count > 12 { cuts = [] }   // a letter, not a list of commands
        let starts = [text.startIndex] + cuts.map(\.upperBound), ends = cuts.map(\.lowerBound) + [text.endIndex]
        // From the end: the commands that follow each cut, as many as there are.
        var after: [[InstantCommand]?] = starts.map { _ in nil } + [[]]
        for first in starts.indices.reversed() {
            for last in first..<ends.count where after[first] == nil {
                let said = String(text[starts[first]..<ends[last]])
                // Behind something else "play" and "next" are for the app that is in front by then: "open Keynote and play". And only
                // there does "make a new one" say what.
                guard let rest = after[last + 1], !(first == 0 ? newOne : alone).matches(MacCommand.bare(said)), let these = match(said) else { continue }
                if last + 1 < ends.count {
                    let next = String(text[starts[last + 1]..<ends[last + 1]]), joined = text[ends[last]..<starts[last + 1]].allSatisfy(\.isWhitespace)
                    // "Google copy and paste", "type go up and down": a text that nothing ends goes on, unless they plainly say what to do.
                    // And where nothing at all stands between the two, only a press ends it: «напечатай Саше открой дверь» is one text.
                    if isOpen(said, these[these.count - 1]), joined && condition.matches(said) || !(joined ? presses : plainly).matches(next) { continue }
                    if joined, turned.matches(MacCommand.asked(said + " " + next)) { continue }
                }
                after[first] = these + rest
            }
        }
        guard let steps = after[0], !closesNew(steps) else { return nil }
        return pictured(steps)
    }
    /// "Open YouTube and close this tab" would close the one with YouTube in it. «Закрой вкладку в хроме» names an app.
    private static func closesNew(_ steps: [InstantCommand]) -> Bool {
        zip(steps, steps.dropFirst()).contains { if case .open(_, whole: false) = $0 { $1 == closeTab } else { false } }
    }
    private static let closeTab = shortcut(.command, "w")
    private static func isOpen(_ said: String, _ last: InstantCommand) -> Bool {
        switch last {
        case .type(_, nil), .seek: !said.contains { "\"“”„«»".contains($0) }
        case .open(let place, _): sought(place) != nil
        case .key: direction.matches(said)   // "press up and down"
        default: false
        }
    }
    private static let alone = HandsPattern(#"^(?:play|resume|next|skip|previous|pause|(?:un)?mute|играй|продолжи|воспроизведи|пауза|(?:поставь )?на паузу|пропусти|(?:(?:включи|поставь) )?(?:следующ|предыдущ)\w+)$"#)
    private static let direction = HandsPattern(#"\b(?:up|down|left|right|вверх|вниз|влево|вправо)$"#)
    private static let plainly = HandsPattern(
        #"^(?:(?:please|now|пожалуйста|теперь),?\s+)*(?:(?:save|undo|redo|сохрани|энтер|интер)\b|(?:press|click|tap|hit|choose|select|open|launch|switch|go to|close|quit|exit|scroll"#
            + #"|type|search|google|наж(?:ми|ать|имай)|жми|кликни|щ[её]лкни|тапни|ткни|выбери|открой|запусти|перейди|переключись|вернись|зайди|закрой|выйди"#
            + #"|прокрути|пролистай|листай|введи|(?:на|в)печатай|найди|загугли|отмени)\s+\S)"#)

    private static let presses = HandsPattern(#"^(?:нажми|жми|кликни|щ[её]лкни|тапни|ткни)\s+\S"#)
    /// «Напечатай если не открывается нажми обновить»: that one is a part of the text.
    private static let condition = HandsPattern(#"^\S+\s+(?:если|когда|чтобы|для|после|перед)\b"#)
    /// «Вверх прокрути»: the verb stands at the end, and what is before it is no command of its own.
    private static let turned = HandsPattern("^(?!(?:" + verbs + #")\b)(?:.+ (?:прокрути|пролистай|прибавь|убавь)(?: страницу)?|(?:скрин(?:шот)?|снимок экрана) вставь(?: сюда)?)(?: пожалуйста)?$"#)
    private static let newOne = HandsPattern(#"^(?:(?:create|make|start|add) a new one|(?:создай|сделай|добавь|начни) нов(?:ую|ый|ое))$"#)

    /// A picture of the screen is saved to the desktop. One that is to be copied or pasted has to be on the clipboard, or
    /// what lay there before gets pasted.
    private static func pictured(_ steps: [InstantCommand]) -> [InstantCommand] {
        guard let shot = steps.firstIndex(of: screenshot), shot + 1 < steps.count else { return steps }
        var steps = steps
        if [shortcut(.command, "c"), shortcut(.command, "s")].contains(steps[shot + 1]) {
            if steps.remove(at: shot + 1) == shortcut(.command, "c") { steps[shot] = toClipboard }
        } else if steps[shot...].contains(shortcut(.command, "v")) { steps[shot] = toClipboard }
        return steps
    }
    private static let screenshot = shortcut([.command, .shift], "3"), toClipboard = shortcut([.command, .control, .shift], "3")

    /// What a sentence opens before it goes on with something that takes a model: "open Notes and write a list". Not "open
    /// the photo and crop it": that is one of their photos, whatever app is called so. An address and a path are what they are.
    /// And "Photos on the left, but nobody sees them" may be talk about a page.
    /// - Parameter soFar: more is still being said, and "open the photos and send" may go on with "them".
    static func opening(_ text: String, soFar: Bool = false) -> [InstantCommand]? {
        let text = MacCommand.asked(text)
        guard let cut = joint.ranges(in: text).first, let first = match(String(text[..<cut.lowerBound])), case .open(let place, _)? = first.first,
              !first.contains(where: \.places), sought(place) == nil,
              place.contains(where: { "./".contains($0) }) || !(soFar ? mayBeDoneToIt : doneToIt).matches(String(text[cut.upperBound...])) else { return nil }
        return first
    }
    /// "Write it" speaks of something that was said before.
    private static let done = #"^(?:(?:and|then|please|и|затем|потом|пожалуйста)\s+)*(?!write|type|put|note|paste|add|enter|(?:за|на|в)пиши|добавь|вставь|внеси)\S+(?:\s+(?:all|both|each|one|some|any|most|half|все|всех))?(?:\s+(?:of|из))?"#
    private static let doneToIt = HandsPattern(done + #"\s+(?:it|them|его|е[её]|их|них)\b"#), mayBeDoneToIt = HandsPattern(done + #"(?:\s*$|\s+(?:it|them|его|е[её]|их|них)\b)"#)

    /// From when on what it opens first can be opened while the rest is still being said. 1: however it goes on. 2: and none of
    /// it takes a model, so far.
    static func begun(_ text: String) -> Int { opening(text, soFar: true) == nil ? 0 : steps(text) == nil ? 1 : 2 }

    /// Whether a sentence is for his hands beyond doubt, by what it begins with: a press, or something that only a computer has.
    /// "Close enough" is none, and what is wrongly taken for one gets no answer from the chat.
    static func isForHands(_ text: String) -> Bool { byHand.matches(MacCommand.asked(text)) }
    private static let byHand = HandsPattern(
        #"^(?:(?:press(?!\s+(?:release|conference|on with)\b)|click|(?:double|right|triple)[- ]click|scroll|minimi[sz]e|maximi[sz]e|(?:tap|drag)(?=\s+(?:on|the|this|that|every|all)\b)"#
            + #"|наж(?:ми|ать)|жми|клик(?:ни|нуть)|щ[её]лкн(?:и|уть)|тапни|ткни|(?:на|в)печата(?:й|ть)|прокрути(?:ть)?|пролиста(?:й|ть)|листай|промота(?:й|ть)|перетащи(?:ть)?)(?:те)?\s"#
            + #"|(?:open|type)\s+(?:the|this|that|these|those|an?)\s|(?:поставь|останови)(?:те)?\s+(?:(?:это|следующее|первое)\s+)?(?:видео|ролик)\b"#
            + #"|(?:open|launch|close|quit|turn\s+(?:on|off)|enable|disable|введи|ввести"#
            + #"|(?:откр|закр)(?:ой|ыть)|запуст(?:и|ить)|(?:с|раз)верн(?:и|уть)|(?:включ|выключ|отключ)(?:и|ить)|зайди|перейди)(?:те)?\s+(?:\S+\s+){0,3}?"#
            + #"(?:windows?|tabs?|apps?|applications?|programs?|pages?|sites?|websites?|links?|files?|folders?|menus?|settings|documents?|fields?|forms?|wi-?fi|bluetooth|airdrop|vpn"#
            + #"|(?:dark|light|airplane|full ?screen) mode|night shift|do not disturb|пол[ея]|форм[уые]|не беспокоить|хроме?|сафари|(?:google )?chrome|safari|firefox|youtube|ютубе?"#
            + #"|(?:окн|вкладк|приложени|программ|страниц|сайт|ссылк|файл|папк|меню|настройк|документ|письм|сообщени|видео|ролик|браузер|ва[йи]-?фа|блютуз|авиарежим|т[её]мн)\w*)\b)"#)

    /// Whether it asks something, or speaks of what only the chat knows or can do: the coding agents, showing the way, and, if
    /// the file about the user says anything (`me`), what is theirs, their family, and whose name stands in it.
    static func isForChat(_ text: String, me: String) -> Bool {
        let text = MacCommand.asked(text)
        return text.contains("?") || chats.matches(text) || isTheirs(text, me: me)
    }

    /// Whether it asks where something on the screen is, and calls that by a word for a control: he shows it. "Where is France?"
    /// is for the chat, and so is where an agent has stopped, or the button on a router.
    static func isForShowing(_ text: String, me: String) -> Bool {
        let text = MacCommand.asked(text)
        return asksWhere.matches(text) && !isTheirs(text, me: me)
    }
    private static let asksWhere = HandsPattern(
        #"^(?:show me where\s+(?:the\s+)?(?:\S+\s+){0,3}?\#(controls.en)(?:\s+(?:is|are))?|where(?:['’]s|\s+is|\s+are|\s+can i find)\s+(?:the\s+)?(?:\S+\s+){0,3}?\#(controls.en)"#
            + #"|(?:(?:покажи|подскажи|скажи)(?:те)?,?\s+(?:мне,?\s+)?)?где\s+(?:(?:тут|здесь|находится|находятся|у него|у неё)\s+)*\#(controls.ru)(?:\s+(?!(?:на|в|у|от|из|для|с)\s)\S+){0,3})"#
            + #"(?:\s+(?:here|on (?:the|this|my) (?:screen|page)|in (?:the|this) (?:app|window|menu)|тут|здесь|на экране|на (?:этой )?странице|в (?:этом |этой )?(?:окне|меню|программе|приложении)))?\s*[.!?]*$"#)
    private static let controls = (en: "(?:button|menu|tab|settings?|switch|checkbox|icon|toolbar|sidebar)s?",
                                   ru: "(?:кнопк[аи]|меню|вкладк[аи]|настройк[аи]|переключател[ьи]|галочк[аи]|иконк[аи]|знач(?:ок|ки)|панель)")

    private static func isTheirs(_ text: String, me: String) -> Bool {
        if me.allSatisfy(\.isWhitespace) { return false }
        // Whatever begins with a capital letter there may be a name. The app that is to be opened is none.
        func names(_ text: String) -> [String] { text.split { !$0.isLetter }.map(String.init) }
        let known = names(me).filter { $0.first?.isUppercase == true }.map { $0.lowercased() }.filter { !common.contains($0) }
        let rest = opening(text) == nil ? nil : joint.ranges(in: text).first.map { String(text[$0.upperBound...]) }
        return theirs.matches(text) || names(rest ?? text).contains { word in known.contains { isSame($0, word.lowercased()) } }
    }
    /// In Russian a name ends differently from case to case.
    private static func isSame(_ name: String, _ said: String) -> Bool {
        guard name != said else { return true }
        guard name.unicodeScalars.contains(where: { (0x400...0x4FF).contains($0.value) }), abs(name.count - said.count) < 3 else { return false }
        return name.commonPrefix(with: said).count >= max(min(name.count, said.count) - 1, 2)
    }
    private static let chats = HandsPattern(#"\b(?:agents?|sessions?|show me (?:where|how)|агент\w*|сесси\w*|покажи,?(?: мне)?,? (?:где|как))\b"#)
    private static let theirs = HandsPattern(
        #"\b(?:my|mine|our|home|(?:send|e?mail|forward|text)\s[^.]{0,40}\bto me|(?:e?mail|text|call|message|send) me|mum|mom|mother|dad|father|wife|husband|brother|sister|son|daughter|boss"#
            + #"|мо(?:й|я|[её]|ю|и|его|ей|ему|им|их)|наш\w*|сво\w+|домой|(?:отправь|пришли|перешли|напиши|позвони)(?:те)?\s(?:\S+\s){0,3}мне|мам\w{1,2}|пап[аеуы]|пап(?:ой|ин\w*)|жен[аеуыо]\w?|муж\w{0,3}|брат\w{0,3}|с[её]стр\w{1,2}|сын\w{0,3}|доч(?:ь|ка|к[еиу]|ери|ерью)|бабушк\w{1,2}|дедушк\w{1,2}|начальник\w{0,2})\b"#)
    /// What sentences begin with as well.
    private static let common: Set<String> = ["i", "my", "the", "an", "he", "she", "it", "we", "they", "this", "that", "his", "her", "our", "when", "if", "for", "in", "on", "at", "and", "but",
                                              "with", "to", "call", "write", "use", "please", "always", "never", "я", "мой", "моя", "моё", "мои", "он", "она", "мы", "это", "если", "когда", "для",
                                              "на", "в", "по", "и", "но", "а", "не", "у", "с", "меня", "зовут", "пиши", "всегда", "никогда"]

    /// Whether what has been said so far is such a sentence already, so that nobody has to wait for more of it. Not where
    /// more of the same may follow, as in a text to type.
    static func isWhole(_ text: String) -> Bool {
        if MacCommand.match(text) != nil { return true }
        return !goesOn.matches(MacCommand.bare(text)) && steps(text)?.allSatisfy {
            switch $0 {
            case .type, .seek, .mac(.place): false   // "my back hurts on the right" is made like "Safari on the right"
            case .open(let place, _): sought(place) == nil
            default: true
            }
        } == true
    }
    /// All of it is carried out at once.
    static func isCommand(_ text: String) -> Bool { MacCommand.match(text) != nil || steps(text) != nil }
    private static let goesOn = HandsPattern(#"\b(?:and|then|or|the|an?|to|on|in|и|а|или|затем|потом|в|во|на|с|по)$"#)

    /// One of them, or a few words that take several: "press Tab three times", "new note", "Safari on the left".
    static func match(_ text: String) -> [InstantCommand]? {
        var t = MacCommand.bare(text)
        if newNote.matches(t) { return [.open("Notes"), shortcut(.command, "n")] }
        if let what = onPage.groups(t)?.dropFirst().compactMap({ $0 }).first { return sought(onPage: what).map { [shortcut(.command, "f"), .seek($0)] } }
        if let command = MacCommand.match(text), command.joins { return [.mac(command)] }
        if let m = inBrowser.groups(t), let browser = m[1] ?? m[4], let words = m[2] ?? m[3], !isTheirs.matches(words), let place = search("загугли \(words)") {
            return [.open(browser), .open(place)]
        }
        if let place = search(t) { return [.open(place)] }   // "google hotels next to the station"
        if let m = itsWindow.groups(t)?.dropFirst().compactMap({ $0 }), let open = one(m[0]), open.bringsWindow,
           let place = MacCommand.match("\(m[1]) window\(m[2])") ?? MacCommand.match("\(m[1]) окно\(m[2])"), case .place = place { return [open, .mac(place)] }
        if let m = ofWindow.groups(t)?.dropFirst().compactMap({ $0 }), !isCommon(m[1]) { t = m.joined(separator: " ") }
        if let m = aside.groups(t)?.dropFirst().compactMap({ $0 }), let side = WindowPlace(said: m[1]), let app = app(m[0]) {
            var more: [InstantCommand]? = []
            if m.count > 2 {   // nobody hears a comma between them
                let next = app.sure && m[2].lowercased().hasPrefix("the ") ? String(m[2].dropFirst(4)) : m[2]   // beside an app "the notes" are one as well
                more = alone.matches(MacCommand.bare(next)) ? nil : match(next)
            }
            if let more, app.sure || more.contains(where: { $0.places }) {
                return [.open(app.name, whole: true), .mac(.place(side))] + more   // "the text on the left" is not TextEdit
            }
        }
        if let m = beside.groups(t)?.dropFirst().compactMap({ $0 }), let one = app(m[0]), let two = app(m[1]), one.sure || two.sure {
            return [.open(one.name, whole: true), .mac(.place(.left)), .open(two.name, whole: true), .mac(.place(.right))]
        }
        if everything.matches(t) { return [shortcut(.command, "a"), shortcut(.command, "c")] }
        if clear.matches(t) { return [.inField(KeyCombo(modifiers: .command, key: "a")), shortcut([], "backspace")] }
        if wipe.matches(t) { return [shortcut(.command, "a"), shortcut([], "backspace")] }
        guard let m = again.groups(t), let one = m[1].flatMap(one), one.canRepeat else { return one(text).map { [$0] } ?? window(of: t) ?? key(inApp: t) }
        let times = m[2].map { SpokenName.number($0) ?? 0 } ?? (m[3] == nil ? 3 : 2)
        return (1...20).contains(times) ? Array(repeating: one, count: times) : nil
    }
    /// An opening, and ⌘N: behind them "it" is the window.
    var bringsWindow: Bool {
        switch self {
        case .open: true
        case .key(let combo): combo.key == "n" && combo.modifiers.contains(.command)
        default: false
        }
    }
    private var canRepeat: Bool {
        switch self {
        case .key, .press, .scroll: true
        default: false
        }
    }
    private static let again = HandsPattern(#"^(.+?)\s+(?:(\S+)\s+(?:times|раза?)|(twice|дважды)|thrice|трижды)$"#)
    private static let newNote = HandsPattern(#"^(?:(?:make |create |start )?(?:a )?new note|(?:make|create|start) a note|нов(?:ая|ую) заметк[ау]|(?:создай|сделай|начни|добавь) (?:новую )?заметку)$"#)

    private static let everything = HandsPattern(#"^(?:copy (?:everything|all(?: the text)?)|скопируй (?:вс[её]|весь текст))$"#)

    private static let clear = HandsPattern(#"^(?:clear|empty) (?:the |this )?(?:field|text field|search field|box)$|^очисти (?:это )?поле(?: поиска)?$"#)
    private static let wipe = HandsPattern(#"^(?:сотри|удали) весь текст$|^сотри вс[её]$"#)

    /// "Open a new tab in Safari", «следующая вкладка в хроме».
    private static func key(inApp t: String) -> [InstantCommand]? {
        guard let m = inApp.groups(t)?.dropFirst().compactMap({ $0 }), case .key(let combo)? = one(m[0]), let app = app(m[1]), app.sure else { return nil }
        return [.open(AppMatch.base(app.name), whole: true), .key(combo)]
    }
    private static let inApp = HandsPattern(#"^(.*\b(?:tab|window|вкладк[ауи]|окно)) (?:in|в|во) (.+)$"#)

    /// Whatever may be told of a window, with the name of an app in its place: "maximize Safari", «поставь Сафари по центру».
    private static func window(of t: String) -> [InstantCommand]? {
        if let name = closing.groups(t)?.dropFirst().compactMap({ $0 }).first, !isCommon(name), let app = app(name), app.sure { return [.open(app.name, whole: true), .window("AXCloseButton")] }
        let words = t.split(separator: " ").map(String.init)
        guard words.count > 1, moving.matches(words[0]) else { return nil }
        let it = words[0].unicodeScalars.allSatisfy(\.isASCII) ? "window" : "окно", from = words[1].lowercased() == "the" ? 2 : 1
        for end in from + 1..<max(from + 1, min(words.count, from + 3) + 1) {
            let told = ([words[0], it] + words[end...]).joined(separator: " ")
            guard let command = [MacCommand.match(told).map { .mac($0) }, one(told)].compactMap({ $0 }).first(where: \.isOfWindow) else { continue }
            guard let app = app(words[1..<end].joined(separator: " ")), app.sure else { return nil }
            return [.open(app.name, whole: true), command]
        }
        return nil
    }
    /// What is told to go somewhere, if that may be an app. With "the" it is a thing in a document as a rule ("the numbers", "the
    /// player"), and an app beyond doubt only where everybody calls it so.
    private static func app(_ said: String) -> (name: String, sure: Bool)? {
        let the = said.lowercased().hasPrefix("the "), name = the ? String(said.dropFirst(4)) : said
        return isThing(name) ? nil : (name, !the || withThe.contains(name.lowercased()))
    }
    private static let withThe: Set<String> = ["calendar", "calculator", "terminal", "finder", "app store", "system settings", "activity monitor", "weather"]
    /// "Move the Safari window to the left", «разверни окно Сафари»: without the word it is the same.
    private static let ofWindow = HandsPattern(
        #"^(\#(MacCommand.moves.en)|\#(shapes.en)) (?:(?:the|my) )?(?!(?:the|my|this|that|a|an|new|current|other|next|window)\b)(.+?) window\b ?(.*)$"#
            + #"|^(\#(MacCommand.moves.ru)|\#(shapes.ru)) окно (?:приложения |программы )?(?!(?:на|в|во|к|по|слева|справа|сверху|снизу|влево|вправо|налево|направо|вверх|вниз)\b)(.+)$"#)
    private static let moving = HandsPattern(#"^(?:\#(MacCommand.moves.en)|\#(shapes.en)|\#(MacCommand.moves.ru)|\#(shapes.ru))$"#)
    /// What else is done to one. To close an app is to quit it, unless they say "window".
    private static let shapes = (en: "make|maximi[sz]e|cent(?:er|re)|minimi[sz]e|open", ru: "разверни|раскрой|сверни|сделай|открой")
    private static let closing = HandsPattern(#"^close (?:(?:the|my) )?(.+) window$|^закрой окно (?:приложения |программы )?(?!(?:на|в|во|с|по|слева|справа)\b)(.+)$"#)
    /// «Фото слева» is a photo at least as often as the app, and pictures are hardly ever the folder.
    private static func isThing(_ name: String) -> Bool { AppMatch.pointing.contains(name.lowercased()) || things.contains(name.lowercased()) }
    private static let things: Set<String> = ["фото", "фотографии", "картинки", "изображения", "музыку", "телефон", "контакты", "курсор", "pictures", "movies", "cursor"]
    /// "Show the code", "close the preview window": apps are called that, and so is what one looks at in others.
    private static func isCommon(_ name: String) -> Bool { everyday.contains(name.lowercased()) }
    private static let everyday: Set<String> = ["code", "preview", "numbers", "pages", "tips", "shortcuts", "stocks", "news", "books", "store", "screenshot", "console", "terminal", "settings",
                                                "preferences", "сообщения", "часы", "книги", "карты", "шрифты", "просмотр", "терминала"]

    /// An app and where its window goes. "Press the button on the right" names no app, "what is on the left" is a question, and
    /// "the word on the left" is one of the things on the screen.
    private static let aside = HandsPattern(
        #"^\#(named.en)(?!the\b)(?:(?:open|show) )?"#
            + #"(?:(?:\#(MacCommand.moves.en)) (.+?) (?:(?:to|on|at) the )?|(.+?) (?:to|on|at) the )(left|right|top|bottom)(?! (?:back|forward|up|down)\b)"#
            + #"(?: (?:half|side))?(?: of the screen)?(?:,? (?:(?:and|end) )?(.+))?$"#
            + #"|^\#(named.ru)(?:(?:\#(MacCommand.moves.ru)|размести|открой|покажи|сделай) )?(?:в )?(.+?) (слева|справа|сверху|снизу|влево|вправо|налево|направо"#
            + #"|(?:на|в) (?:лев|прав|верхн|нижн)(?:ую|юю|ой|ей)(?: (?:половин|сторон|част)[уеьи])?(?: экрана)?)(?:,? (?:(?:а|и) )?(.+))?$"#)   // she says "and", and he hears "end"
    private static let beside = HandsPattern(
        #"^\#(named.en)(?:(?:put|open|show|place|tile|arrange) )?(?:(.+?) and (.+?) side by side|(.+?) next to (.+))$|^split (?:the )?screen (?:between |with )?(.+?) and (.+)$"#
            + #"|^\#(named.ru)(?:(?:открой|поставь|покажи|размести|расположи) )?(?:(.+?) и (.+?) (?:рядом|бок о бок)|рядом (.+?) и (.+))$"#)
    /// "Move it to the left" may be about a picture in a document. Behind "open Notes" it is the window.
    private static let itsWindow = HandsPattern(
        #"^(.+?),? (?:(?:and|then) )+(\#(MacCommand.moves.en)|make|maximi[sz]e|cent(?:er|re)) it(| .+)$"#
            + #"|^(.+?),? (?:(?:и|потом|затем) )*(\#(MacCommand.moves.ru)|разверни|раскрой) (?:его|е[её]|их)(| .+)$"#)
    private static let named = (en: #"(?!(?:press|click|tap|hit|choose|select|type|write|scroll|look|go|turn|align|compare|what|who|which|where|it|is)\b)"#,
                                ru: #"(?!(?:наж|жм|клик|щ[её]лк|тапн|ткн|выб|введ|напеч|напиш|прокр|лист|посм|повер|срав|ид|что|кто|как|где|это)\w*)"#)

    /// Only where words are meant: "find the cheapest one on this page" takes a model.
    private static let onPage = HandsPattern(
        #"^search \#(page.en) for (.+)$|^(?:find|look for|search for) (the word (?!count\b)\S+|the phrase \#(literal).+|["“].+["”]) (?:on|in) \#(page.en)$"#
            + #"|^(?:найди|поищи) (?:на|в) \#(page.ru) (\#(page.words))$|^(?:найди|поищи) (\#(page.words)) (?:на|в) \#(page.ru)$"#)
    private static let page = (en: "(?:this|the) (?:page|document|text|note|file)", ru: "(?:эт(?:ой|ом) )?(?:странице|документе|тексте|заметке|файле)",
                               words: #"слово \S+|фразу \#(literal).+|[«"“].+[»"”]"#)
    /// "The phrase about refunds" is one that has to be understood.
    private static let literal = #"(?!(?:about|that|which|where|with|про|об?|обо|со?|где|из|котор\w+)\s)"#
    /// nil: what is meant, and not how it is written, or more is to be done with it.
    private static func sought(onPage said: String) -> String? {
        guard !meant.matches(said), !goesFurther(said), case .type(let words, nil)? = typed(said, into: nil) else { return nil }
        return words
    }
    private static let meant = HandsPattern(
        #"^(?:(?:the words? )?(?:i|he|she|they|we|you)|an?|all|any\w*|every\w*|each|some\w*|both|what\w*|how|who|whose|where|when|why|which|links|names|typos?|(?:\w+ )?(?:mistakes?|misspell\w*))\b"#)

    /// A sentence that only begins like a command ("open my email to Ana") is left to the model.
    private static func one(_ text: String) -> InstantCommand? {
        // What is to be typed may end with "please".
        let asked = MacCommand.asked(text)
        if let what = searching.group(1, in: asked) { return typed(what, into: "поиск") }
        if let m = typing.groups(asked), let what = m[2] ?? m[3] { return typed(what, into: m[1]) }

        let t = MacCommand.bare(text)
        if let command = fixed.first(where: { $0.0.matches(t) })?.1 { return command }
        if let m = scroll.groups(t) {
            let up = m.dropFirst().contains { $0.map { ["up", "вверх", "выше"].contains($0.lowercased()) } == true }
            return .scroll(up ? .up : .down, amount: little.matches(t) ? 2 : lot.matches(t) ? 20 : 6)
        }
        if let tab = tab.groups(t)?.dropFirst().compactMap({ $0 }).first.flatMap(key(ofTab:)) { return .inBrowser(KeyCombo(modifiers: .command, key: tab)) }
        if let place = search(t) { return .open(place) }
        if let what = pressing.group(1, in: t) { return pressed(what) }
        if let menu = menu.groups(t)?.dropFirst().compactMap({ $0 }).first { return .press(menu) }
        if let app = quit.group(1, in: t) ?? leave.group(1, in: t).map(AppMatch.base) ?? quitRU.group(1, in: t), !quitStops.matches(app) { return .quit(app) }
        let english = open.groups(t)
        if let target = english?[2] ?? openRU.group(1, in: t), !openStops.matches(target) {
            return tail.group(1, in: target).map { .open($0.lowercased() == "music" && target.lowercased().hasSuffix("folder") ? "~/Music" : $0) }
                ?? .open(target, whole: english?[1] != nil && target.lowercased() != "browser")
        }
        if let what = show.groups(t)?.dropFirst().compactMap({ $0 }).first, let app = app(what), app.sure, !isCommon(app.name), !openStops.matches(what) { return .open(app.name, whole: true) }
        // «Включи свет» is no app.
        if let what = turnOn.group(1, in: t), !isThing(what), OpenRules.sites[AppMatch.flat(what)] != nil || AppMatch.spoken[AppMatch.flat(what)] != nil { return .open(what) }
        return nil
    }

    // MARK: - On the web

    /// Where the very words are searched for. nil: they point at something, or more is to be done than to search, and that only
    /// a model can work out.
    private static func search(_ t: String) -> String? {
        let said = placeFirst.groups(t).map { (words: $0[4], youtube: $0[1] ?? $0[2] ?? $0[3]) } ?? placeLast.groups(t).map { (words: $0[1], youtube: $0[2]) }
        guard let said, let words = said.words else { return nil }
        if OpenRules.sites[AppMatch.flat(t)] != nil { return t }   // "Google Maps"
        guard !points.matches(words), said.youtube != nil || !mine.matches(words), !isAboutGoogle.matches(t), !goesFurther(words),
              let query = words.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return (said.youtube == nil ? google : youtube) + query
    }
    /// What is searched for, if that is what the place is.
    static func sought(_ place: String) -> String? {
        [google, youtube].first(where: place.hasPrefix).flatMap { String(place.dropFirst($0.count)).removingPercentEncoding }
    }
    private static let google = "https://www.google.com/search?q=", youtube = "https://www.youtube.com/results?search_query="
    private static let there = "(?:(youtube|ютубе?|ютьюбе?|ютюбе?)|google|гугле?|интернете|the web|the internet)"
    private static let placeFirst = HandsPattern(
        #"^(?:google|(?:за|по|на)гугли|search \#(there) for|(?:найди|поищи)(?: мне)? (?:в|на) \#(there)"#
            + #"|(?:open|go to|открой|зайди (?:в|на)|перейди (?:в|на)) \#(there)(?:,| and| и)?,?(?: then| потом)? (?:search for|look up|find(?! out\b)|найди|поищи)(?: мне)?(?: там)?)\s+(.+)$"#)
    private static let placeLast = HandsPattern(#"^(?:(?:найди|поищи)(?: мне)?|search for|look up) (.+) (?:в|на|on) \#(there)$"#)
    /// "Open Safari and search for cats", «загугли котов в хроме». «Билеты в оперу» are not in Opera, and "find it in Chrome" is about
    /// what stands there already, as "find the invoice" is, but for the best and the nearest of its kind.
    private static let inBrowser = HandsPattern(
        #"^(?:open|launch|start|go to|switch to|открой|запусти|зайди в|перейди в) (?:the |my )?(\#(browsers)|(?:microsoft )?edge|brave|opera|arc|vivaldi)\w?(?:,| and| end| и)?,?(?: then| потом| затем)? \#(seek)(?: мне| me)?(?: там)? (.+)$"#
            + #"|^(?:google|загугли|search for|look up|поищи)(?: мне)? (?!\#(asks)\b|.*\b\#(ownThings)\b)(.+) (?:in|в) (?:the |my )?(\#(browsers))\w?$"#)
    private static let browsers = "browser|safari|(?:google )?chrome|firefox|(?:яндекс )?браузер|сафари|(?:гугл )?хром|файрфокс"
    private static let seek = #"(?:search for|look up|поищи|(?:find|найди)(?! out\b| the (?!(?:\w+est|worst|most|top|weather|price|address|lyrics|recipe|score|meaning|definition|capital|official|trailer)\b)|(?: me| мне)?(?: там)?(?: \S+){0,2} (?:\#(ownThings)"#
        + #"|e-?mails?|messages?|chats?(?! gpt)|invoices?|письм\w|сообщени\w|переписк\w|чат(?:ы|а|ов)?(?! (?:gpt|гпт|джипити))|(?:сч[её]т|заказ|документ)(?:ы|а|ов)?|таблиц\w?)\b))"#
    /// What a browser has itself.
    private static let ownThings = #"(?:tabs?|bookmarks?|buttons?|pages?|settings?|history|downloads?|extensions?|windows?|links?|files?|words?|phrase|passwords?|cache|cookies"#
        + #"|(?:вкладк|закладк|кнопк|страниц|настройк|истори|загрузк|расширени|окн|ссылк|файл|слов|фраз|парол|кэш|куки)\w*)"#
    private static let asks = "(?:how|what|why|which|who|when|where|как|что|почему|зачем|кто|когда|где)"
    /// "The article I was reading", «в почте письмо от Лены», "something funny".
    private static let isTheirs = HandsPattern(#"^(?:in|on|в|во|на) |^(?:some|any)\w+\b|^\w+-(?:то|нибудь|либо)\b|^(?!(?:how|what|why|who|when|как|что|почему|зачем|кто|когда)\b).*\b(?:i|me|я|мне)\b"#)
    /// What only somebody knows who sees the screen. "This weekend" is one that everybody knows.
    private static let points = HandsPattern(
        #"^(?:it|that|those|them|him|her|me|what (?:i|we|he|she|they)|его|е[её]|их|мне|то,? что)\b"#
            + #"|\b(?:this|these)\b(?! (?:week|weekend|month|year|summer|winter|spring|autumn|fall|season|morning|evening|christmas)\b)"#
            + #"|\bэт(?:от|[оауи]|ой|ого|ому|им|их|ими|ом)\b(?! (?:недел|месяц|год|лет|зим|весн|осен|выходн|сезон))"#
            + #"|\b(?:selected|selection|(?:my|the) (?:screen|clipboard)|i (?:just )?(?:copied|selected|typed|wrote)|(?:that(?:'s| is)|which is) playing"#
            + #"|выделенн\w*|буфере|экране|котор\w+ (?:сейчас )?играет|из (?:\w+ )?(?:письма|сообщения|заметки|документа|файла))\b"#)
    private static let mine = HandsPattern(#"^(?:my|our|мо[йеёяию]|наш\w*)\b"#)   // and "My Way" is a song
    /// "Google Chrome keeps crashing", "Google is down": nobody asks for a search there.
    private static let isAboutGoogle = HandsPattern(
        #"^google (?:(?:chat|keep|tasks|messages|gemini) (?:to|on|at) the|chrome|maps|docs|drive|translate|photos|calendar|meet|sheets|slides|play|home|pay|earth|account|and|or|just|won['’]t|can['’]t|doesn['’]t|didn['’]t"#
            + #"|says|said|keeps|knows|thinks|sent|asks|asked|wants|released|launched|announced|bought|made|sucks|is (?:down|slow|broken|not|so|too|really|my|the best|better|great))\b"#)
    private static func goesFurther(_ words: String) -> Bool { [actsOnIt, actsOnFound, saysOfIt].contains { $0.matches(words) } }

    /// A text without an end that goes on with something to do: "type hello and send it". Which part is the text only a model can tell.
    private static let actsOnIt = HandsPattern(andThen + "(?:send|submit|post|publish|search|save|delete|copy|select|translate|reply"
        + "|отправь|отправить|пошли|перешли|опубликуй|запости|поищи|найди|сохрани|удали|скопируй|выдели|переведи|ответь)" + #"\b"#)
    private static let actsOnFound = HandsPattern(andThen + "(?:play|watch|listen|open|click|press|choose|pick|read|show|tell|give|write|make|create|add|put|buy|order|book|download|compare|summari[sz]e"
        + "|find|check|see|let|message|text|e-?mail|call|print|explain|share|replace|highlight|fix|correct|count|rewrite|convert|install"
        + "|включи|запусти|посмотри|послушай|открой|нажми|выбери|прочитай|прочти|покажи|скажи|расскажи|дай|напиши|запиши|сделай|создай|добавь|поставь|купи|закажи|скачай|сравни"
        + "|сообщи|пришли|позвони|проверь|объясни|распечатай|поделись|замени|исправь|подчеркни|посчитай|узнай|вставь|построй|установи|перескажи|составь|выпиши)" + #"\b"#)
    /// Whatever the verb is: "and turn it into a list", "and get back to me".
    private static let saysOfIt = HandsPattern(andThen + #"[^,;.!]*\b(?:it|them|me|us|him|her|это|его|е[её]|их|мне|нам|ему|ей|им)\b"#)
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
        text = textItself.group(1, in: text) ?? text
        if let quoted = quotation.groups(text)?.dropFirst().compactMap({ $0 }).first { return .type(quoted, into: field) }
        // "Write “I'm late” to Ana": what stands behind the quotation is no part of the text.
        guard text.first.map({ "\"“„«".contains($0) }) != true else { return nil }
        guard !described.matches(text), !actsOnIt.matches(text) else { return nil }
        // A sentence that was spoken gets a full stop of its own.
        if text.hasSuffix("."), !text.hasSuffix("..") { text.removeLast() }
        return text.isEmpty ? nil : .type(text, into: field)
    }
    private static let typing = HandsPattern(
        #"(?s)^(?:(?:in(?:to)?\s+(?:the\s+)?|в\s+(?:поле|строку|графу)\s+)(.+?)(?:\s+(?:field|box))?,?\s+(?:type|введи|напечатай|впечатай)(?::\s*|\s+)(.+)"#
            // To write is to compose, unless the very words are there.
            + #"|(?:type(?:\s+in(?!\s+(?:the|my|this)\b))?|введи|напечатай|печатай|впечатай|(?:write|напиши)(?=:?\s+(?:["“„«]|(?:the word|слово)\s+\S+$)))(?::\s*|\s+)(.+))$"#)
    private static let searching = HandsPattern(#"(?s)^(?:введи|набери|вбей|впиши|(?:на|в)печатай) (?:в|во) (?:(?:строк[уе]|пол[ея]) )?поиск[ае]?:? (.+)$"#)
    private static let intoField = HandsPattern(#"^(.+?)\s+(?:in(?:to)?\s+(?:the\s+)?(.+?)\s+(?:field|box)|в\s+(?:поле|строку|графу)\s+(.+?))[.!]?$"#)
    private static let quotation = HandsPattern(#"^(?:"([^"]+)"|«([^«»]+)»|“([^“”]+)”|„([^„“”]+)[“”])[.!]?$"#)
    private static let textItself = HandsPattern(#"^(?:the\s+(?:text|words?|phrase):?|(?:text|words?|phrase|текст):|(?:слов[оа]|фразу):?)\s+(.+)$"#)
    private static let described = HandsPattern(
        #"^(?:my|your|his|her|their|our|this|that|these|those|the|it|them|some|in|into|on|today'?s|current|faster"#
            + #"|меня|мо[йеёяию]|сво[йеёяию]|наш\w*|ваш\w*|его|е[её]|их|эт\w+|тот|та|то|те|ту|в|во|на|сюда|туда|сегодняшн\w+|текущ\w+|текст"#
            + #"|an? (?:\w+ )?(?:letter|e-?mail|message|reply|answer|note|list|summary|text|poem|story|joke|sentence|paragraph)"#
            + #"|(?:\w+(?:ый|ий|ой|ое|ую) )?(?:письмо|сообщение|ответ|список|стих\w*|рассказ|анекдот|пост|заметку|отч[её]т))\b"#
            + #"|^(?:password|passcode|login|code|name|address|email|date|time|пароль|логин|код|имя|фамилию|адрес|почту|дату|время|номер|документ|файл|страницу|письмо)\W*$"#)

    // MARK: - Everything else

    private static let quit = HandsPattern(#"^(?:close|quit|exit)\s+(?:the\s+)?(.+?)(?:\s+app)?$"#)
    private static let leave = HandsPattern(#"^выйди из (?!(?:системы|просмотра)$)(?:приложения |программы )?(.+)$"#)
    private static let quitRU = HandsPattern(#"^(?:закрой|закрыть|заверши|завершить)\s+(?:приложение\s+|программу\s+)?(.+)$"#)
    private static let quitStops = HandsPattern(#"\b(and|then|to|in|with|tab|window|и|затем|потом|в|с|на|вкладк[уаи]|окн[оа])\b"#)
    /// "The screenshot" is a picture, and no way to Screenshot.
    private static let open = HandsPattern(#"^(?:open|launch|start|(?:switch|go)\s+(?:back\s+)?to)\s+(the\s+(?!screenshots?$))?(.+?)(?:\s+(?:for me|now))?$"#)
    private static let openRU = HandsPattern(
        #"^(?:открой|открыть|запусти|запустить|(?:перейди|переключись|вернись|зайди)\s+(?:в|во|на))\s+(?:мне\s+)?(?:приложение\s+|программу\s+|папку\s+|сайт\s+)?(.+)$"#)
    private static let openStops = HandsPattern(#"\b(and|then|to|in|with|full ?screen|и|затем|потом|в|с|на|для)\b|"# + next)
    private static let show = HandsPattern(#"^show (?:me )?+(?:my )?+(?!(?:how|what|where|who|when|why|which|all)\b)(.+)$|^покажи (?:мне,? )?+(?!(?:как|что|где|кто|когда|куда|почему|сколько|вс[её])\b)(.+)$"#)
    /// "the Calculator app" is Calculator, "the Downloads folder" is Downloads.
    private static let tail = HandsPattern(#"^(.+?)\s+(?:app|folder)$"#)
    private static let turnOn = HandsPattern(#"^(?:включи|включить)\s+(.+)$"#)
    private static let scroll = HandsPattern(
        #"^(?:(?:keep )?scroll(?:ing)?(?: (?:the|this) page)?(?: (up|down))?|(up|down))(?: more| again| further)?(?: a (?:bit|little|lot))?(?: more)?$"#
            + "|^(?:(?:прокрути|прокручивай|пролистай|полистай|листай|промотай|мотай)(?: (?:эту )?страницу)?(?: \(more))*(?: (вниз|вверх|ниже|выше))?|(?:\(more) )*(вниз|вверх|ниже|выше))(?: \(more))*(?: (?:прокрути|пролистай)(?: страницу)?)?$")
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
        (#"reopen (?:the )?(?:last |closed )*tab|верни (?:последнюю )?(?:закрытую )?вкладку|открой (?:последнюю )?закрытую вкладку"#, shortcut([.command, .shift], "t")),
        (#"(?:go to )?(?:the )?next tab|следующая вкладка|переключи вкладку|(?:(?:перейди |переключись )?на )?следующую вкладку"#, shortcut(.control, "tab")),
        (#"(?:go to )?(?:the )?previous tab|предыдущая вкладка|(?:(?:перейди |переключись )?на )?предыдущую вкладку"#, shortcut([.control, .shift], "tab")),
        (#"(?:open )?(?:a )?new window|(?:(?:открой|создай) )?новое окно|(?:create|make|start|add) a new one|(?:создай|сделай|добавь|начни) нов(?:ую|ый|ое)"#, shortcut(.command, "n")),
        (#"close (?:the |this )?(?:current )?window|закр(?:ой|ыть) (?:это |текущее )?окно"#, .window("AXCloseButton")),
        (#"minimi[sz]e(?: (?:the |this )?(?:current )?window)?|сверни(?:ть)?(?: (?:это |текущее )?окно)?"#, .window("AXMinimizeButton")),
        (#"(?:(?:enter|exit|leave|toggle|go|(?:make|open|put) (?:it|(?:(?:the|this) )?window)) )?(?:in(?:to)? )?full ?screen(?: mode)?|(?:включи )?полноэкранный режим"#
            + #"|(?:(?:разверни|раскрой|сделай|открой) )?(?:(?:это )?окно )?(?:(?:на|во) весь|(?:на )?полный) экран|выйди из (?:полноэкранного режима|полного экрана)"#,
         .window("AXFullScreenButton")),
        (#"mission control|show (?:me )?all (?:(?:the|my|open) )*windows|покажи все (?:открытые )?окна"#, .open("Mission Control")),
        (#"(?:go )?back|(?:(?:вернись|перейди|иди) )?назад"#, shortcut(.command, "[")),
        // In Pages the same key moves a paragraph.
        (#"(?:go )?back (?:a|one) page|(?:go (?:back )?to )?(?:the )?previous page|(?:(?:вернись|перейди|иди) )?на (?:предыдущую|прошлую) страницу|предыдущая страница"#, .inBrowser(KeyCombo(modifiers: .command, key: "["))),
        (#"(?:go )?forward|(?:(?:перейди|иди) )?впер[её]д"#, shortcut(.command, "]")),
        (#"(?:reload|refresh)(?: (?:the |this )?page)?|(?:обнови|обновить)(?: (?:эту )?страницу)?|перезагрузи (?:эту )?страницу"#, .inBrowser(KeyCombo(modifiers: .command, key: "r"))),
        (#"zoom in|(?:увеличь|увеличить) (?:масштаб|страницу)|приблизь"#, shortcut(.command, "+")),
        (#"zoom out|(?:уменьши|уменьшить) (?:масштаб|страницу)|отдали"#, shortcut(.command, "-")),
        (#"(?:take )?(?:a )?screen ?shot|(?:сделай )?(?:скрин(?:шот)?(?: экрана)?|снимок экрана)|сними экран|заскринь(?: экран)?"#, screenshot),
        (#"(?:take )?(?:a )?screen ?shot of (?:an? |the )?(?:area|selection|part(?: of the screen)?)|(?:сделай )?(?:скрин(?:шот)?|снимок) (?:области|части)(?: экрана)?"#, shortcut([.command, .shift], "4")),
        (#"enter|return|энтер|интер|эндер|ввод"#, shortcut([], "return")), (#"escape|эскейп"#, shortcut([], "escape")), (#"space|пробел"#, shortcut([], "space")), (#"tab|таб"#, shortcut([], "tab")),
        (#"copy(?: (?:this|that|it|(?:the )?selection|(?:the )?selected text))?|с?копир(?:уй|овать)(?: (?:это|текст|выделенн(?:ое|ый текст)))?"#, shortcut(.command, "c")),
        (#"paste(?: (?:this|that|it|here))?|встав(?:ь|ить)(?: (?:это|сюда|текст|скопированное))?"#, shortcut(.command, "v")),
        (#"cut(?: (?:this|that|it))?|вырежи(?: это)?|вырезать(?: это)?"#, shortcut(.command, "x")),
        (#"(?:delete|erase) (?:the |this |last |previous )*word|(?:удали|сотри) (?:это |последнее )?слово"#, shortcut(.option, "backspace")),
        (#"print(?: (?:it|this|(?:the |this )?(?:page|document)))?|распечатай(?: (?:это|(?:эту )?страницу|(?:этот )?документ))?"#, shortcut(.command, "p")),
        // "Отмена" alone is a word that stops him.
        (#"undo(?: (?:this|that|it))?|отмени(?:ть)? (?:последнее |это )?действие|верни как было"#, shortcut(.command, "z")),
        (#"redo(?: (?:this|that|it))?|(?:верни|повтори(?:ть)?) (?:последнее |это )?действие"#, shortcut([.command, .shift], "z")),
        (#"save(?: (?:this|it|(?:the |this )?(?:file|document)))?|сохрани(?:ть)?(?: (?:это|изменения|(?:этот )?(?:файл|документ)))?"#, shortcut(.command, "s")),
        (#"select (?:all|everything)(?: the text)?|(?:выдели|выделить|выбери|выбрать) (?:вс[её]|весь текст)"#, shortcut(.command, "a")),
        (#"(?:(?:scroll|go) )?(?:all the way )?(?:back )?to (?:the )?(?:very )?top(?: of the page)?"#
            + #"|(?:(?:прокрути|пролистай|листай|перейди) )?(?:в (?:самое )?начало|в самый верх|наверх|до (?:самого )?(?:верха|начала))(?: страницы)?(?: прокрути| пролистай)?"#,
         shortcut([], "home")),
        (#"(?:(?:scroll|go) )?(?:all the way )?to (?:the )?(?:very )?(?:bottom|end)(?: of the page)?"#
            + #"|(?:(?:прокрути|пролистай|листай|перейди) )?(?:в (?:самый )?конец|в самый низ|до (?:самого )?(?:низа|конца))(?: страницы)?(?: прокрути| пролистай)?"#,
         shortcut([], "end")),
        (#"page down|(?:на )?страницу вниз"#, shortcut([], "pagedown")),
        (#"page up|(?:на )?страницу вверх"#, shortcut([], "pageup")),
    ] as [(String, InstantCommand)]).map { (HandsPattern("^(?:\($0.0))$"), $0.1) }

    private static func shortcut(_ modifiers: KeyModifiers, _ key: String) -> InstantCommand { .key(KeyCombo(modifiers: modifiers, key: key)) }

    /// Between one command and the next: a comma, a full stop, "and", "then", or some of them. In Russian the recogniser writes no
    /// commas, so there a verb that tells him to do something is enough.
    private static let joint = HandsPattern(
        #"\s*[,;]\s+(?:(?:and|и|а)\s+)?(?:(?:then|after that|затем|потом|после этого)\s+)?|\s*[.!]\s+(?:(?:then|затем|потом)\s+)?"#
            + #"|\s+(?:(?:and|и|а)\s+)?(?:then|after that|затем|потом|после этого)\s+|\s+(?:and|и|а)\s+|"# + next)
    private static let next = #"\s+(?=(?:"# + verbs + #")\b)"#
    private static let verbs = MacCommand.orders.values.sorted().joined(separator: "|")
}
