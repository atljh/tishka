import Foundation

public enum Language: String, Codable, Sendable, CaseIterable { case en, ru }

public enum L10n {
    /// Read everywhere, written by the main actor only: at start-up, and when the Language setting changes.
    /// One byte, so a reader on another thread sees the old language or the new one, never something else.
    nonisolated(unsafe) public static var language: Language = .en

    /// "en" / "ru" as chosen, anything else ("auto") follows the system's first preferred language.
    public static func resolve(_ setting: String?, preferred: [String] = Locale.preferredLanguages) -> Language {
        if let setting, let chosen = Language(rawValue: setting) { return chosen }
        return preferred.first?.lowercased().hasPrefix("ru") == true ? .ru : .en
    }

    /// Russian plural: `plural(5, "минута", "минуты", "минут")` -> "минут".
    public static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let n10 = abs(n) % 10, n100 = abs(n) % 100
        if n10 == 1 && n100 != 11 { return one }
        if (2...4).contains(n10) && !(12...14).contains(n100) { return few }
        return many
    }
}

/// Every user-facing string is written where it is used, in both languages.
// ponytail: two languages inline; move to string catalogs when a third one appears.
public func tr(_ en: @autoclosure () -> String, _ ru: @autoclosure () -> String) -> String {
    L10n.language == .ru ? ru() : en()
}
