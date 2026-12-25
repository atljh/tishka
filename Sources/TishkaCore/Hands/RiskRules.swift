import Foundation

/// What the rules say about one action, before it runs.
enum Verdict: Equatable {
    case allow
    /// Ask the user first, in exactly these words. No yes he gave to anything else stands in for it.
    case ask(String)
    /// Never done, whatever anyone answers.
    case refuse(String)
    /// The rules cannot tell (Return sends a message, but only confirms a search): `description`
    /// goes to the quick check, and `fallback` is the question when that cannot answer.
    case decide(description: String, fallback: String)

    /// The stricter of the two. Whatever either leaves to the quick check, the quick check hears.
    func or(_ other: Verdict) -> Verdict {
        switch (self, other) {
        case (.decide(let one, let question), .decide(let two, _)): .decide(description: "\(one), and \(two)", fallback: question)
        case (.allow, _), (.decide, .ask), (_, .refuse): other
        default: self
        }
    }
}

/// The risk rules: instant, no model. Every action passes them in the gate, so asking first never depends on the
/// model remembering to. Where a key can run something nothing is free; elsewhere a press is judged by what it
/// lands on, as it is at this moment. A list here names what is free, and whatever is not on it asks.
// ponytail: a click on something that has no name and is no control he knows passes, as in an app that shares nothing; naming it would take a vision call.
enum RiskRules {
    /// - Parameter own: the user said it himself, so a shortcut is what he wants.
    static func check(_ action: HandsAction, _ scene: HandsScene, own: Bool = false) -> Verdict {
        switch action {
        case .type, .typeInto, .key, .holdKey, .click, .pressElement, .drag: break
        default: return .allow   // Looking, scrolling, moving, waiting. `open` and `quit_app` are judged by what they name.
        }
        if scene.touched.contains(where: { NeverRead.matches(name: $0.app, bundleID: $0.appID) }) {
            // Nothing of a password manager is ever read, so nobody could tell what this would press.
            return .refuse(tr("I don't touch password managers, so you need to do that yourself.", "Я не трогаю менеджеры паролей: сделайте это сами."))
        }
        // A password typed one key at a time, pasted from a menu or dropped is still a password typed.
        let target = scene.target, into = scene.focus ?? target, pastes = Self.pastes(action, target)
        let writes = pastes || scene.source != nil || action.text != nil || action.combo?.isLetter == true
        if writes, isSecret(into) || place(into) == .system { return .refuse(secretRefusal) }

        let question = Self.question(action, scene), places = scene.touched.compactMap(place)
        if !places.isEmpty, !own || pastes || runs(action) { return place(target) == .lists && selects(action, target) ? .allow : .ask(question) }
        if places.contains(.terminal) { return .allow }   // the user's own words: whatever else he wants there
        // "Paste it here" is all a page has to write to get a password the user copied. Only his own copy, into a text field, is free.
        if pastes, !own, !(scene.copied && isText(into) && onlyPastes(action, target)) { return .ask(question) }

        let verdict: Verdict = switch action {
        case .type(let text), .typeInto(_, let text): letters(target, question).or(text.contains("\n") ? returning(scene, text, question) : .allow)
        case .key(let combo, _), .holdKey(let combo, _): key(combo, scene, own, question)
        case .click(_, .right, _, _): .allow   // only a menu: what is chosen from it is judged by itself
        // It moves something, or drops it where that is opened. Two things without a name look like one.
        case .drag where target.name == nil && !isText(target) || scene.source != target: .ask(question)
        default: clicking(scene, question)
        }
        // One look covers one press: what follows the first can land on something else, except in a box of several lines.
        let twice = action.times > 1 && action.combo.map { moving.matches($0.normalized) } != true
            || target.role != "AXTextArea" && action.text?.dropLast().contains("\n") == true
        // A key held during a click makes it something else.
        return twice || !action.held.isSubset(of: .shift) || scene.behind != nil ? verdict.or(.ask(question)) : verdict
    }

    /// The one thing that is free in Finder, the file panels and the Settings: it selects, or turns a page.
    private static func selects(_ action: HandsAction, _ target: HandsTarget) -> Bool {
        guard case .click(_, .left, 1, []) = action else { return false }
        return ["AXRow", "AXCell", "AXStaticText"].contains(target.role ?? "")
    }

