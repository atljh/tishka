import Foundation

/// Tishka has no one face: he is light, and the user picks the form it takes.
public enum MascotForm: String, CaseIterable, Sendable, Codable {
    /// A ball of energy with streams whirling inside it.
    case whirl
    /// Soft lights flowing through one another.
    case aurora
    /// One luminous ring: the quietest of them.
    case pulse
    /// A living flame from the hearth.
    case ember
    /// Ribbons of light flowing like a voice.
    case wave
    /// Two burning eyes whose pupils live: round at rest, a blade at work. Or they wear a pattern of the user's own.
    case gaze
    /// Two eclipses: light that bends round a black sun, from one corner of the eye to the other.
    case horizon

    public var name: String {
        switch self {
        case .whirl: tr("Whirl", "Вихрь")
        case .aurora: tr("Aurora", "Сияние")
        case .pulse: tr("Pulse", "Пульс")
        case .ember: tr("Ember", "Огонёк")
        case .wave: tr("Wave", "Волна")
        case .gaze: tr("Gaze", "Взор")
        case .horizon: tr("Horizon", "Горизонт")
        }
    }

    /// How wide the form's box is for its height: a pair of eyes needs two squares, a ball of light one.
    public var aspect: Double { self == .gaze || self == .horizon ? 2 : 1 }
}

/// How he looks: the form he takes, and the colour the user gave him.
public struct MascotLook: Sendable, Equatable {
    public var form: MascotForm
    /// The user's colour for his light at rest and at work. nil keeps the form's own colour.
    /// The colours that carry meaning (he needs you, it worked, it failed) never change:
    /// they mean the same thing in every look.
    public var accent: RGBA?
    /// A pattern of the user's own for the eyes of the Gaze.
    public var iris: IrisPattern?

    public init(form: MascotForm = .whirl, accent: RGBA? = nil, iris: IrisPattern? = nil) {
        self.form = form; self.accent = accent; self.iris = iris
    }
}

/// What the status colours mean, the same in every form and on the island's text.
public enum MoodColor {
    public static let working = RGBA(hex: 0x64D2FF), listening = RGBA(hex: 0xFF9F0A), needsYou = RGBA(hex: 0xFFD60A)
    public static let done = RGBA(hex: 0x30D158), failed = RGBA(hex: 0xFF453A)
}

public extension RGBA {
    /// The same colour with its hue turned by `degrees` and its saturation and brightness scaled:
    /// how a form finds the neighbours of the user's colour, so one accent gives a whole palette.
    func shifted(hue degrees: Double, saturation: Double = 1, brightness: Double = 1) -> RGBA {
        let high = max(r, g, b), low = min(r, g, b), span = high - low
        var hue = 0.0
        if span > 1e-9 {
            if high == r { hue = ((g - b) / span).truncatingRemainder(dividingBy: 6) } else if high == g { hue = (b - r) / span + 2 } else { hue = (r - g) / span + 4 }
        }
        hue = (hue * 60 + degrees).truncatingRemainder(dividingBy: 360)
        if hue < 0 { hue += 360 }
        let s = min(max((high > 0 ? span / high : 0) * saturation, 0), 1), v = min(max(high * brightness, 0), 1)
        let chroma = v * s, x = chroma * (1 - abs((hue / 60).truncatingRemainder(dividingBy: 2) - 1)), m = v - chroma
        let (r1, g1, b1): (Double, Double, Double) = switch Int(hue / 60) % 6 {
        case 0: (chroma, x, 0)
        case 1: (x, chroma, 0)
        case 2: (0, chroma, x)
        case 3: (0, x, chroma)
        case 4: (x, 0, chroma)
        default: (chroma, 0, x)
        }
        return RGBA(r1 + m, g1 + m, b1 + m, a)
    }
}

/// The colours the menu offers. The settings file also takes any "#RRGGBB".
public struct AccentPreset: Sendable, Equatable {
    public let id: String
    public let color: RGBA

    public var name: String {
        switch id {
        case "blue": tr("Blue", "Синий")
        case "cyan": tr("Cyan", "Голубой")
        case "mint": tr("Mint", "Мятный")
        case "green": tr("Green", "Зелёный")
        case "gold": tr("Gold", "Золотой")
        case "orange": tr("Orange", "Оранжевый")
        case "crimson": tr("Crimson", "Алый")
        case "pink": tr("Pink", "Розовый")
        case "purple": tr("Purple", "Фиолетовый")
        case "white": tr("White", "Белый")
        default: id
        }
    }

    public static let all: [AccentPreset] = [
        AccentPreset(id: "blue", color: RGBA(hex: 0x0A84FF)), AccentPreset(id: "cyan", color: RGBA(hex: 0x64D2FF)),
        AccentPreset(id: "mint", color: RGBA(hex: 0x66D4CF)), AccentPreset(id: "green", color: RGBA(hex: 0x30D158)),
        AccentPreset(id: "gold", color: RGBA(hex: 0xFFC95C)), AccentPreset(id: "orange", color: RGBA(hex: 0xFF9F0A)),
        AccentPreset(id: "crimson", color: RGBA(hex: 0xE5283C)), AccentPreset(id: "pink", color: RGBA(hex: 0xFF6BA8)),
        AccentPreset(id: "purple", color: RGBA(hex: 0xBF5AF2)), AccentPreset(id: "white", color: RGBA(hex: 0xF2F2F7)),
    ]

    /// The colour a settings value names: a preset id or "#RRGGBB". Empty or anything else: nil, the form's own.
    public static func color(_ setting: String) -> RGBA? {
        if let preset = all.first(where: { $0.id == setting }) { return preset.color }
        let digits = setting.hasPrefix("#") ? String(setting.dropFirst()) : setting
        guard digits.utf8.count == 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { return nil }
        return RGBA(hex: value)
    }

    /// The settings value for a colour picked freely: "#RRGGBB".
    public static func setting(for color: RGBA) -> String {
        func byte(_ x: Double) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(color.r), byte(color.g), byte(color.b))
    }
}

extension Settings {
    /// The look these settings describe. An unknown form is the default one.
    public var look: MascotLook {
        MascotLook(form: MascotForm(rawValue: form) ?? MascotLook().form, accent: AccentPreset.color(accent),
                   iris: iris.isEmpty ? nil : IrisPattern(rest: iris, awake: irisAwake))
    }

    /// Puts on the pattern of a file like the settings' own: its `iris` and `irisAwake`. False when there is none in it.
    public mutating func wear(_ file: Data) -> Bool {
        let other = Settings.decode(file)
        guard !other.iris.isEmpty, IrisPattern(rest: other.iris, awake: other.irisAwake) != nil else { return false }
        form = MascotForm.gaze.rawValue; iris = other.iris; irisAwake = other.irisAwake
        return true
    }

    /// Cross-fades only: the user asked for it here, or the system's Reduce Motion is on.
    public func reducesMotion(system: Bool) -> Bool { system || motion == "reduced" }

    /// He keeps moving gently even when nothing happens. Off by default: at rest Tishka costs nothing.
    public func isLively(system: Bool) -> Bool { motion == "lively" && !system }
}
