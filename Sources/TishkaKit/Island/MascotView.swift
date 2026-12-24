import SwiftUI
import TishkaCore

/// What the mascot's picture depends on besides the clock.
struct MascotInput: Equatable {
    var trail: MascotTrail
    var look = MascotLook()
    var speaking = false
    var lively = false
    var reducedMotion = false

    /// Dates double as the steady clock `MascotFrame` asks for.
    func frame(at date: Date) -> MascotFrame {
        trail.frame(at: date.timeIntervalSinceReferenceDate, speaking: speaking, reducedMotion: reducedMotion, lively: lively, look: look)
    }
}

/// Tishka: light in the box he is laid out in, `aspect` times as wide as it is high. Drawn only while
/// `Mascot.stillFor` says the picture changes.
struct MascotView: View {
    var input: MascotInput
    var rate = 30.0
    /// A fixed moment to draw (offscreen rendering); nil runs on the clock.
    var at: Date?
    /// Off: the last frame stays and nothing is scheduled (the panel is hidden or covered).
    var running = true

    var body: some View {
        LightView(picture: MovingPicture { [input] in Mascot.draw(input.frame(at: $0), style: .full, size: $1) } stillFor: { [input] in Mascot.stillFor(input.frame(at: $0)) },
                  key: input, bleed: 0.25, framesPerSecond: Float(rate), running: running, at: at)
            .accessibilityHidden(true)
    }
}
