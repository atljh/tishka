import SwiftUI
import TishkaCore

// The island's few controls. All pure SwiftUI: the system's button styles are AppKit views, which
// neither take the island's colours nor draw offscreen.

/// A button that is only its label; pressing dims it.
struct BareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// "Open", "Allow", "Cancel", "Stop".
struct PillButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.ink) private var ink

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.island(13, .semibold))
            .foregroundStyle(ink.primary)
            .lineLimit(1)
            .padding(.horizontal, 13)
            .frame(height: Dim.control)
            .background(Capsule().fill(primary ? AnyShapeStyle(ink.color(.accent)) : AnyShapeStyle(configuration.isPressed ? ink.pressed : ink.fill)))
            .brightness(primary && configuration.isPressed ? -0.12 : 0)
            .contentShape(Capsule())
    }
}

/// A round button around one glyph: the microphone, the chevron.
struct IconButtonStyle: ButtonStyle {
    var fill: Color?
    @Environment(\.ink) private var ink

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(ink.primary)
            .frame(width: Dim.control, height: Dim.control)
            .background(Circle().fill(fill ?? (configuration.isPressed ? ink.pressed : ink.fill)))
            .contentShape(Circle())
    }
}

/// A key, drawn as a key: "⌘", "↩", "fn".
struct KeyCap: View {
    var label: String
    /// Inside a coloured button the cap is a lighter patch of it.
    var onColor = false
    @Environment(\.ink) private var ink

    init(_ label: String, onColor: Bool = false) { self.label = label; self.onColor = onColor }

    var body: some View {
        Text(verbatim: label)
            .font(.island(10.5, .semibold))
            .foregroundStyle(onColor ? ink.primary : ink.secondary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 4)
            .frame(minWidth: 16, minHeight: 16)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(onColor ? Color.white.opacity(0.22) : ink.fill))
            .accessibilityHidden(true)
    }
}

/// A hairline between sections, inset like the content.
struct SectionRule: View {
    @Environment(\.ink) private var ink
    var body: some View {
        Rectangle().fill(ink.hairline).frame(height: 1).padding(.horizontal, Dim.pad)
    }
}
