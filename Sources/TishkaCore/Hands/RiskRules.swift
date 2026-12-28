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
            return .refuse(passwordManager)   // nothing of it is ever read, so nobody could tell what this would press
        }
        // A password typed one key at a time, pasted from a menu or dropped is still a password typed.
        let target = scene.target, into = scene.focus ?? target, pastes = Self.pastes(action, target), writes = Self.writes(action, scene)
        if writes, isSecret(into) || place(into) == .system { return .refuse(secretRefusal) }

        // A calculator has nothing to send, to run or to lose. What its menus and the shortcuts do is not its own business only.
        if scene.touched.allSatisfy({ $0.appID == "com.apple.calculator" }), target.role?.hasPrefix("AXMenu") != true,
           action.combo?.modifiers.isSubset(of: .shift) != false { return .allow }

        // A square of the Mac's own chessboard.
        if scene.touched.allSatisfy({ $0.appID == "com.apple.Chess" }), target.role == "AXButton", !action.usesKeyboard, ChessBoard.square(in: target.name) != nil { return .allow }

        let question = Self.question(action, scene), places = scene.touched.compactMap(place)
        if !places.isEmpty, !own || pastes || runs(action) { return place(target) == .lists && browses(action, target) ? .allow : .ask(question) }
        if own, !action.usesKeyboard { return scene.behind == nil ? named(target, places, question) : .ask(question) }
        if places.contains(.terminal) { return .allow }   // the user's own words: whatever else he wants there
        if writes, !own, mayBeSecret(into) { return .ask(question) }
        // "Paste it here" is all a page has to write to get a password the user copied. Only his own copy, into a text field, is free.
        if pastes, !own, !(scene.copied && isText(into) && onlyPastes(action, target)) { return .ask(question) }

        let verdict: Verdict = switch action {
        case .type(let text), .typeInto(_, let text, _): letters(target, question).or(text.contains("\n") ? returning(scene, text, question) : .allow)
        case .key(let combo, _), .holdKey(let combo, _): key(combo, scene, own, question)
        // It only opens a menu, and what is chosen from it is judged by itself. In that menu either button chooses.
        case .click(_, .right, _, _) where target.role != "AXMenuItem": .allow
        // It moves something, or drops it where that is opened. Two things without a name look like one.
        case .drag where target.name == nil && !isText(target) || scene.source != target: .ask(question)
        default: clicking(scene, question)
        }
        // One look covers one press: what follows the first can land on something else, except in a box of several lines.
        // A key held down is more than a press as well: Space opens a muted microphone for as long.
        let holds = if case .holdKey = action { true } else { false }
        let twice = (action.times > 1 || holds) && action.combo.map { moves($0, target) } != true
            || target.role != "AXTextArea" && action.text?.dropLast().contains("\n") == true
        // A key held during a click makes it something else.
        return twice || !action.held.isSubset(of: .shift) || scene.behind != nil ? verdict.or(.ask(question)) : verdict
    }

    /// What is free in Finder, the file panels and the Settings: a click that selects or turns a page, and a key that makes an
    /// empty folder or shows another one. Neither opens a file, nor does it touch what is selected.
    private static func browses(_ action: HandsAction, _ target: HandsTarget) -> Bool {
        switch action {
        case .click(_, .left, 1, []) where ["AXRow", "AXCell", "AXStaticText", "AXTextField", AccessibilityWalk.file].contains(target.role ?? ""): true
        case .click(_, .left, 1, []), .pressElement: target.role == AccessibilityWalk.page
        case .key(let combo, 1): browsing.matches(combo.normalized) && target.role?.hasPrefix("AXMenu") != true
        default: false
        }
    }
    /// A new folder, window or tab, back, forward and up, the four ways to look at a folder, and closing the window.
    private static let browsing = HandsPattern(#"^cmd\+([1-4ntw\[\]]|up|shift\+n)$"#)

    // MARK: - Keys

    private static func key(_ combo: KeyCombo, _ scene: HandsScene, _ own: Bool, _ question: String) -> Verdict {
        let k = combo.normalized, target = scene.target
        if danger(combo, target) != nil || combo.plain == "delete" && !isText(target) { return .ask(question) }
        // With Option held it types a letter in one app and is a shortcut in the next.
        if combo.isLetter, !combo.modifiers.contains(.option) { return letters(target, question) }
        let shortcut = Verdict.decide(description: "press the shortcut \(combo.shown) in \(described(target))", fallback: question)
        if combo.plain == "return" { return returning(scene, nil, question, own).or(k == "return" ? .allow : shortcut) }
        // In a field of one line these choose from the list under it.
        if ["up", "down"].contains(combo.plain), !own, isText(target), target.role != "AXTextArea", !isAddress(target) {
            return .decide(description: "press \(combo.shown) in \(described(target)), which can fill in what the browser has saved about the user", fallback: question)
        }
        // Space is a click on whatever has the keyboard. A page only scrolls.
        let pressed = combo.plain == "space" && !isText(target) && target.role != "AXWebArea" ? press(target, question) : .allow
        return pressed.or(own || isHarmless(combo, target) ? .allow : shortcut)
    }

    /// Letters with no text field to go into: a page takes each of them for a command, and a button takes a space for a click.
    /// An app that says nothing of what has the keyboard may well have a field there.
    private static func letters(_ target: HandsTarget, _ question: String) -> Verdict {
        if isText(target) { return .allow }
        guard target.role == nil || target.role == "AXWindow" else { return .ask(question) }
        return .decide(description: "type letters into an app that does not say what has the keyboard, so they may work as shortcuts", fallback: question)
    }

    /// What a Return does there: it looks something up, opens an address or sends what stands in the field, and it presses
    /// the window's default button.
    /// - Parameter typed: the text it ends, nil for a key.
    private static func returning(_ scene: HandsScene, _ typed: String?, _ question: String, _ own: Bool = false) -> Verdict {
        let target = scene.target, bar = isAddress(target), button = scene.button.map { press($0, question) }
        guard isText(target) else { return press(target, question).or(button ?? .ask(question)) }
        let doing = typed.map(typing) ?? "press Return in"
        // What is typed may go on from what stands there, or take its place: an address bar has to hold one of the two.
        let opens = [target.value, typed].compactMap { $0 }.map { opening(target, $0, question, own) }
        let field: Verdict = bar && target.value?.isEmpty != (typed != nil) ? .ask(question)
            : (bar || own && (target.role != "AXTextArea" || isSearch(target.name))) && target.value != nil && !opens.contains(nil) ? .allow
            : (own || typed != nil) && target.role == "AXTextArea" && documents.contains(target.appID ?? "") ? .allow
            : .decide(description: "\(doing) \(described(target))", fallback: question)
        return opens.compactMap { $0 }.reduce(field) { $0.or($1) }.or(button ?? .allow)
    }

    /// What is written in several lines there is a document, and a Return in it begins a new line and does nothing else.
    // ponytail: the best known ones, by bundle id. Any other is checked like a chat, which costs a request.
    private static let documents: Set = ["com.apple.TextEdit", "com.apple.Notes", "com.apple.Stickies", "com.apple.iWork.Pages", "com.apple.Pages", "com.apple.iWork.Keynote", "com.apple.Keynote", "com.microsoft.Word"]

    /// For the quick check: a text with line breaks, each of which presses Return. In a chat the first of them sends it off.
    private static func typing(_ text: String) -> String {
        let breaks = text.count(where: \.isNewline), ends = text.last?.isNewline == true
        return breaks == 1 && ends ? "type \(text.count - 1) characters and press Return in"
            : "type \(text.count) characters in \(ends ? breaks : breaks + 1) lines, pressing Return after each\(ends ? "" : " but the last"), in"
    }

    /// A browser looks words up and opens an address. What its bar is called depends on the browser and the language, so every
    /// field of one line is judged by what stands in it: the name can only make that stricter.
    /// - Parameter own: the user said to open it, and may open any page.
    /// - Returns: nil when it may be an address and may be none, such as "ana@example.com", or whatever stands in an address
    ///   bar that does not say.
    private static func opening(_ field: HandsTarget, _ text: String?, _ question: String, _ own: Bool = false) -> Verdict? {
        guard let line = text?.trimmingCharacters(in: .whitespacesAndNewlines) else { return isAddress(field) ? nil : .allow }
        // Browsers take "%2E", and every other character that looks like a dot, for a dot.
        if field.role == "AXTextArea" || line.isEmpty || words.matches(line.precomposedStringWithCompatibilityMapping) { return .allow }
        if webAddress.matches(line) { return own ? .allow : OpenRules.link(line.contains("://") ? line : "https://" + line) }
        return bareScheme.matches(line) || isAddress(field) ? .ask(question) : nil   // `javascript:` runs in the page
    }
    /// Also a date, a time and a price. A bare number can be a host too, but with nothing behind it that carries nothing away.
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
    /// In a text cmd+Delete only takes away the line up to the cursor, which can be undone.
    private static func danger(_ combo: KeyCombo?, _ target: HandsTarget) -> (en: String, ru: String)? {
        combo.flatMap { $0.normalized == "cmd+delete" && isText(target) ? nil : dangerKeys[$0.normalized] }
    }
    /// Moving around in a text, and editing it so that it can be undone: the same in every app, and as often as he likes.
    private static let writing = HandsPattern(#"^(\w+\+)*(left|right|up|down|home|end|pageup|pagedown|tab|delete)$|^escape$"#)
    /// Moving around anywhere else. With two keys held an arrow may move what is selected: a meeting to the next day.
    private static let moving = HandsPattern(#"^((shift|alt|cmd|ctrl)\+)?(left|right|up|down|home|end|pageup|pagedown)$|^((ctrl|cmd)\+)?(shift\+)?tab$|^escape$"#)
    /// Opening and closing windows, copying, undoing. Any other shortcut may send, run or delete.
    private static let common = HandsPattern(#"^(alt\+)?(shift\+)?space$|^cmd\+([acfghlmnotvwz0-9,+=\[\]`-]|space)$|^cmd\+shift\+[gz+=\[\]`]$"#)
    /// The Mac's own editing keys. Outside a text ctrl+d, ctrl+h and cmd+x take away what is selected.
    private static let editing = HandsPattern(#"^ctrl\+[abdefhknpty]$|^cmd\+x$"#)

    /// In a text: a key after which the keyboard is still there, a letter or an arrow, and so is ⌘A.
    static func stays(_ combo: KeyCombo) -> Bool { combo.isLetter || staying.matches(combo.normalized) }
    private static let staying = HandsPattern(#"^(\w+\+)*(left|right|up|down|home|end|pageup|pagedown|delete)$|^cmd\+(shift\+z|[acvxz])$"#)

    private static func moves(_ combo: KeyCombo, _ target: HandsTarget) -> Bool { (isText(target) ? writing : moving).matches(combo.normalized) }
    private static func isHarmless(_ combo: KeyCombo, _ target: HandsTarget) -> Bool {
        moves(combo, target) || common.matches(combo.normalized) || isText(target) && editing.matches(combo.normalized)
    }

    /// What asks even when the user said it himself, where a key can run something: it runs the line, a script or the selected file.
    private static func runs(_ action: HandsAction) -> Bool {
        action.combo.map { dangerKeys[$0.normalized] != nil || runKey.matches($0.normalized) } ?? false
    }
    private static let runKey = HandsPattern(#"(^|\+)return$|(^|\+)ctrl\+(\w+\+)*[jmo]$|^cmd\+(\w+\+)*(o|r|down)$"#)

    /// Whether something goes into what has the keyboard, or into what a drag ends on.
    private static func writes(_ action: HandsAction, _ scene: HandsScene) -> Bool {
        pastes(action, scene.target) || scene.source != nil || action.text != nil || action.combo?.isLetter == true
    }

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
    /// It puts a picture of the screen on the clipboard.
    static let pictureKey = "cmd+ctrl+shift+3"
    private static let copyKey = HandsPattern(#"^cmd\+([cx]|ctrl\+shift\+[34])$"#), copyTitle = HandsPattern(#"^(copy|cut|копировать|скопировать|вырезать)\b"#)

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

    /// The user has said what to press, and this is called that: what an unknown button does is theirs to know. What sends,
    /// pays or deletes asks all the same, since a voice may be anybody's, and where a button runs things so does "OK".
    private static func named(_ target: HandsTarget, _ places: [Place], _ question: String) -> Verdict {
        if windowButtons.contains(target.subrole ?? "") { return .allow }
        guard let name = target.name, !places.contains(.system), !leadsAway(target) else { return .ask(question) }
        let runs = places.contains { $0 != .lists }
        return RiskWords.isHarmless(name) || !RiskWords.matches(name, control: runs, named: true) && !RiskWords.isProgram(name) ? .allow : .ask(question)
    }
    /// The three at the corner of every window. They have no names, and no page can call itself that.
    private static let windowButtons: Set<String> = ["AXCloseButton", "AXMinimizeButton", "AXFullScreenButton", "AXZoomButton"]

    private static func press(_ target: HandsTarget, _ question: String) -> Verdict {
        if windowButtons.contains(target.subrole ?? "") { return .allow }
        let name = target.name ?? "", role = target.role ?? ""
        // A page and a window have their titles, whatever those are about, and a click on one is a click on nothing in it.
        if ["AXWebArea", "AXWindow"].contains(role) { return .allow }
        // A tab is named after its page as well.
        let tab = target.subrole == "AXTabButton", control = controlRoles.contains(role) && !tab, link = role == "AXLink"
        if RiskWords.isHarmless(name), !leadsAway(target) { return .allow }
        // One click opens a file in a browser's downloads and among the recent items.
        if RiskWords.matches(name, control: control) || !tab && RiskWords.isProgram(name) { return .ask(question) }
        if leadsAway(target) || !tab && !control && RiskWords.mayBeFile(name, link: link) {
            return .decide(description: "click \(described(target))" + (target.scheme.map { ", a link to a \($0): address" } ?? ", which may open that file"), fallback: question)
        }
        // These only open a menu, and what is chosen from it is judged by itself.
        guard control, name.isEmpty || !["AXMenuBarItem", "AXMenuButton", "AXPopUpButton"].contains(role) else { return .allow }
        return .decide(description: name.isEmpty ? "press a button that does not say what it does" : "press the button \(described(target))", fallback: question)
    }

    /// A link to anything but a page or a mail is opened by another app: `shortcuts:` runs what it names.
    private static func leadsAway(_ target: HandsTarget) -> Bool {
        target.scheme.map { !["http", "https", "mailto", "javascript", "about", "blob"].contains($0) } ?? false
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

    static func isTerminal(_ app: HandsApp) -> Bool { place(HandsTarget(app: app.name, appID: app.bundleID)) == .terminal }
    private static let terminalName = HandsPattern(#"^(terminal (input|\d+)|терминал \d+|console prompt)\b"#)
    private static let terminals = HandsPattern(
        #"term(inal|ius|2?\b)|shell\b|\bssh\b|panic\.prompt|ghostty|\bwarp\b|kitty|alacritty|\bhyper\b|\btabby\b|\brio\b|xquartz|securecrt"#)
    private static let runners = HandsPattern(
        #"^com\.apple\.(dock|campo|launchpad|apps\.launcher|script|automator|shortcuts|workflowkit|sharing|dt\.|playgrounds|screensharing|remotedesktop|screencontinuity)"#
            + #"|spotlight|\bsiri\b|raycast|\balfred\b|launchbar|quicksilver|keyboard ?maestro|hammerspoon|bettertouchtool|script ?debugger"#
            + #"|^code\b|visual studio|vscod|cursor|\.230313mzl4w4u92$|windsurf|antigravity|\bkiro\b|\btrae\b|\bzed\b|jetbrains|android.studio|\bnova\b|\bide\b"#
            + #"|emacs|vim\b|neovide|sublime|textmate|bbedit|coteditor|coderunner|rstudio|jupyter|matlab|qt ?creator|positron|lapce"#
            + #"|remote desktop|\brdc\b|\bvnc|teamviewer|anydesk|rustdesk|citrix|nomachine|splashtop|parsec|parallels|vmware|virtualbox|\butm\b"#
            + #"|jump ?desktop|royal ?tsx|\bscreens\b|moonlight|todesk|remotix"#
            // Agents: what is written to them they carry out, on this Mac too.
            + #"|\bcodex\b|\bchatgpt\b|\bclaude\b|anthropic|com\.openai\."#)
    private static let lists = HandsPattern(
        #"^com\.apple\.(finder|appkit\.xpc\.openandsavepanelservice|controlcenter|.*(settings|preference).*)$|\b(forklift|path finder|commander one|qspace|marta)\b"#)
    /// The system's own helpers are named alike, so one that a new macOS brings is known as well. The menu bar's is none of them.
    private static let dialogs = HandsPattern(
        #"^com\.apple\.(?!.*menu).*(agent|angel|service|helper|server|host|warn|alert|usernotificationcenter|notificationcenterui|installer|loginwindow)$"#)

    static let controlRoles: Set<String> = ["AXButton", "AXMenuItem", "AXMenuBarItem", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton", "AXSwitch"]
    static let plainControls: Set<String> = ["AXButton", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXSwitch"]
    static func isText(_ target: HandsTarget) -> Bool { ["AXTextField", "AXTextArea", "AXComboBox"].contains(target.role ?? "") }

    /// It can only be meant for a password, a code to log in with, a key or a card's number. Nothing goes in there.
    static func isSecret(_ target: HandsTarget?) -> Bool {
        target?.subrole == "AXSecureTextField" || secretName.matches(target?.name ?? "")
    }

    /// It is, or its name can mean such a thing and another as well: "Code" is one from a text message, or one for a discount.
    /// Then the user sees what would go in. A box of several lines is for messages, to #secret-santa too.
    static func mayBeSecret(_ target: HandsTarget) -> Bool {
        let name = target.name ?? ""
        return isSecret(target) || [nil, "AXTextField", "AXComboBox"].contains(target.role) && codeName.matches(name) && !plainCode.matches(name)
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
        #"pass(word|code|phrase)|^((enter|type|confirm|repeat|your|the|new|old|current|card|sim) )*pin( (code|number))?\W*$|\bcv[vc]2?\b|card ?number"#
            + #"|\b(security|verification|authenticat(ion|or)|recovery|backup|(log|sign)[- ]?in|digit|one[- ]time) (code|pin)|\b(otp|2fa|mfa)\b"#
            + #"|\b(api|private|secret|access|recovery|encryption) key|\b(access|auth\w*|bearer|api|client) (token|secret)|\b(seed|recovery|secret) (phrase|word)"#
            + #"|парол|пин-?код|^((введите|повторите|ваш|новый|старый|текущий) )*пин\W*$|номер карты|кодовое слово|(одноразовый|проверочный|резервный|значный) код"#
            + #"|\bкод (безопасности|подтверждения|доступа|авторизации|проверки|из (смс|sms|письма|сообщения|приложения|пуш|push))"#
            + #"|\b(приватн|закрыт|секретн)\w+ (ключ|код|фраз|слов)|\b(сид|seed)[- ]фраз|фраза восстановления|токен доступа"#)
    private static let codeName = HandsPattern(
        #"\b(\w*codes?|c[oó]digo|codice|kod|secrets?|pin|one[- ]time|token|security (question|answer)"#
            + #"|код[аы]?|секрет(ы|н\w+)?|пин|одноразов\w*|токен|контрольн\w+ (вопрос|ответ|слово))\b"#)
    private static let plainCode = HandsPattern(
        #"\b(zip|post(al)?|country|area|promo|coupon|discount|referral|source|qr|bar|colou?r|error|product|currency|language|airport|sort)[ /-]?codes?\b|\bcode review\b"#
            + #"|\b(почтовый|исходный|штрих|qr)[ -]?код|\bкод (страны|города|региона|товара|валюты|ошибки|купона|скидки)"#)
    private static let addressName = HandsPattern(
        #"address and search|address (bar|field)|smart search|(enter|type) (an? )?(address|url|website)|web address"#
            + #"|адресная строка|адрес и строка поиска|смарт-поиск|или (введите )?(адрес|url)"#)

    /// Google's own field has several lines, and so has that of Bing. "Message #search" is a chat.
    static func isSearch(_ name: String?) -> Bool { searchName.matches(name ?? "") }
    private static let searchName = HandsPattern(#"^(enter your )?search\b|^(поиск|найти|искать)\b"#)

    // MARK: - Words

    static var passwordManager: String {
        tr("I don't touch password managers, so you need to do that yourself.", "Я не трогаю менеджеры паролей: сделайте это сами.")
    }

    static var secretRefusal: String {
        tr("That looks like a password or code field, so you need to type that yourself.",
           "Похоже, это поле для пароля или кода: его нужно заполнить самому.")
    }

    static var tooLong: String {
        tr("That is too long to show you before it runs, so you need to do it yourself.",
           "Это слишком длинно, чтобы показать вам заранее, поэтому сделайте это сами.")
    }

    /// An app as the user reads of it. The helpers behind the system's own dialogs, "SecurityAgent" and "UserNotificationCenter"
    /// among them, are nobody's acquaintances: it is macOS that asks there. The Installer has a name.
    static func shown(_ app: HandsApp) -> String {
        place(HandsTarget(app: app.name, appID: app.bundleID)) == .system && app.bundleID != "com.apple.installer" ? "macOS" : app.name
    }

    /// What it lands on, inside a question.
    private static func what(_ target: HandsTarget?) -> String { target?.name?.named ?? tr("something without a name", "что-то без названия") }

    /// The target as the quick check reads it: of what stands in a field, only how much that is.
    private static func described(_ target: HandsTarget) -> String {
        (target.name?.clipped(60).jsonQuoted ?? "something without a name") + (target.role == "AXTextArea" ? ", a field of several lines" : "")
            + (target.value.map { ", which holds \($0.count) characters" } ?? "")
    }

    /// The whole question, whichever rule asks it: what he will do, to what, where, and what the user cannot tell from that.
    private static func question(_ action: HandsAction, _ scene: HandsScene) -> String {
        let target = scene.target, places = scene.touched.compactMap(place), returns = action.pressesReturn
        let here = scene.app(of: target).map(shown).map { tr(" in \($0)", " в \($0)") } ?? ""
        let from = scene.crossesApps ? scene.app(of: scene.source).map(shown).map { tr(" from \($0)", " из \($0)") } ?? "" : ""
        let times = action.times > 1 ? " ×\(action.times)" : "", held = KeyCombo(modifiers: action.held).shown
        let it = what(target) + times + here + (held.isEmpty ? "" : tr(", holding \(held)", ", удерживая \(held)"))
        // A terminal is named after whatever runs in it.
        let name = place(target) == .terminal ? nil : target.name?.named, control = controlRoles.contains(target.role ?? "")
        let at = (name.map { control ? tr(" on \($0)", " на \($0)") : tr(" in \($0)", " в \($0)") } ?? "") + here

        var text = switch action {
        case .type(let words), .typeInto(_, let words, _):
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

        let danger = danger(action.combo, target)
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
        } else if !places.isEmpty, danger == nil, returns ? !isText(target) || places.contains(where: { $0 != .lists }) : action.combo != nil {
            // What the screen shows there is the truth, whoever wrote it. In a field of the Finder's a Return gives a name, looks for
            // something or presses the button that is named below.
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
        // "Send" is asked about for its own sake: where only "ana@example.com" stands in the field, that is no address to warn of.
        if mayOpen(scene), let focus = scene.focus, !control || isAddress(focus) || opening(focus, focus.value, "") != nil {
            add(focus.value.map { tr("The address \($0.jsonQuoted) is typed in, and this may open it.", "Там набран адрес \($0.jsonQuoted), и это может его открыть.") }
                ?? tr("I can't read what the address bar says, and this may open it.", "Я не могу прочитать адрес в адресной строке, а это может его открыть."))
        }
        if writes(action, scene), mayBeSecret(scene.focus ?? target) {
            add(tr("That field may be meant for a secret code.", "Возможно, это поле для секретного кода."))
        }
        if leadsAway(target), let scheme = target.scheme {
            add(tr("It leads to a \(scheme): address, which opens another app.", "Ссылка ведёт на адрес \(scheme):, его откроет другое приложение."))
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
