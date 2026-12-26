import Foundation

/// The words on a button that make pressing it something to ask about first.
// ponytail: English and Russian only; on a page in another language the model's own question is all there is.
enum RiskWords {
    /// Worth a question wherever they stand: many pages make their buttons out of plain text.
    private static let anywhere = pattern([
        "send", "post", "publish", "tweet", "reply", "forward", "delete", "remove", "erase", "trash", "bin", "discard", "empty",
        "pay", "buy", "purchase", "order", "checkout", "check out", "donate", "subscribe", "unsubscribe", "transfer",
        "withdraw", "submit", "sign", "log in", "login", "accept", "agree", "allow", "approve", "grant", "authorize", "authorise",
        "install", "uninstall", "share", "invite", "book", "reserve", "merge", "deploy", "overwrite", "replace", "reset",
        "revoke", "confirm", "force quit", "add to chrome", "add to firefox", "add extension",
        // Not "развернуть": on a Mac that is the window's zoom button.
        "отправить", "послать", "разместить", "запостить", "опубликовать", "твитнуть", "ответить", "переслать", "удалить", "убрать",
        "стереть", "корзину", "не сохранять", "очистить", "оплатить", "заплатить", "купить", "приобрести", "заказать", "оформить",
        "пожертвовать", "подписаться", "отписаться", "перевести", "вывести", "войти", "зарегистрироваться", "подписать", "принять",
        "принимаю", "согласиться", "согласен", "согласна", "разрешить", "одобрить", "утвердить", "предоставить", "авторизовать",
        "установить", "поделиться", "пригласить", "забронировать", "зарезервировать", "объединить", "слить", "задеплоить",
        "перезаписать", "заменить", "сбросить", "отозвать", "подтвердить", "принудительно", "добавить в chrome", "добавить в firefox",
        "добавить расширение",
    ])

    /// Common in headlines and plain links, so they count only on a control, or where they are nearly all there is.
    private static let onControls = pattern([
        "ok", "yes", "proceed", "run", "quit", "restart", "shut down", "log out", "logout", "log off", "don't save", "call", "join",
        "leave", "upload", "comment", "vote", "follow", "unfollow", "block", "force", "push", "revert", "restore", "clear", "forget",
        "connect", "trust", "enable", "disable", "activate", "deactivate", "turn on", "turn off", "make public", "upgrade", "renew",
        "like", "repost", "retweet", "request", "register", "enroll", "create account", "free trial", "apply now", "easy apply", "sell", "bid",
        "redeem", "deposit", "top up", "commit", "disconnect", "unlink", "unpair", "unfriend", "kick", "ban", "terminate", "destroy", "wipe",
        "hang up", "end call", "end meeting", "cancel subscription", "cancel membership", "cancel plan", "cancel booking", "cancel reservation",
        "cancel my", "cancel your", "close account", "close my account",
        "ок", "да", "запустить", "выполнить", "завершить", "выйти", "перезапустить", "перезагрузить", "выключить",
        "позвонить", "присоединиться", "покинуть", "выгрузить", "комментировать", "голосовать",
        "заблокировать", "восстановить", "забыть", "подключить", "доверять", "включить", "отключить", "активировать",
        "деактивировать", "сделать публичным", "сделать общедоступным", "продлить",
        "нравится", "репост", "запросить", "подать", "откликнуться", "зарегистрировать", "создать аккаунт", "продать", "обменять", "пополнить",
        "отсоединить", "исключить", "уничтожить", "положить трубку", "отменить подписку", "отменить бронь", "отменить бронирование",
        "закрыть аккаунт", "закрыть счет",
    ])

    /// Whole words only: "Sender details" and "Posts" are not "send" and "post".
    /// - Parameters:
    ///   - control: it sits on a button, a menu item or a switch.
    ///   - named: the user has said it himself, so that a short name alone is no sign of a button that nobody expects.
    static func matches(_ name: String, control: Bool, named: Bool = false) -> Bool {
        let name = fold(name)
        return anywhere.matches(name) || (control || !named && name.split(separator: " ").count <= 3) && onControls.matches(name)
    }

    /// Whole names of buttons that send, change and lose nothing: "Close" is one, "Close account" is not. A button whose
    /// name says nothing he knows goes to the quick check.
    private static let harmless: Set<String> = [
        // Not "forward", "развернуть" or "повторить": in a chat, on a server and after an error those are another button.
        "back", "close", "close window", "close tab", "cancel", "dismiss", "not now", "later", "skip", "next page", "previous page", "more",
        "load more", "show more", "show less", "show all", "expand", "collapse", "zoom", "zoom in", "zoom out", "full screen", "minimize", "play", "pause",
        "menu", "search", "find", "reload", "new tab", "new window", "copy", "paste", "undo", "redo", "select all",
        "назад", "вперед", "закрыть", "закрыть окно", "закрыть вкладку", "отмена", "отменить", "не сейчас", "позже", "пропустить", "следующая страница",
        "предыдущая страница", "еще", "показать еще", "показать все", "свернуть", "увеличить", "уменьшить", "во весь экран", "воспроизвести",
        "пауза", "меню", "поиск", "найти", "новая вкладка", "новое окно", "скопировать", "копировать", "вставить", "выбрать все",
    ]
    static func isHarmless(_ name: String) -> Bool { harmless.contains(fold(name).trimmingCharacters(in: CharacterSet(charactersIn: " .…"))) }

    /// A file that runs, installs or leads elsewhere, wherever in the name it stands: a list may add its size and its state.
    private static let program = HandsPattern(
        #".\.(app|command|tool|sh|bash|zsh|csh|tcsh|ksh|fish|terminal|term|m?pkg|dmg|iso|img|sparseimage|sparsebundle|jar|jnlp|pyw?"#
            + #"|scptd?|applescript|workflow|action|prefpane|saver|mobileconfig|configprofile|webloc|inetloc|fileloc|ftploc|vncloc|afploc|url)\b"#)
    static func isProgram(_ name: String) -> Bool { program.matches(name) }

    /// A file of any kind but a plain document. A link is one only when its name ends there: many go on after "example.com".
    static func mayBeFile(_ name: String, link: Bool) -> Bool { (link ? fileName : file).matches(name) }
    private static let file = HandsPattern(ending + #"\b"#), fileName = HandsPattern(ending + "$")
    private static let ending = #"[^\s.]\.(?!("# + OpenRules.documents.sorted().joined(separator: "|") + #")\b)[a-z][a-z0-9]{1,15}"#

    private static func pattern(_ words: [String]) -> HandsPattern {
        HandsPattern("\\b(" + words.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") + ")\\b")
    }

    /// One spelling for the letters people and apps write in two ways.
    static func fold(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "’", with: "'")
    }
}
