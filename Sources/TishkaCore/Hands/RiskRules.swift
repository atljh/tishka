import Foundation

/// What the rules say about one action, before it runs.
public enum Verdict: Sendable, Equatable {
    case allow
    /// Ask the user first, in exactly these words. No yes he gave to anything else stands in for it.
    case ask(String)
    /// Never done, whatever anyone answers.
    case refuse(String)
    /// The rules cannot tell (Return sends a message, but only confirms a search): `description`
    /// goes to the quick check, and `fallback` is the question when that cannot answer.
    case decide(description: String, fallback: String)
}

/// The risk rules: instant, no model. Every action passes them in the gate, so asking first never
/// depends on the model remembering to.
// ponytail: a click on something that has no name and is no control he knows passes, as in an app that shares nothing; naming it would take a vision call.
public enum RiskRules {
    /// - Parameters:
    ///   - target: what it lands on. nil: nothing is known.
    ///   - source: what a drag picks up.
    ///   - typed: what he typed at that prompt and has not run yet.
    ///   - own: the user said it himself, so a shortcut is what he wants.
    public static func check(_ action: HandsAction, target: HandsTarget?, source: HandsTarget? = nil, typed: String = "", own: Bool = false) -> Verdict {
        let target = target ?? HandsTarget()
        switch action {
        case .type(let text), .typeInto(_, let text):
            return typing(text, target, typed)
        case .key(let combo, let repeats):
            return key(combo, combo.shown + (repeats > 1 ? " ×\(repeats)" : ""), target, typed, own)
        case .holdKey(let combo, let seconds):
            let n = Int(seconds.rounded(.up))
            return key(combo, tr("\(combo.shown) for \(n) s", "\(combo.shown) на \(n) с"), target, typed, own)
        case .click(_, .right, _, _):
            return .allow   // only a menu: what is chosen from it is judged by itself
        case .click(_, _, let count, _) where count > 1:
            return press(target, typed, twice: true) { tr("Double-click \($0)", "Дважды щёлкнуть \($0)") }
        case .click, .pressElement:
            return press(target, typed) { tr("Click \($0)", "Нажать \($0)") }
        case .drag:
            if let source, let from = source.app, let to = target.app,
               !HandsApp(name: from, bundleID: source.appID).isSame(as: HandsApp(name: to, bundleID: target.appID)) {
                return .ask(tr("Drag \(what(source)) from \(from) onto \(what(target))", "Перетащить \(what(source)) из \(from) на \(what(target))") + here(target) + "?")
            }
            return press(target, typed) { tr("Drag onto \($0)", "Перетащить на \($0)") }
        case .quitApp(let app):
            return .ask(tr("Quit \(app)?", "Закрыть \(app)?"))
        default:
            // Looking, scrolling, moving, waiting. `open` is judged by where it leads (OpenRules).
            return .allow
        }
    }

    // MARK: - Typing

    private static func typing(_ text: String, _ target: HandsTarget, _ typed: String) -> Verdict {
        if isSecret(target) || place(target) == .system { return .refuse(secretRefusal) }
        if let stray = Self.stray(tr("Type \(text.jsonQuoted)", "Напечатать \(text.jsonQuoted)"), target) { return stray }
        guard text.contains("\n") else { return .allow }
        // Everything before the last line break runs. Asked even when that is nothing.
        let line = typed + text
        let runs = String(line[..<line.lastIndex(of: "\n")!])
        switch place(target) {
        case .shell, .launcher: return askRun(tr("Press Return", "Нажать Return") + here(target), runs)
        case .runner: return .allow   // a script is many lines; its buttons and shortcuts are what runs it
        default: break
        }
        if isAddress(target) { return opening(runs, target) }
        let breaks = text.filter { $0 == "\n" }.count
        return .decide(description: "type \(text.count) characters with \(breaks) line \(breaks == 1 ? "break" : "breaks"), each of which presses Return, into \(described(target))",
                       fallback: tr("Type \(text.jsonQuoted) and press Return", "Напечатать \(text.jsonQuoted) и нажать Return") + inside(target) + "?")
    }