    // MARK: - Keys

    private static func key(_ combo: KeyCombo, _ scene: HandsScene, _ own: Bool, _ question: String) -> Verdict {
        let k = combo.normalized, target = scene.target
        if dangerKeys[k] != nil || combo.plain == "delete" && !isText(target) { return .ask(question) }
        if combo.isLetter { return letters(target, question) }
        let shortcut = Verdict.decide(description: "press the shortcut \(combo.shown) in \(described(target))", fallback: question)
        if combo.plain == "return" { return returning(scene, nil, question).or(k == "return" ? .allow : shortcut) }
        // Space is a click on whatever has the keyboard. A page only scrolls.
        let pressed = combo.plain == "space" && !isText(target) && target.role != "AXWebArea" ? press(target, question) : .allow
        return pressed.or(own || isHarmless(combo, target) ? .allow : shortcut)
    }

    /// Letters with no text field to go into. A page may take each of them as a command; elsewhere it is mostly a list that jumps.
    private static func letters(_ target: HandsTarget, _ question: String) -> Verdict {
        if isText(target) { return .allow }
        return target.role == "AXWebArea" ? .ask(question)
            : .decide(description: "press letters while no text field has the keyboard, so they may work as shortcuts", fallback: question)
    }

    /// What a Return does there: it looks something up, opens an address or sends what stands in the field, and it presses
    /// the window's default button.
    /// - Parameter typed: the text it ends, nil for a key.
    private static func returning(_ scene: HandsScene, _ typed: String?, _ question: String) -> Verdict {
        let target = scene.target, bar = isAddress(target), button = scene.button.map { press($0, question) }
        guard isText(target) else { return press(target, question).or(button ?? .ask(question)) }
        let doing = typed.map { "type \($0.count) characters, where every line break presses Return, into" } ?? "press Return in"
        // What is typed may go on from what stands there, or take its place: an address bar has to hold one of the two.
        let opens = [target.value, typed].compactMap { $0 }.map { opening(target, $0, question) }
        let field: Verdict = bar && target.value?.isEmpty != (typed != nil) ? .ask(question)
            : (bar || isSearch(target)) && target.value != nil && !opens.contains(nil) ? .allow
            : .decide(description: "\(doing) \(described(target))", fallback: question)
        return opens.compactMap { $0 }.reduce(field) { $0.or($1) }.or(button ?? .allow)
    }

