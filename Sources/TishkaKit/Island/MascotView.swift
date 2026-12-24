import SwiftUI
import TishkaCore

/// What the mascot's picture depends on besides the clock.
struct MascotInput: Equatable {
    var mood: Mood
    var previous: Mood
    var moodSince: Date
    var stirredAt: Date
    var speaking = false
    var reducedMotion = false

    /// Dates double as the steady clock `MascotFrame` asks for.
    func frame(at date: Date) -> MascotFrame {
        MascotFrame(time: date.timeIntervalSinceReferenceDate, mood: mood, moodStart: moodSince.timeIntervalSinceReferenceDate,
                    previous: previous, stirred: stirredAt.timeIntervalSinceReferenceDate, speaking: speaking, reducedMotion: reducedMotion)
    }
}

/// Tishka in a circle. Drawn only while `Mascot.stillFor` says the picture changes.
struct MascotView: View {
    var input: MascotInput
    /// A fixed moment to draw (offscreen rendering); nil runs on the clock.
    var at: Date?
    /// Off: the last frame stays and nothing is scheduled (the panel is hidden or covered).
    var running = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        var input = input
        input.reducedMotion = input.reducedMotion || reduceMotion
        return LightView(picture: MovingPicture { [input] in Mascot.draw(input.frame(at: $0), style: .face, size: $1) } stillFor: { [input] in Mascot.stillFor(input.frame(at: $0)) },
                         key: input, bleed: 0.25, framesPerSecond: 30, running: running, at: at)
            .accessibilityHidden(true)
    }
}
