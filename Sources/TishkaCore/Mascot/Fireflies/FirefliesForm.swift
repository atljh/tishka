import Foundation

/// Placeholder: the real form replaces this directory. These four members are what `Mascot` calls.
enum FirefliesForm {
    static func draw(_ frame: MascotFrame, style: MascotStyle, size: Double) -> VectorCanvas {
        MascotPlaceholder.draw(frame, size: size, tint: RGBA(hex: 0xD6F26B))
    }

    static func stillFor(_ frame: MascotFrame) -> TimeInterval { .infinity }

    static func icon(size: Double, accent: RGBA?) -> VectorCanvas {
        draw(MascotFrame(time: 0, mood: .idle, moodStart: -10, look: MascotLook(form: .fireflies, accent: accent)), style: .full, size: size)
    }

    static let iconGradient: (top: RGBA, bottom: RGBA) = (RGBA(hex: 0x1F3D2A), RGBA(hex: 0x08140D))
}
