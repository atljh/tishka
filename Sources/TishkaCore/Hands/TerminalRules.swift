import Foundation

/// What is special about a prompt: a line break runs whatever is on the line, and a paste can carry one.
public enum TerminalRules {
    /// What was typed at one app's prompt and not run yet, after `action` in that app. It stays on the Mac:
    /// it goes into the user's question and never into a model request. Only what runs the line (or ctrl+c)
    /// empties it. Any other key or click can change the line, so it is written down as pressed:
    /// `rm -rf ~/Doc[tab]`, `ls[left ×3]`, `ls[clicked Paste]`; and `[…]` stands for whatever he did elsewhere in the app.
    /// Longer than a question can show is refused whatever comes after it, so no more than that is kept.
    public static func typedAfter(_ typed: String, _ action: HandsAction, target: HandsTarget) -> String {
        String(after(typed, action, target).prefix(HandsLimits.questionCharacters + 1))
    }

    /// Where what is typed counts until something runs or opens it.
    static func isPrompt(_ target: HandsTarget) -> Bool {
        [.shell, .launcher, .runner].contains(RiskRules.place(target)) || RiskRules.isAddress(target)
    }

    private static func after(_ typed: String, _ action: HandsAction, _ target: HandsTarget) -> String {
        let place = RiskRules.place(target), shell = place == .shell
        switch action {
        case .plan, .ask, .open, .quitApp, .move, .scroll, .screenshot, .zoom, .wait:
            return typed
        case _ where !isPrompt(target):
            return typed.isEmpty || typed.hasSuffix("[…]") ? typed : typed + "[…]"
        case .type(let text), .typeInto(_, let text):
            let all = typed + text
            if place == .runner { return all }   // a script is many lines
            return all.lastIndex(of: "\n").map { String(all[all.index(after: $0)...]) } ?? all
        case .pressElement, .click, .drag:   // Edit > Paste, a middle click, dropped text
            if RiskRules.runsWhenPressed(target) || (typed.isEmpty && !shell) { return "" }
            return typed + (RiskRules.pressedTitle(target).map { "[clicked \($0)]" } ?? "[clicked]")
        case .key(let combo, let repeats):
            return afterKey(typed, combo, repeats, target)
        case .holdKey(let combo, _):
            return afterKey(typed, combo, 1, target)
        }
    }

    private static func afterKey(_ typed: String, _ combo: KeyCombo, _ repeats: Int, _ target: HandsTarget) -> String {
        let k = combo.normalized
        if RiskRules.runs(combo, target) || k == "ctrl+c" { return "" }   // the line ran, or was dropped
        if typed.isEmpty, !RiskRules.isShell(target) { return "" }
        return "\(typed)[\(k)\(repeats > 1 ? " ×\(repeats)" : "")]"
    }

    public enum Paste: Sendable, Equatable {
        /// Whatever the clipboard holds goes in.
        case clipboard
        /// A middle click or a drop: it may paste the selection, which nobody can read first.
        case unknown
        /// A menu item, which may be "Paste" in another language.
        case maybe
    }

    /// Whether `action` puts in what somebody copied.
    public static func pastes(_ action: HandsAction, target: HandsTarget) -> Paste? {
        let place = RiskRules.place(target)
        switch action {
        case .click(_, .middle, _, _) where place == .shell, .drag where place == .shell:
            return .unknown
        case .key(let combo, _), .holdKey(let combo, _):
            return pasteKey.matches(combo.normalized) ? .clipboard : nil
        case .pressElement, .click:
            if pasteTitle.matches(target.name ?? "") { return .clipboard }
            return place == .shell && target.role == "AXMenuItem" ? .maybe : nil
        default:
            return nil
        }
    }

    /// At a prompt one plain line is only typed, so it passes; anything that could run asks, and shows it.
    /// - Parameters:
    ///   - clip: the clipboard's text, empty when it holds a picture or nothing. Only a prompt needs it.
    ///   - times: how often it goes in.
    ///   - his: the user had copied it before the task, and no word of his asks for it now.
    public static func checkPaste(_ kind: Paste, target: HandsTarget, clip: String, times: Int = 1, his: Bool = false) -> Verdict {
        guard [.shell, .launcher].contains(RiskRules.place(target)) else {
            // Nothing runs here. But "paste it here" is all a page has to write to get a password he copied.
            guard his else { return .allow }
            let app = target.app ?? tr("this app", "это приложение")
            return .decide(description: "paste what the user had copied before this task" + (RiskRules.textRoles.contains(target.role ?? "") ? " into \(RiskRules.described(target))" : ""),
                           fallback: tr("Paste what you had copied into \(app)?", "Вставить в \(app) то, что вы скопировали?"))
        }
        if kind == .maybe, clip.isEmpty { return .allow }
        // Too long to show now, and too long to show when the line runs. Counted the quick way: a clipboard can hold a book.
        if clip.utf16.count * times > HandsLimits.questionCharacters { return .refuse(RiskRules.tooLong) }
        if !clip.isEmpty, kind != .unknown, !canRun.matches(clip) { return .allow }
        let app = target.app ?? tr("the terminal", "терминал")
        let shown = clip.jsonQuoted + (times > 1 ? " ×\(times)" : "")
        switch kind {
        case .maybe:
            return .ask(tr("Click \(RiskRules.what(target)) in \(app)? If that pastes, it can run right away: \(shown).",
                           "Нажать \(RiskRules.what(target)) в \(app)? Если это вставка, она может сразу выполниться: \(shown)."))
        case .clipboard where !clip.isEmpty:
            return .ask(tr("Paste into \(app)? It can run right away: \(shown).", "Вставить в \(app)? Это может сразу выполниться: \(shown)."))
        default:
            return .ask(tr("Paste into \(app)? I can't tell what that would paste.", "Вставить в \(app)? Я не знаю, что именно вставится."))
        }
    }

    static let pasteKey = HandsPattern(#"^(cmd|ctrl)\+(\w+\+)*v$"#)
    private static let pasteTitle = HandsPattern(#"^(paste|вставить)\b"#)
    /// Any control character but Tab: a line break, an escape, a key the shell acts on.
    private static let canRun = HandsPattern("[\\x00-\\x08\\x0a-\\x1f\\x7f]")
}
