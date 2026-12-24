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

/// The moments at which the mascot's picture changes: 30 a second while he moves, then nothing
/// until `stillFor` says the next change is due, and nothing at all once he has settled.
/// `TimelineView` sleeps between entries, so a still mascot costs no frames and no timer.
///
/// Plain data: the timeline starts over when this value changes (a new mood, a stir, shown again)
/// and at no other time, and the view keeps its identity, so the face travels instead of being swapped.
struct MascotSchedule: TimelineSchedule, Equatable {
    static let frame: TimeInterval = 1.0 / 30

    var input: MascotInput
    /// Off: one picture and nothing scheduled (the panel is hidden or covered).
    var running = true

    func entries(from start: Date, mode: TimelineScheduleMode) -> Entries {
        Entries(due: start, stillFor: { [input, running] in running ? Mascot.stillFor(input.frame(at: $0)) : .infinity }, now: { Date() })
    }

    struct Entries: Sequence, IteratorProtocol {
        var due: Date?
        /// How long the picture stays the same from that moment on (`Mascot.stillFor`).
        let stillFor: (Date) -> TimeInterval
        let now: () -> Date

        mutating func next() -> Date? {
            guard let due else { return nil }
            // Never an entry in the past: after the Mac slept, carry on from now instead of replaying the gap.
            let date = Swift.max(due, now())
            let still = stillFor(date)
            self.due = still.isFinite ? date.addingTimeInterval(Swift.max(still, MascotSchedule.frame)) : nil
            return date
        }
    }
}

/// Tishka in a circle. Draws `Mascot.draw` and redraws only when `Mascot.stillFor` says the picture changes.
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
        return Group {
            if let at {
                picture(input, at)
            } else {
                TimelineView(MascotSchedule(input: input, running: running)) { picture(input, $0.date) }
            }
        }
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private func picture(_ input: MascotInput, _ date: Date) -> some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            context.translateBy(x: (size.width - side) / 2, y: (size.height - side) / 2)
            context.draw(Mascot.draw(input.frame(at: date), style: .face, size: side))
        }
    }
}
