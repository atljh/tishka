import Foundation

/// What the rules say about one action, before it runs.
public enum Verdict: Sendable, Equatable {
    case allow
    /// Ask the user first. `cover`: what an Allow he already gave must have named to count here too.
    case ask(String, cover: Cover? = nil)
    /// Never done, whatever anyone answers.
    case refuse(String)
    /// The rules cannot tell (Return sends a message, but only confirms a search): `description`
    /// goes to the quick check, and `fallback` is the question when that cannot answer.
    case decide(description: String, fallback: String)
}

/// The risk rules: instant, no model. Every action passes them in the gate, so asking first never
/// depends on the model remembering to.
// ponytail: an unnamed control clicked by pixel passes; naming it would take a vision call.
public enum RiskRules {
    public static func check(_ action: HandsAction, target: HandsTarget?, typed: String = "") -> Verdict {
        switch action {
        case .type(let text), .typeInto(_, let text):
            return typing(text, target: target, typed: typed)
        case .key(let combo, let written, _), .holdKey(let combo, let written, _):
            return key(combo, written: written, target: target, typed: typed)
        case .click(_, .left, _, _), .click(_, .middle, _, _), .drag, .pressElement:
            return press(target, question: { tr("Click “\($0)”?", "Нажать «\($0)»?") })
        case .quitApp(let app):
            return .ask(tr("Quit \(app)?", "Закрыть \(app)?"), cover: .pattern(#"\b(quit|close)\b|закры|выйти|заверш"#))
        default:
            // Looking, scrolling, moving, waiting, a right click's menu. `open` is judged by where it leads (OpenRules).
            return .allow
        }
    }

    // MARK: - Typing

    private static func typing(_ text: String, target: HandsTarget?, typed: String) -> Verdict {
        if isSecret(target) { return .refuse(secretRefusal) }
        if isShell(target), let cut = (typed + text).lastIndex(of: "\n") {
            // Everything before the last line break runs. Asked even when that is nothing.
            return askRun(target, String((typed + text)[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if text.contains("\n") {
            let shown = text.jsonQuoted
            return .decide(description: "type \(shown) (which presses Return) into \(described(target))",
                           fallback: target?.name.map { tr("Type \(shown) and press Return in “\($0)”?", "Напечатать \(shown) и нажать Return в «\($0)»?") }
                               ?? tr("Type \(shown) and press Return?", "Напечатать \(shown) и нажать Return?"))
        }
        return .allow
    }

    // MARK: - Keys

    private static func key(_ combo: KeyCombo, written: String, target: HandsTarget?, typed: String) -> Verdict {
        let k = combo.normalized
        // A password, one key at a time, is still a password typed.
        if isSecret(target), combo.modifiers.isDisjoint(with: [.command, .control]), let key = combo.key, key.count == 1 {
            return .refuse(secretRefusal)
        }
        if let danger = dangerKeys[k] {
            return .ask(tr("Press \(written)? \(danger.en)", "Нажать \(written)? \(danger.ru)"), cover: .pattern(danger.covered))
        }
        if isShell(target), runKey.matches(k) { return askRun(target, typed.trimmingCharacters(in: .whitespacesAndNewlines)) }
        // Return or Space on a focused button is a click on it.
        if k == "return" || k == "space", controlRoles.contains(target?.role ?? ""),
           case .ask(let question, let cover) = press(target, question: { tr("Press “\($0)”?", "Нажать «\($0)»?") }) {
            return .ask(question, cover: cover)
        }
        if k == "return" || k.hasSuffix("+return"), k != "shift+return", !(k == "return" && isSearch(target)) {
            let place = target?.name.map { tr("in “\($0)”", "в «\($0)»") } ?? target?.app.map { tr("in \($0)", "в \($0)") } ?? ""
            return .decide(description: "press \(written) in \(described(target))",
                           fallback: tr("Press \(written) \(place)", "Нажать \(written) \(place)").trimmingCharacters(in: .whitespaces) + "?")
        }
        return .allow
    }

    /// Combos that do something drastic by themselves, after `KeyCombo.normalized`.
    private static let dangerKeys: [String: (en: String, ru: String, covered: String)] = [
        "cmd+q": ("It quits the app.", "Это закроет приложение.", #"\b(quit|close)\b|закры|выйти|заверш"#),
        "cmd+delete": ("It moves it to the Trash.", "Это отправит выбранное в Корзину.", #"\b(delete|trash|remove)\b|удал|корзин|убрать"#),
        "cmd+shift+delete": ("It empties the Trash.", "Это очистит Корзину.", #"\bempty\b|очист"#),
        "cmd+alt+delete": ("It deletes it right away.", "Это удалит выбранное сразу, мимо Корзины.", #"\b(delete|erase)\b|удал|стер"#),
        "cmd+alt+shift+delete": ("It empties the Trash without asking.", "Это очистит Корзину без вопросов.", #"\bempty\b|очист"#),
        "cmd+shift+q": ("It logs you out.", "Это завершит сеанс.", #"\blog ?out\b|\bsign out\b|завершить сеанс|выйти из системы"#),
        "cmd+alt+shift+q": ("It logs you out right away.", "Это сразу завершит сеанс.", #"\blog ?out\b|\bsign out\b|завершить сеанс|выйти из системы"#),
        "cmd+alt+shift+escape": ("It force-quits the app.", "Это принудительно завершит приложение.", #"\bforce[- ]quit\b|принудительно"#),
    ]

    // MARK: - Clicks and presses

    private static func press(_ target: HandsTarget?, question: (String) -> String) -> Verdict {
        guard let name = target?.name else { return .allow }
        let cover = Cover.risks(in: name)
        guard case .words(let risky) = cover, !risky.isEmpty else { return .allow }
        return .ask(question(name), cover: cover)
    }

    // MARK: - What a target is

    static var secretRefusal: String {
        tr("That looks like a password or code field, so you need to type that yourself.",
           "Похоже, это поле для пароля или кода: его нужно заполнить самому.")
    }

    static func isSecret(_ target: HandsTarget?) -> Bool {
        target?.subrole == "AXSecureTextField" || secretName.matches(RiskWords.fold(target?.name ?? ""))
    }

    /// Return in a search or address field only finds things.
    static func isSearch(_ target: HandsTarget?) -> Bool {
        target?.subrole == "AXSearchField" || searchName.matches(RiskWords.fold(target?.name ?? ""))
    }

    /// A terminal, or a code editor with one inside: there Return can run a command. Matched on the
    /// app's name and on its bundle id, since names get translated. Their one-line boxes (find, go
    /// to file) are not shells; a target with no role at all is, because some terminals share nothing.
    static func isShell(_ target: HandsTarget?) -> Bool {
        guard let target, !["AXTextField", "AXComboBox"].contains(target.role ?? "") else { return false }
        return [target.app, target.appID].contains { $0.map { shellApp.matches($0) || shellIDs.contains($0.lowercased()) } ?? false }
    }

    /// What a click hit, for the record of what ran: a control's own title, never a secret one.
    static func pressedTitle(_ target: HandsTarget?) -> String? {
        guard let target, controlRoles.contains(target.role ?? ""), !isSecret(target) else { return nil }
        return target.name
    }

    static let controlRoles: Set<String> = ["AXButton", "AXMenuItem", "AXMenuBarItem", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton"]

    private static let secretName = HandsPattern(
        #"pass(word|code|phrase)|\bpin\b|cvv|cvc|card ?number|security code|one[- ]time|\botp\b|2fa|verification code|api key|secret"#
            + #"|парол|\bпин\b|пин-?код|номер карты|код безопасности|одноразов|код подтверждения|код из (смс|sms)|кодовое слово|секрет"#)
    private static let searchName = HandsPattern(#"^(search|find|filter|address|url)\b|\bsearch\b|^(поиск|найти|фильтр|адрес)\b|\bпоиск\b"#)
    private static let shellApp = HandsPattern(
        #"terminal|termius|iterm|ghostty|\bwarp\b|kitty|alacritty|wezterm|\bhyper\b|\btabby\b|\brio\b|^code\b|visual studio code|vscod"#
            + #"|cursor|windsurf|antigravity|\bkiro\b|\bzed\b|jetbrains|android.studio|\bnova\b|emacs|macvim"#)
    /// Bundle ids that say nothing about what the app is.
    private static let shellIDs: Set<String> = ["com.todesktop.230313mzl4w4u92"]   // Cursor
    /// A shell takes ctrl+j, ctrl+m and ctrl+o as Return.
    static let runKey = HandsPattern(#"(^|\+)return$|(^|\+)ctrl\+(\w+\+)*[jmo]$"#)

    /// The whole line, never cut: whatever is left out is where a second command hides.
    static func askRun(_ target: HandsTarget?, _ typed: String) -> Verdict {
        let app = target?.app ?? tr("the terminal", "терминале")
        guard !typed.isEmpty else {
            return .ask(tr("Press Return in \(app)? I can't tell what is on the line.", "Нажать Return в \(app)? Я не знаю, что сейчас в строке."))
        }
        let clicked = typed.contains("[clicked")
            ? tr(" A click can paste or change the line, so check it there.", " Щелчок мог вставить или изменить строку, проверьте её там.") : ""
        return .ask(tr("Press Return in \(app)? I typed \(typed.jsonQuoted).", "Нажать Return в \(app)? Я набрал \(typed.jsonQuoted).") + clicked)
    }

    /// The target as the quick check reads it.
    private static func described(_ target: HandsTarget?) -> String {
        target?.name.map { $0.jsonQuoted } ?? "that"
    }
}
