import Foundation

/// Why Tishka cannot listen or type right now. Each one is a sentence for the island that says
/// what to allow and where; none is a crash.
public enum VoiceProblem: Error, Sendable, Equatable {
    /// An unbundled binary has no usage strings: touching the microphone would get it killed.
    case needsAppBundle
    case microphone
    /// Allowed, but there is none to open: no input device, or one that will not start or stay.
    case noMicrophone
    /// The microphone of a MacBook is cut off while its lid is shut. It opens all the same, and gives silence.
    case lidShut
    case speechRecognition
    /// Needed to press ⌘V, and to see the other keys that make a hold a shortcut.
    case accessibility
    /// A password field has the keyboard: nothing may be typed into it.
    case secureInput
    /// The user has gone to another app since the text was dictated. It waits on the clipboard.
    case anotherApp
    /// On-device recognition does not exist for this language (a locale id).
    case languageUnavailable(String)
    /// The system is still fetching its speech model for this language.
    case languagePreparing(String)
    case failed

    /// What to ask macOS for when a click wants him to listen. The rest is not in its power, or is needed only to type.
    var permission: Permission? {
        switch self {
        case .microphone: return .microphone
        case .speechRecognition: return .speech
        default: return nil
        }
    }

    /// The sentence for the island, in the user's language.
    public var notice: String {
        switch self {
        case .needsAppBundle:
            return tr("I can only listen as the \(AppInfo.name) app, not as a bare binary.",
                      "Слушать я могу только как приложение \(AppInfo.name), а не отдельный бинарник.")
        case .microphone:
            return tr("I can't hear you yet. Allow the microphone in my menu: Permissions › Microphone.",
                      "Пока не слышу вас. Разрешите микрофон в моём меню: Разрешения › Микрофон.")
        case .noMicrophone:
            return tr("I can't get to a microphone right now.", "Сейчас не могу подключиться к микрофону.")
        case .lidShut:   // a line beside the notch: what to do comes first
            return tr("Open the lid: shut, it turns the Mac's microphone off. Or choose another.",
                      "Откройте крышку: закрытая, она отключает микрофон Mac. Или выберите другой.")
        case .speechRecognition:
            return tr("I can't turn speech into text yet.", "Пока не могу превращать речь в текст.") + " " + Permission.speech.allowIt
        case .accessibility:
            return tr("I can't type for you yet.", "Пока не могу печатать за вас.") + " " + Permission.accessibility.allowIt
        case .secureInput:
            return tr("I can't type while a password field is active.", "Не могу печатать, пока активно поле пароля.")
        case .anotherApp:   // a line beside the notch: what matters comes first
            return tr("On the clipboard: you switched apps", "Текст в буфере обмена: вы сменили приложение")
        case .languageUnavailable(let id):
            return tr("This Mac has no on-device speech recognition for \(Self.name(id)).",
                      "На этом Mac нет распознавания речи на устройстве для языка: \(Self.name(id)).")
        case .languagePreparing(let id):
            return tr("Getting \(Self.name(id)) speech ready. Try again in a minute.",
                      "Готовлю распознавание: \(Self.name(id)). Попробуйте через минуту.")
        case .failed:
            return tr("I couldn't make that out.", "Не получилось разобрать.")
        }
    }

    /// "Russian (Russia)" / «русский (Россия)» for "ru-RU"; the id itself where the system has no
    /// name for it. The id comes from the settings file, so it is kept short.
    private static func name(_ id: String) -> String {
        String((Locale(identifier: L10n.language.rawValue).localizedString(forIdentifier: id) ?? id).prefix(60))
    }
}
