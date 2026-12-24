import Foundation

/// The words on a button that make pressing it something to ask about first.
enum RiskWords {
    private static let english = [
        "send", "post", "publish", "tweet", "reply", "forward", "delete", "remove", "erase", "trash", "discard", "empty",
        "pay", "buy", "purchase", "order", "checkout", "check out", "donate", "subscribe", "unsubscribe", "transfer",
        "withdraw", "submit", "sign in", "sign up", "log in", "login", "accept", "agree", "allow", "approve", "grant",
        "install", "uninstall", "share", "invite", "book", "reserve", "merge", "deploy", "overwrite", "replace", "reset",
        "revoke", "confirm", "force quit",
    ]

    /// Each points at the English word it translates, so a yes given in one language covers a
    /// button named in the other. (Not "развернуть": on a Mac that is the window's zoom button.)
    private static let russian = [
        "отправить": "send", "послать": "send", "разместить": "post", "запостить": "post", "опубликовать": "publish",
        "твитнуть": "tweet", "ответить": "reply", "переслать": "forward", "удалить": "delete", "убрать": "remove",
        "стереть": "erase", "корзину": "trash", "не сохранять": "discard", "очистить": "empty", "оплатить": "pay",
        "заплатить": "pay", "купить": "buy", "приобрести": "purchase", "заказать": "order", "оформить": "checkout",
        "пожертвовать": "donate", "подписаться": "subscribe", "отписаться": "unsubscribe", "перевести": "transfer",
        "вывести": "withdraw", "войти": "sign in", "зарегистрироваться": "sign up", "принять": "accept", "принимаю": "accept",
        "согласиться": "agree", "согласен": "agree", "разрешить": "allow", "одобрить": "approve", "утвердить": "approve",
        "предоставить": "grant", "установить": "install", "поделиться": "share", "пригласить": "invite",
        "забронировать": "book", "зарезервировать": "reserve", "объединить": "merge", "слить": "merge",
        "задеплоить": "deploy", "перезаписать": "overwrite", "заменить": "replace", "сбросить": "reset",
        "отозвать": "revoke", "подтвердить": "confirm", "принудительно": "force quit",
    ]

    private static let meaning: [String: String] = {
        var map = russian
        for word in english { map[word] = word }
        return map
    }()

    /// Whole words only: "Sender details" and "Posts" are not "send" and "post".
    private static let pattern = HandsPattern(
        "\\b(" + meaning.keys.sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") + ")\\b")

    /// What the risky words in `text` mean, one entry per word found.
    static func found(in text: String) -> [String] {
        pattern.all(fold(text)).compactMap { meaning[$0] }
    }

    static func fold(_ text: String) -> String { text.lowercased().replacingOccurrences(of: "ё", with: "е") }
}

/// Whether a yes the user already gave to the model's own question also answers the gate's.
/// Without one, the gate always asks.
public enum Cover: Sendable, Equatable {
    /// The earlier question must have named every one of these, and there must be one.
    case words([String])
    /// The earlier question must match this pattern.
    case pattern(String)

    /// Words to cover whatever is risky about `text` (a control's name, a question).
    public static func risks(in text: String) -> Cover { .words(RiskWords.found(in: text)) }

    public func accepts(_ said: String) -> Bool {
        switch self {
        case .words(let risky):
            let named = RiskWords.found(in: said)
            return !risky.isEmpty && risky.allSatisfy(named.contains)
        case .pattern(let pattern):
            return HandsPattern(pattern).matches(RiskWords.fold(said))
        }
    }
}