    /// A browser looks words up and opens an address. What its bar is called depends on the browser and the language, so every
    /// field of one line is judged by what stands in it: the name can only make that stricter.
    /// - Returns: nil when it may be an address and may be none, such as "ana@example.com", or whatever stands in an address
    ///   bar that does not say.
    private static func opening(_ field: HandsTarget, _ text: String?, _ question: String) -> Verdict? {
        guard let line = text?.trimmingCharacters(in: .whitespacesAndNewlines) else { return isAddress(field) ? nil : .allow }
        // Browsers take "%2E", and every other character that looks like a dot, for a dot.
        if field.role == "AXTextArea" || line.isEmpty || words.matches(line.precomposedStringWithCompatibilityMapping) { return .allow }
        if webAddress.matches(line) { return OpenRules.link(line.contains("://") ? line : "https://" + line) }
        return bareScheme.matches(line) || isAddress(field) ? .ask(question) : nil   // `javascript:` runs in the page
    }
    /// Also a number, a date and a time: up to four digits are no host, and a longer number is one.
    private static let words = HandsPattern(#"^(@?[^\s.:/\\%。@?]*[.?!]*|\W?\d{1,4}(([.:/])\d{1,4}(\3\d{1,4})?)?\W?)( .*)?$"#)
    private static let webAddress = HandsPattern(#"^(https?://)?[a-z0-9-]+(\.[a-z0-9-]+)+(:\d+)?([/?#].*)?$"#)
    private static let bareScheme = HandsPattern(#"^(javascript:|[a-z][a-z0-9+.-]*:\S)"#)

    /// Combos that do something drastic by themselves, after `KeyCombo.normalized`.
    private static let dangerKeys: [String: (en: String, ru: String)] = [
        "cmd+q": ("It quits the app.", "Это закроет приложение."),
        "cmd+delete": ("It moves it to the Trash.", "Это отправит выбранное в Корзину."),
        "cmd+shift+delete": ("It empties the Trash.", "Это очистит Корзину."),
        "cmd+alt+delete": ("It deletes it right away.", "Это удалит выбранное сразу, мимо Корзины."),
        "cmd+alt+shift+delete": ("It empties the Trash without asking.", "Это очистит Корзину без вопросов."),
        "cmd+shift+q": ("It logs you out.", "Это завершит сеанс."),
        "cmd+alt+shift+q": ("It logs you out right away.", "Это сразу завершит сеанс."),
        "cmd+alt+shift+escape": ("It force-quits the app.", "Это принудительно завершит приложение."),
    ]
    /// Moving around, and editing that can be undone: the same in every app, and as often as he likes.
    private static let moving = HandsPattern(#"^(\w+\+)*(left|right|up|down|home|end|pageup|pagedown|tab|escape|delete)$"#)
    /// Opening and closing windows, copying, undoing. Any other shortcut may send, run or delete.
    private static let common = HandsPattern(#"^(alt\+)?(shift\+)?space$|^cmd\+([acfghlmnotvwxz0-9,+=\[\]`-]|space)$|^cmd\+shift\+[gntz+=\[\]`]$"#)
    /// The Mac's own editing keys. Outside a text field ctrl+d and ctrl+h delete what is selected.
    private static let editing = HandsPattern(#"^ctrl\+[abdefhknpty]$"#)

    private static func isHarmless(_ combo: KeyCombo, _ target: HandsTarget) -> Bool {
        [moving, common].contains { $0.matches(combo.normalized) } || isText(target) && editing.matches(combo.normalized)
    }

    /// What asks even when the user said it himself, where a key can run something: it runs the line, a script or the selected file.
    private static func runs(_ action: HandsAction) -> Bool {
        action.combo.map { dangerKeys[$0.normalized] != nil || runKey.matches($0.normalized) } ?? false
    }
    private static let runKey = HandsPattern(#"(^|\+)return$|(^|\+)ctrl\+(\w+\+)*[jmo]$|^cmd\+(\w+\+)*(o|r|down)$"#)

    /// Whether it puts in what somebody copied, or copies something itself. A password is never his own copy.
    static func pastes(_ action: HandsAction, _ target: HandsTarget) -> Bool { uses(pasteKey, pasteTitle, action, target) }
    static func copies(_ action: HandsAction, _ target: HandsTarget) -> Bool { uses(copyKey, copyTitle, action, target) && !isSecret(target) }

    private static func uses(_ key: HandsPattern, _ title: HandsPattern, _ action: HandsAction, _ target: HandsTarget) -> Bool {
        action.combo.map { key.matches($0.normalized) } ?? (controlRoles.contains(target.role ?? "") && title.matches(target.name ?? ""))
    }
    /// "Paste Selection" is not the clipboard, and "Paste and Go" opens what it pastes.
    private static func onlyPastes(_ action: HandsAction, _ target: HandsTarget) -> Bool {
        action.combo.map { $0.normalized == "cmd+v" } ?? ["paste", "вставить"].contains(target.name?.lowercased() ?? "")
    }
    private static let pasteKey = HandsPattern(#"^(cmd|ctrl)\+(\w+\+)*v$"#), pasteTitle = HandsPattern(#"^(paste|вставить)\b"#)
    private static let copyKey = HandsPattern(#"^cmd\+[cx]$"#), copyTitle = HandsPattern(#"^(copy|cut|копировать|скопировать|вырезать)\b"#)

    // MARK: - Clicks and presses

    /// A click presses what it lands on, and on the row under an address bar, whatever that is called, it opens what is typed there.
    private static func clicking(_ scene: HandsScene, _ question: String) -> Verdict {
        let pressed = press(scene.target, question)
        guard let focus = scene.focus, mayOpen(scene) else { return pressed }
        let address = focus.value.map { "the \($0.count) characters in another field as a web address" } ?? "an address that nobody can read"
        return (pressed == .allow ? .decide(description: "click \(described(scene.target))", fallback: question) : pressed)
            .or(opening(focus, focus.value, question) ?? .decide(description: "maybe open \(address)", fallback: question))
    }
    /// Whether the field with the keyboard may hold an address, and the click lands elsewhere.
    static func mayOpen(_ scene: HandsScene) -> Bool {
        scene.focus.map { !isText(scene.target) && opening($0, $0.value, "") != .allow } ?? false
    }

    private static func press(_ target: HandsTarget, _ question: String) -> Verdict {
        let name = target.name ?? "", role = target.role ?? ""
        // A tab is named after its page, whatever that page is about.
        let tab = target.subrole == "AXTabButton", control = controlRoles.contains(role) && !tab
        if RiskWords.isHarmless(name) { return .allow }
        // One click opens a file in a browser's downloads and among the recent items.
        if RiskWords.matches(name, control: control) || !tab && RiskWords.isProgram(name) { return .ask(question) }
        // These only open a menu, and what is chosen from it is judged by itself.
        guard control, name.isEmpty || !["AXMenuBarItem", "AXMenuButton", "AXPopUpButton"].contains(role) else { return .allow }
        return .decide(description: name.isEmpty ? "press a button that does not say what it does" : "press the button \(described(target))", fallback: question)
    }

    // MARK: - What a target is

    /// Where a key can run something. There only looking, scrolling and moving the pointer are free.
    enum Place {
        /// Return runs the line. A page or another app can have one inside.
        case terminal
        /// Launchers, script apps, code editors, and the screens of other computers.
        case runner
        /// Finder and its like, the file panels, System Settings, Control Center.
        case lists
        /// The system's own dialogs: permissions, passwords, downloaded apps.
        case system
    }

    /// By the app, whatever the thing with the keyboard claims to be, and by its name for a terminal inside something else:
    /// "Terminal input" is xterm.js, "Terminal 1, zsh" VS Code's own, "Console prompt" Chrome's.
    // ponytail: names and bundle ids, since names get translated; one that is missing here is treated like any other app.
    static func place(_ target: HandsTarget) -> Place? {
        func isOne(_ of: HandsPattern) -> Bool { [target.app, target.appID].contains { $0.map(of.matches) ?? false } }
        if terminalName.matches(target.name ?? "") || isOne(terminals) { return .terminal }
        return isOne(lists) ? .lists : isOne(runners) ? .runner : isOne(dialogs) ? .system : nil
    }

    private static let terminalName = HandsPattern(#"^(terminal (input|\d+)|терминал \d+|console prompt)\b"#)
    private static let terminals = HandsPattern(
        #"term(inal|ius|2?\b)|shell\b|\bssh\b|panic\.prompt|ghostty|\bwarp\b|kitty|alacritty|\bhyper\b|\btabby\b|\brio\b|xquartz|securecrt"#)
    private static let runners = HandsPattern(
        #"^com\.apple\.(dock|campo|launchpad|apps\.launcher|script|automator|shortcuts|workflowkit|sharing|dt\.|playgrounds|screensharing|remotedesktop|screencontinuity)"#
            + #"|spotlight|\bsiri\b|raycast|\balfred\b|launchbar|quicksilver|keyboard ?maestro|hammerspoon|bettertouchtool|script ?debugger"#
            + #"|^code\b|visual studio|vscod|cursor|\.230313mzl4w4u92$|windsurf|antigravity|\bkiro\b|\btrae\b|\bzed\b|jetbrains|android.studio|\bnova\b|\bide\b"#
            + #"|emacs|vim\b|neovide|sublime|textmate|bbedit|coteditor|coderunner|rstudio|jupyter|matlab"#
            + #"|remote desktop|\brdc\b|\bvnc|teamviewer|anydesk|rustdesk|citrix|nomachine|splashtop|parsec|parallels|vmware|virtualbox|\butm\b"#)
    private static let lists = HandsPattern(
        #"^com\.apple\.(finder|appkit\.xpc\.openandsavepanelservice|controlcenter|.*(settings|preference).*)$|\b(forklift|path finder|commander one|qspace|marta)\b"#)
    /// The system's own helpers are named alike, so one that a new macOS brings is known as well. The menu bar's is none of them.
    private static let dialogs = HandsPattern(
        #"^com\.apple\.(?!.*menu).*(agent|angel|service|helper|server|host|warn|alert|usernotificationcenter|notificationcenterui|installer|loginwindow)$"#)

    static let controlRoles: Set<String> = ["AXButton", "AXMenuItem", "AXMenuBarItem", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton", "AXSwitch"]
    static func isText(_ target: HandsTarget) -> Bool { ["AXTextField", "AXTextArea", "AXComboBox"].contains(target.role ?? "") }

    static func isSecret(_ target: HandsTarget?) -> Bool {
        target?.subrole == "AXSecureTextField" || secretName.matches(target?.name ?? "")
    }

    /// Return in a search field only finds things. A box of several lines is where messages are written, whatever it is
    /// called, and one that finds commands runs them.
    static func isSearch(_ target: HandsTarget) -> Bool {
        let name = RiskWords.fold(target.name ?? "")
        return target.role != "AXTextArea" && !RiskWords.matches(name, control: false) && !commandName.matches(name)
            && (target.subrole == "AXSearchField" || searchName.matches(name))
    }

    /// A browser's address bar, by what the browsers call theirs in English and in Russian.
    static func isAddress(_ target: HandsTarget) -> Bool {
        ["AXTextField", "AXComboBox"].contains(target.role ?? "") && addressName.matches(target.name ?? "")
    }

    /// What a click hit, for the record of what ran: a control's own title, never a secret one.
    static func pressedTitle(_ target: HandsTarget?) -> String? {
        guard let target, controlRoles.contains(target.role ?? ""), !isSecret(target) else { return nil }
        return target.name
    }

    private static let secretName = HandsPattern(
        #"pass(word|code|phrase)|\bpin\b|cvv|cvc|card ?number|security code|one[- ]time|\botp\b|2fa|verification code|api key|secret"#
            + #"|парол|\bпин\b|пин-?код|номер карты|код безопасности|одноразов|код подтверждения|код из (смс|sms)|кодовое слово|секрет"#)
    private static let searchName = HandsPattern(#"^(find|filter)\b|\bsearch\b|^(найти|фильтр)\b|\bпоиск\b"#)
    private static let commandName = HandsPattern("command|команд")
    private static let addressName = HandsPattern(
        #"address and search|address (bar|field)|smart search|(enter|type) (an? )?(address|url|website)|web address"#
            + #"|адресная строка|адрес и строка поиска|смарт-поиск|или (введите )?(адрес|url)"#)

    // MARK: - Words

    static var secretRefusal: String {
        tr("That looks like a password or code field, so you need to type that yourself.",
           "Похоже, это поле для пароля или кода: его нужно заполнить самому.")
    }

    static var tooLong: String {
        tr("That is too long to show you before it runs, so you need to do it yourself.",
           "Это слишком длинно, чтобы показать вам заранее, поэтому сделайте это сами.")
    }

    /// What it lands on, inside a question.
    private static func what(_ target: HandsTarget?) -> String { target?.name?.named ?? tr("something without a name", "что-то без названия") }

    /// The target as the quick check reads it: of what stands in a field, only how much that is.
    private static func described(_ target: HandsTarget) -> String {
        (target.name?.clipped(60).jsonQuoted ?? "something without a name") + (target.value.map { ", which holds \($0.count) characters" } ?? "")
    }

    /// The whole question, whichever rule asks it: what he will do, to what, where, and what the user cannot tell from that.
    private static func question(_ action: HandsAction, _ scene: HandsScene) -> String {
        let target = scene.target, places = scene.touched.compactMap(place), returns = action.pressesReturn
        let here = scene.app(of: target).map { tr(" in \($0.name)", " в \($0.name)") } ?? ""
        let from = scene.crossesApps ? scene.app(of: scene.source).map { tr(" from \($0.name)", " из \($0.name)") } ?? "" : ""
        let times = action.times > 1 ? " ×\(action.times)" : "", held = KeyCombo(modifiers: action.held).shown
        let it = what(target) + times + here + (held.isEmpty ? "" : tr(", holding \(held)", ", удерживая \(held)"))
        // A terminal is named after whatever runs in it.
        let name = place(target) == .terminal ? nil : target.name?.named, control = controlRoles.contains(target.role ?? "")
        let at = (name.map { control ? tr(" on \($0)", " на \($0)") : tr(" in \($0)", " в \($0)") } ?? "") + here

        var text = switch action {
        case .type(let words), .typeInto(_, let words):
            tr("Type \(words.jsonQuoted)", "Напечатать \(words.jsonQuoted)") + (returns ? tr(" and press Return", " и нажать Return") : "") + at
        case .key(let combo, _): tr("Press \(combo.shown)", "Нажать \(combo.shown)") + times + at
        case .holdKey(let combo, let seconds):
            tr("Press \(combo.shown) for \(Int(seconds.rounded(.up))) s", "Нажать \(combo.shown) на \(Int(seconds.rounded(.up))) с") + at
        case .drag: tr("Drag \(what(scene.source))\(from) onto \(it)", "Перетащить \(what(scene.source))\(from) на \(it)")
        case .click(_, .right, _, _): tr("Right-click \(it)", "Нажать правой кнопкой \(it)")
        case .click(_, .middle, _, _): tr("Middle-click \(it)", "Нажать средней кнопкой \(it)")
        default: tr("Click \(it)", "Нажать \(it)")
        }
        text += "?"
        func add(_ sentence: String) { text += " " + sentence }

        let danger = action.combo.flatMap { dangerKeys[$0.normalized] }
        if let danger { add(tr(danger.en, danger.ru)) }
        if pastes(action, target) {
            if places.isEmpty {
                add(scene.copied ? tr("That pastes what I copied.", "Это вставит то, что я скопировал.")
                    : tr("That pastes what is on the clipboard, and I didn't put it there.", "Это вставит то, что лежит в буфере обмена, а положил это туда не я."))
            } else if onlyPastes(action, target), let clip = scene.clip?.text {
                add(tr("That pastes \(clip.jsonQuoted).", "Это вставит \(clip.jsonQuoted)."))
            } else {
                add(tr("I can't show you what that pastes.", "Я не могу показать, что при этом вставится."))
            }
        } else if !places.isEmpty, returns || action.combo != nil {
            // What the screen shows there is the truth, whoever wrote it.
            add(returns && places.contains(.terminal) ? tr("It runs what is on the line there.", "Это выполнит то, что набрано там в строке.")
                : tr("It can run or open what is typed or selected there.", "Это может запустить или открыть то, что там набрано или выбрано."))
        }
        if returns, !places.contains(.terminal), let button = scene.button {
            add(tr("That presses \(what(button)).", "Это нажмёт \(what(button))."))
        } else if returns, places.isEmpty, !isText(target) {
            add(tr("I can't tell which button that presses.", "Я не знаю, какую кнопку это нажмёт."))
        }
        if places.isEmpty, danger == nil, !isText(target) {
            if action.text != nil || action.combo?.isLetter == true {
                add(tr("No text field seems to have the keyboard, so letters may work as shortcuts.", "Похоже, курсор не в текстовом поле: буквы могут сработать как команды."))
            } else if action.combo?.plain == "delete" {
                add(tr("It can delete what is selected there.", "Это может удалить то, что там выбрано."))
            }
        }
        if mayOpen(scene) {
            add(scene.focus?.value.map { tr("The address \($0.jsonQuoted) is typed in, and this may open it.", "Там набран адрес \($0.jsonQuoted), и это может его открыть.") }
                ?? tr("I can't read what the address bar says, and this may open it.", "Я не могу прочитать адрес в адресной строке, а это может его открыть."))
        }
        if let window = scene.behind { add(tr("That is behind the front window, in \(window).", "Это позади переднего окна, в \(window).")) }

        // What a Return or a shortcut would send is read off the field: all of it, or where to read it. Never a part.
        let sends = returns || action.combo.map { !$0.isLetter && !isHarmless($0, target) } == true
        guard sends, places.isEmpty, danger == nil, isText(target), target.value != "" else { return text }
        guard let value = target.value else {
            return text + " " + tr("I can't read what stands there: look before you answer.", "Я не могу прочитать, что там написано: посмотрите, прежде чем отвечать.")
        }
        let whole = text + " " + tr("It says \(value.jsonQuoted).", "Там написано \(value.jsonQuoted).")
        return whole.fitsAQuestion ? whole : text + " " + tr("\(value.count) characters stand there: read them before you answer.",
            "Там \(value.count) \(L10n.plural(value.count, "символ", "символа", "символов")): прочитайте их, прежде чем отвечать.")
    }
}
