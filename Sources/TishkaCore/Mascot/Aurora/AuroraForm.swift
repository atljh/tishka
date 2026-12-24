import Foundation

/// Placeholder: the real form replaces this directory. These four members are what `Mascot` calls.
enum AuroraForm {
    static func draw(_ frame: MascotFrame, style: MascotStyle, size: Double) -> VectorCanvas {
        MascotPlaceholder.draw(frame, size: size, tint: RGBA(hex: 0xBF5AF2))
    }

    static func stillFor(_ frame: MascotFrame) -> TimeInterval { .infinity }

    static func icon(size: Double, accent: RGBA?) -> VectorCanvas {
        draw(MascotFrame(time: 0, mood: .idle, moodStart: -10, look: MascotLook(form: .aurora, accent: accent)), style: .full, size: size)
    }

    static let iconGradient: (top: RGBA, bottom: RGBA) = (RGBA(hex: 0x2A1B5C), RGBA(hex: 0x0C0720))
}
