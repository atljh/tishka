import SwiftUI
import TishkaCore

// The island's tokens (docs/DESIGN.md, "The island's look"). Dark always: nothing here follows
// the system appearance, only Increase Contrast.

/// Whites and fills. `strong` is Increase Contrast: greys move towards white, hairlines become lines.
struct Ink: Equatable {
    var strong = false

    var primary: Color { .white }
    var secondary: Color { .white.opacity(strong ? 0.85 : 0.6) }
    var tertiary: Color { .white.opacity(strong ? 0.65 : 0.35) }
    /// Buttons, key caps, the text field.
    var fill: Color { .white.opacity(strong ? 0.24 : 0.13) }
    var pressed: Color { .white.opacity(strong ? 0.34 : 0.2) }
    /// A row under the pointer.
    var hover: Color { .white.opacity(strong ? 0.16 : 0.08) }
    var hairline: Color { .white.opacity(strong ? 0.45 : 0.1) }

    func color(_ tint: Tint) -> Color {
        switch tint {
        case .neutral: return secondary
        case .accent: return RGBA(hex: 0x0A84FF).color
        case .working, .meeting: return RGBA(hex: 0x64D2FF).color
        case .listening: return RGBA(hex: 0xFF9F0A).color
        case .done: return RGBA(hex: 0x30D158).color
        case .attention: return RGBA(hex: 0xFFD60A).color
        case .failed: return RGBA(hex: 0xFF453A).color
        case .focus: return RGBA(hex: 0xBF5AF2).color
        case .music: return RGBA(hex: 0xFF375F).color
        }
    }

    /// A project's colour: `hsl(hue, 70 %, 55 %)`, the same wherever that project shows.
    static func project(hue: Double) -> RGBA {
        guard hue.isFinite else { return project(hue: 0) }   // no whole number to switch on below
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let s = 0.7, l = 0.55
        let chroma = (1 - abs(2 * l - 1)) * s
        let x = chroma * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let m = l - chroma / 2
        let (r, g, b): (Double, Double, Double)
        switch Int(h) {
        case 0: (r, g, b) = (chroma, x, 0)
        case 1: (r, g, b) = (x, chroma, 0)
        case 2: (r, g, b) = (0, chroma, x)
        case 3: (r, g, b) = (0, x, chroma)
        case 4: (r, g, b) = (x, 0, chroma)
        default: (r, g, b) = (chroma, 0, x)
        }
        return RGBA(r + m, g + m, b + m)
    }
}

private struct InkKey: EnvironmentKey { static let defaultValue = Ink() }

extension EnvironmentValues {
    var ink: Ink {
        get { self[InkKey.self] }
        set { self[InkKey.self] = newValue }
    }
}

/// Sizes that are the same on every display. What depends on the display is in `IslandMetrics`.
enum Dim {
    /// Padding of everything under the bar.
    static let pad: CGFloat = 14
    /// The face in a question card.
    static let cardFace: CGFloat = 52
    static let row: CGFloat = 44
    /// How far a row's highlight reaches past its text.
    static let rowBleed: CGFloat = 8
    static let control: CGFloat = 28
    static let openRadius: CGFloat = 24
    static let dot: CGFloat = 7
    static let micDot: CGFloat = 8
}

extension Animation {
    /// Size changes of the shape.
    static let island = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.5)
    /// Content arriving once the shape has room for it; `index` staggers rows.
    static func arrive(_ index: Int = 0) -> Animation { .easeOut(duration: 0.2).delay(0.16 + 0.03 * Double(index)) }
    static let leave = Animation.easeIn(duration: 0.12)
}

extension AnyTransition {
    /// Fades in late (the shape grows first) and out early (before it shrinks).
    static func content(_ index: Int = 0) -> AnyTransition {
        .asymmetric(insertion: .opacity.animation(.arrive(index)), removal: .opacity.animation(.leave))
    }
}

extension Font {
    static func island(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
}

extension LineIcon {
    /// nil: the plain dot, drawn as a shape.
    var symbol: String? {
        switch self {
        case .dot: return nil
        case .bolt: return "bolt.fill"
        case .clock: return "clock"
        case .glass: return "waterbottle"
        case .figure: return "figure.cooldown"
        case .moon: return "moon.fill"
        case .note: return "music.note"
        case .timer: return "timer"
        case .mic: return "mic.fill"
        case .search: return "magnifyingglass"
        case .terminal: return "terminal"
        case .sparkles: return "sparkles"
        case .pencil: return "pencil"
        case .ellipsis: return "ellipsis"
        case .check: return "checkmark"
        case .exclamation: return "exclamationmark"
        case .xmark: return "xmark"
        }
    }
}

extension TileIcon {
    var symbol: String {
        switch self {
        case .shield: return "shield.lefthalf.filled"
        case .question: return "bubble.left.fill"
        case .cursor: return "cursorarrow"
        case .pullRequest: return "arrow.triangle.pull"
        case .failed: return "xmark.circle.fill"
        case .hammer: return "hammer.fill"
        case .calendar: return "calendar"
        case .moon: return "moon.fill"
        case .play: return "play.fill"
        case .pause: return "pause.fill"
        }
    }
}

/// `@State`, as the property wrapper it has always been. With the macOS 27 SDK the bare attribute
/// is a macro whose compiler plugin ships only with Xcode, so a Command Line Tools build cannot expand it.
typealias Held<Value> = SwiftUI.State<Value>