    /// Letters with no text field to go into. A page may take each of them as a command; elsewhere it is mostly a list that jumps.
    private static func stray(_ doing: String, _ target: HandsTarget) -> Verdict? {
        guard let role = target.role, !textRoles.contains(role), place(target) != .shell else { return nil }
        let question = doing + here(target) + "? "
            + tr("No text field has the keyboard there, so letters may work as shortcuts.", "Курсор там не в текстовом поле, поэтому буквы могут сработать как команды.")
        return role == "AXWebArea" ? .ask(question)
            : .decide(description: "press letters while no text field has the keyboard, so they may work as shortcuts", fallback: question)
    }

    // MARK: - Keys

    private static func key(_ combo: KeyCombo, _ shown: String, _ target: HandsTarget, _ typed: String, _ own: Bool) -> Verdict {
        let k = combo.normalized, plain = combo.plain, text = textRoles.contains(target.role ?? "")
        let letter = plain.count == 1 && combo.modifiers.isDisjoint(with: [.command, .control])
        let pressing = tr("Press \(shown)", "Нажать \(shown)")
        // A password typed one key at a time, or pasted, is still a password typed.
        if isSecret(target) || place(target) == .system, letter || TerminalRules.pasteKey.matches(k) { return .refuse(secretRefusal) }
        if let danger = dangerKeys[k] { return .ask("\(pressing)? \(tr(danger.en, danger.ru))") }

        if runs(combo, target) { return isAddress(target) ? opening(typed, target) : askRun(pressing + here(target), typed) }
        switch place(target) {
        case .shell where stopKey.matches(k) && !own:
            return .decide(description: "press \(shown) in a terminal, which ends whatever runs there",
                           fallback: pressing + here(target) + "? " + tr("It can end what runs there.", "Это может остановить то, что там выполняется."))
        case .files where openKey.matches(k) || (plain == "return" && !text):
            return .ask(pressing + here(target) + "? " + tr("It can open what is selected there.", "Это может открыть то, что там выбрано."))
        case .system where plain == "return" || plain == "space":
            return .ask(pressing + inside(target) + "?")
        default: break
        }

        // Return or Space is a click on whatever has the keyboard. A page only scrolls, and a terminal is named after what runs in it.
        if plain == "return" || plain == "space", !text, target.role != "AXWebArea", place(target) != .shell {
            let verdict = press(target, typed) { tr("Press \($0)", "Нажать \($0)") }
            if verdict != .allow { return verdict }
        }
        if plain == "return" {
            if k == "return", isSearch(target) || place(target) == .runner { return .allow }
            return .decide(description: "press \(shown) in \(described(target))", fallback: pressing + inside(target) + "?")
        }
        if plain == "delete", !text, place(target) != .shell {
            return .ask(pressing + here(target) + "? " + tr("It can delete what is selected there.", "Это может удалить то, что там выбрано."))
        }
        if letter, let stray = Self.stray(pressing, target) { return stray }
        if own || harmless.matches(k) { return .allow }
        return .decide(description: "press the shortcut \(shown) in \(described(target))", fallback: pressing + here(target) + "?")
    }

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
    /// Moving around, editing that can be undone, and opening or closing windows: the same in every app.
    /// Any other shortcut may send, run or delete, so the quick check has a look at it first.
    private static let harmless = HandsPattern(#"^(\w+\+)*(left|right|up|down|home|end|pageup|pagedown|tab|escape|delete)$"#
        + #"|^(alt\+)?(shift\+)?(.|space)$|^ctrl\+[abcdefghklnprtuwyz]$"#
        + #"|^cmd\+([acfghlmnotvwxz0-9,+=\[\]`-]|space)$|^cmd\+shift\+[gntz+=\[\]`]$"#)
    /// A shell takes ctrl+j, ctrl+m and ctrl+o as Return.
    private static let runKey = HandsPattern(#"(^|\+)return$|(^|\+)ctrl\+(\w+\+)*[jmo]$"#)
    private static let stopKey = HandsPattern(#"^ctrl\+[cdz\\]$"#)
    /// What opens the selected file.
    private static let openKey = HandsPattern(#"^cmd\+(\w+\+)*(o|down)$"#)

    /// Whether the key runs, or opens, what was typed there.
    static func runs(_ combo: KeyCombo, _ target: HandsTarget) -> Bool {
        let k = combo.normalized
        switch place(target) {
        case .shell, .launcher: return runKey.matches(k)
        case .runner: return !harmless.matches(k) && !(combo.plain == "return" && textRoles.contains(target.role ?? ""))
        default: return isAddress(target) && combo.plain == "return"
        }
    }

    // MARK: - Clicks and presses

    private static func press(_ target: HandsTarget, _ typed: String, twice: Bool = false, _ doing: (String) -> String) -> Verdict {
        let name = target.name ?? ""
        // A tab is named after its page, whatever that page is about.
        let tab = target.subrole == "AXTabButton", control = controlRoles.contains(target.role ?? "") && !tab
        let place = Self.place(target), text = textRoles.contains(target.role ?? "")
        if runsWhenPressed(target) { return askRun(doing(what(target)) + here(target), typed) }
        switch place {
        case .system where !text,
             .settings where control && !name.hasSuffix("…"),   // a button with "…" only opens the next window
             .files where twice || openTitle.matches(name):
            return .ask(doing(what(target)) + here(target) + "?")
        default: break
        }
        // One click opens a file in a browser's downloads, in the Dock and among the recent items. In Finder it only selects.
        if OpenRules.isProgram(name), place != .files, !text, !tab { return .ask(doing(what(target)) + here(target) + "?") }
        if RiskWords.matches(name, control: control) { return .ask(doing(what(target)) + "?") }
        guard control else { return .allow }
        if name.isEmpty {
            return .decide(description: "press a button that does not say what it does", fallback: doing(what(target)) + here(target) + "?")
        }
        // "Open Shortcuts" on a browser's own dialog lets a page start an app. "Save" keeps a draft, or changes a setting.
        // "Get" installs, in the App Store. "Continue" shows the next page, or hands an account to another site.
        if openTitle.matches(name) || vagueTitle.matches(name), !name.hasSuffix("…") {
            return .decide(description: "press the button \(described(target))", fallback: doing(what(target)) + "?")
        }
        return .allow
    }

    /// Whether pressing it starts something: a launcher's result, or a button of an app that runs scripts.
    static func runsWhenPressed(_ target: HandsTarget) -> Bool {
        switch place(target) {
        case .launcher: !textRoles.contains(target.role ?? "")
        case .runner: controlRoles.contains(target.role ?? "")
        default: false
        }
    }

    // MARK: - What a target is

    /// Apps where an ordinary press or key does more than it does elsewhere.
    enum Place {
        /// A line break runs whatever is on the line: terminals, and code editors with one inside.
        case shell
        /// Return, or a click on a result, starts it.
        case launcher
        /// Its buttons and shortcuts run scripts.
        case runner
        /// Opening something there can start it, or hand it to a web page: Finder and the file panels.
        case files
        /// Every switch changes a setting.
        case settings
        /// The system's own dialogs: permissions, passwords, downloaded apps. Every button answers one.
        case system
    }

    static func place(_ target: HandsTarget) -> Place? {
        if let known = places[(target.appID ?? "").lowercased()] { return known }
        let app = [target.app, target.appID].compactMap { $0 }
        if app.contains(where: launcherApp.matches) { return .launcher }
        if shellName.matches(target.name ?? "") { return .shell }
        // Matched on the name and on the bundle id, since names get translated. One-line boxes (find, go
        // to file) are not shells; a target with no role at all is, because some terminals share nothing.
        guard !["AXTextField", "AXComboBox"].contains(target.role ?? "") else { return nil }
        return app.contains { shellApp.matches($0) || shellIDs.contains($0.lowercased()) } ? .shell : nil
    }

    static func isShell(_ target: HandsTarget?) -> Bool { target.map { place($0) == .shell } ?? false }

    private static let places: [String: Place] = [
        "com.apple.spotlight": .launcher,
        "com.apple.scripteditor2": .runner, "com.apple.automator": .runner, "com.apple.shortcuts": .runner, "com.apple.dt.xcode": .runner,
        "com.apple.finder": .files, "com.apple.appkit.xpc.openandsavepanelservice": .files,
        "com.apple.systempreferences": .settings, "com.apple.controlcenter": .settings,
        "com.apple.securityagent": .system, "com.apple.authorizationhost": .system, "com.apple.localauthentication.uiagent": .system,
        "com.apple.localauthenticationremoteservice": .system, "com.apple.appkit.xpc.trusteduiservice": .system,
        "com.apple.usernotificationcenter": .system, "com.apple.notificationcenterui": .system, "com.apple.coreservices.uiagent": .system,
        "com.apple.installer": .system, "com.apple.loginwindow": .system,
    ]
    private static let launcherApp = HandsPattern(#"raycast|\balfred\b|launchbar"#)
    private static let shellApp = HandsPattern(
        #"terminal|termius|iterm|ghostty|\bwarp\b|kitty|alacritty|wezterm|\bhyper\b|\btabby\b|\brio\b|^code\b|visual studio code|vscod"#
            + #"|cursor|windsurf|antigravity|\bkiro\b|\bzed\b|jetbrains|android.studio|\bnova\b|emacs|macvim"#)
    /// Bundle ids that say nothing about what the app is.
    private static let shellIDs: Set<String> = ["com.todesktop.230313mzl4w4u92"]   // Cursor
    /// A terminal or a console inside an editor or a web page, whatever box it claims to be: xterm.js says that
    /// its own has one line. "Terminal 1, zsh" is VS Code's, "Console prompt" Chrome's.
    private static let shellName = HandsPattern(#"^(terminal (input|\d+)|терминал \d+|console prompt)\b"#)

    static let controlRoles: Set<String> = ["AXButton", "AXMenuItem", "AXMenuBarItem", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton", "AXSwitch"]
    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox"]

    static func isSecret(_ target: HandsTarget?) -> Bool {
        target?.subrole == "AXSecureTextField" || secretName.matches(RiskWords.fold(target?.name ?? ""))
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
    /// "Open" and its kin: in Finder's menus and on a file panel's button they open a file.
    private static let openTitle = HandsPattern(#"^(open|choose|upload|save|открыть|выбрать|загрузить|сохранить)\b"#)
    private static let vagueTitle = HandsPattern(#"^(get|add|continue|получить|добавить|продолжить)\b"#)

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
    static func what(_ target: HandsTarget) -> String { target.name?.named ?? tr("something without a name", "что-то без названия") }

    private static func here(_ target: HandsTarget) -> String { target.app.map { tr(" in \($0)", " в \($0)") } ?? "" }

    private static func inside(_ target: HandsTarget) -> String { target.name.map { tr(" in \($0.named)", " в \($0.named)") } ?? here(target) }

    /// The whole line, neither cut nor trimmed: whatever is left out is where a second command hides.
    private static func askRun(_ doing: String, _ line: String) -> Verdict {
        guard !line.allSatisfy(\.isWhitespace) else { return .ask(doing + "? " + tr("I can't tell what that would run.", "Я не знаю, что при этом запустится.")) }
        return .ask(doing + "? " + tr("I typed \(line.jsonQuoted).", "Я набрал \(line.jsonQuoted).") + changed(line))
    }

    /// Return in an address bar looks words up, and opens an address.
    private static func opening(_ typed: String, _ target: HandsTarget) -> Verdict {
        let line = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else {
            return .ask(tr("Press Return", "Нажать Return") + inside(target) + "? " + tr("I can't tell what that would open.", "Я не знаю, что при этом откроется."))
        }
        let ask = Verdict.ask(tr("Open \(line.jsonQuoted)", "Открыть \(line.jsonQuoted)") + here(target) + "?" + changed(line))
        if line.contains("[") || line.contains("\n") { return ask }
        // Browsers take "%2E", and every other character that looks like a dot, for a dot.
        if !line.precomposedStringWithCompatibilityMapping.prefix(while: { !$0.isWhitespace }).contains(where: { ".:/\\%。".contains($0) }) { return .allow }
        return webAddress.matches(line) ? OpenRules.link(line.contains("://") ? line : "https://" + line) : ask   // `javascript:` runs in the page
    }
    private static let webAddress = HandsPattern(#"^(https?://)?[a-z0-9-]+(\.[a-z0-9-]+)+(:\d+)?([/?#].*)?$"#)

    private static func changed(_ line: String) -> String {
        line.contains("[") ? tr(" Keys and clicks can change the line, so check it there.", " Клавиши и щелчки могли изменить строку, проверьте её там.") : ""
    }

    /// The target as the quick check reads it.
    static func described(_ target: HandsTarget) -> String { target.name?.clipped(60).jsonQuoted ?? "something without a name" }
}
