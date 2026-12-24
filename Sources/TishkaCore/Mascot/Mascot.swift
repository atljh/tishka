import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Everything the mascot's drawing depends on. Same frame, same picture.
public struct MascotFrame: Sendable, Equatable {
    /// Now, in seconds on any steady clock; the other times are on the same clock.
    public var time: TimeInterval
    public var mood: Mood
    /// When `mood` began.
    public var moodStart: TimeInterval
    /// What he was doing before: the first moments of a mood blend from it.
    public var previous: Mood
    /// When something last happened. He moves for a while after it, then settles into a still pose.
    public var stirred: TimeInterval
    /// His voice is audible: the mouth moves.
    public var speaking = false
    /// Keep the poses, drop the hops, shakes and loops.
    public var reducedMotion = false

    public init(time: TimeInterval, mood: Mood, moodStart: TimeInterval, previous: Mood = .idle, stirred: TimeInterval? = nil,
                speaking: Bool = false, reducedMotion: Bool = false) {
        self.time = time; self.mood = mood; self.moodStart = moodStart; self.previous = previous
        self.stirred = stirred ?? moodStart; self.speaking = speaking; self.reducedMotion = reducedMotion
    }
}

public enum MascotStyle: Sendable {
    /// Head and shoulders, made to read in the island's 24 pt circle.
    case face
    /// The whole of him, for the icon and the About window.
    case full
}

/// Tishka himself: vector shapes computed from a `MascotFrame`. No images, no engine, no state.
/// A platform shell replays the canvas with whatever it draws with.
public enum Mascot {
    /// The mascot in a `size` × `size` box, origin top left, y down.
    public static func draw(_ frame: MascotFrame, style: MascotStyle = .face, size: Double) -> VectorCanvas {
        // Placeholder until the real character lands in this directory: two eyes that close when asleep.
        var canvas = VectorCanvas()
        let asleep = frame.mood == .sleep
        for x in [0.36, 0.64] {
            let eye = VectorPath { path in
                if asleep {
                    path.addRoundedRect(in: CGRect(x: (x - 0.09) * size, y: 0.52 * size, width: 0.18 * size, height: 0.04 * size), cornerRadius: 0.02 * size)
                } else {
                    path.addEllipse(in: CGRect(x: (x - 0.08) * size, y: 0.38 * size, width: 0.16 * size, height: 0.24 * size))
                }
            }
            canvas.fill(eye, .white)
        }
        return canvas
    }

    /// How long the picture stays the same from this frame on. 0: he is moving, draw the next
    /// frame. Otherwise nothing changes for that many seconds (`.infinity`: until the frame's
    /// mood, `stirred` or `speaking` changes), so the shell can stop drawing and wake up then.
    /// This is what keeps Tishka at zero CPU while nothing happens.
    public static func stillFor(_ frame: MascotFrame) -> TimeInterval { .infinity }

    /// The app icon's artwork, without the rounded-square plate.
    public static func icon(size: Double) -> VectorCanvas {
        draw(MascotFrame(time: 0, mood: .idle, moodStart: -10), style: .full, size: size)
    }
}
