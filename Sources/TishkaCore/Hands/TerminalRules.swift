import Foundation

/// What is special about terminals and code editors: a line break runs whatever is on the line,
/// and a paste can carry one.
public enum TerminalRules {
    /// What was typed at one app's prompt and not run yet, after `action`. It stays on the Mac: it
    /// goes into the user's question and never into a model request. Only a run key or ctrl+c
    /// empties it; any other key or click can change the line, so it is written down as pressed:
    /// `rm -rf ~/Doc[tab]`, `ls[left ×3]`, `ls[clicked Paste]`.
    public static func typedAfter(_ typed: String, _ action: HandsAction, target: HandsTarget?) -> String {
        guard RiskRules.isShell(target) else { return typed }   // other apps say nothing about the terminal's line
        switch action {
        case .type(let text), .typeInto(_, let text):
            let all = typed + text
            return all.lastIndex(of: "\n").map { String(all[all.index(after: $0)...]) } ?? all
        case .pressElement, .click, .drag:   // Edit > Paste, a middle click, dropped text
            return typed + (RiskRules.pressedTitle(target).map { "[clicked \($0)]" } ?? "[clicked]")
        case .key(let combo, _, let repeats):
            return afterKey(typed, combo, repeats)
        case .holdKey(let combo, _, _):
            return afterKey(typed, combo, 1)
        default:
            return typed
        }
    }

    private static func afterKey(_ typed: String, _ combo: KeyCombo, _ repeats: Int) -> String {
        let k = combo.normalized
        if RiskRules.runKey.matches(k) || k == "ctrl+c" { return "" }   // the line ran, or was dropped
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

    /// Whether `action` can put text into a terminal, where a line break runs what comes before it.
    public static func pastes(_ action: HandsAction, target: HandsTarget?) -> Paste? {
        guard RiskRules.isShell(target) else { return nil }
        switch action {
        case .click(_, .middle, _, _), .drag:
            return .unknown
        case .key(let combo, _, _), .holdKey(let combo, _, _):
            return pasteKey.matches(combo.normalized) ? .clipboard : nil
        case .pressElement, .click:
            if pasteTitle.matches(target?.name ?? "") { return .clipboard }
            return target?.role == "AXMenuItem" ? .maybe : nil
        default:
            return nil
        }
    }

    /// `clip`: the clipboard's text, empty when it holds a picture or nothing. One plain line is
    /// only typed, so it passes; anything that could run asks, and shows it.
    public static func checkPaste(_ kind: Paste, target: HandsTarget?, clip: String) -> Verdict {
        if clip.isEmpty ? kind == .maybe : !canRun.matches(clip) { return .allow }
        let app = target?.app ?? tr("the terminal", "терминал")
        let shown = clip.jsonQuoted
        switch kind {
        case .maybe:
            let name = target?.name.map { tr("“\($0)”", "«\($0)»") } ?? tr("that", "это")
            return .ask(tr("Click \(name) in \(app)? If that pastes, it can run right away: \(shown).",
                           "Нажать \(name) в \(app)? Если это вставка, она может сразу выполниться: \(shown)."))
        case .clipboard where !clip.isEmpty:
            return .ask(tr("Paste into \(app)? It can run right away: \(shown).", "Вставить в \(app)? Это может сразу выполниться: \(shown)."))
        default:
            return .ask(tr("Paste into \(app)? I can't tell what that would paste.", "Вставить в \(app)? Я не знаю, что именно вставится."))
        }
    }

    private static let pasteKey = HandsPattern(#"^(cmd|ctrl)\+(\w+\+)*v$"#)
    private static let pasteTitle = HandsPattern(#"^(paste|вставить)\b"#)
    /// Any control character but Tab: a line break, an escape, a key the shell acts on.
    private static let canRun = HandsPattern("[\\x00-\\x08\\x0a-\\x1f\\x7f]")
}
