import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A stretch of one mood: when it began and when something last happened in it.
public struct MoodSpan: Sendable, Equatable {
    public var mood: Mood
    public var start: TimeInterval
    public var stirred: TimeInterval
    public init(mood: Mood, start: TimeInterval, stirred: TimeInterval? = nil) {
        self.mood = mood; self.start = start; self.stirred = stirred ?? start
    }
}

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
    /// His voice is audible: his light follows it.
    public var speaking = false
    /// Keep the poses, drop the motion: moods change by cross-fade only.
    public var reducedMotion = false
    /// Keep moving gently even at rest. Off: once settled he is perfectly still, and costs nothing.
    public var lively = false
    /// The form he takes and the colour he wears.
    public var look = MascotLook()
    /// The moods before this one, oldest first, as they really were: with them a change of mood starts
    /// from exactly what was on screen, however quickly moods follow one another. Empty: `previous`, long settled.
    public var before: [MoodSpan] = []

    public init(time: TimeInterval, mood: Mood, moodStart: TimeInterval, previous: Mood = .idle, stirred: TimeInterval? = nil,
                speaking: Bool = false, reducedMotion: Bool = false, lively: Bool = false, look: MascotLook = MascotLook(),
                before: [MoodSpan] = []) {
        self.time = time; self.mood = mood; self.moodStart = moodStart; self.previous = previous
        self.stirred = stirred ?? moodStart; self.speaking = speaking; self.reducedMotion = reducedMotion
        self.lively = lively; self.look = look; self.before = before
    }

    /// The moods that show at this instant, oldest first, with how much of each: the weights add up to 1.
    ///
    /// A mood fades in over `seconds`; when the next one begins, its fade stops where it was. So at the
    /// instant a mood begins the mix is exactly the one that was showing, and a form that draws
    /// "its pose for each span, mixed by these weights" never jumps.
    public func blend(over seconds: Double) -> [(span: MoodSpan, weight: Double)] {
        var spans = before.isEmpty ? [MoodSpan(mood: previous, start: moodStart - 3600)] : before
        spans.append(MoodSpan(mood: mood, start: moodStart, stirred: stirred))
        var mix: [(span: MoodSpan, weight: Double)] = [(spans[0], 1)]
        for index in spans.indices.dropFirst() {
            let end = index + 1 < spans.count ? spans[index + 1].start : time
            let k = seconds > 0 ? Motion.smooth((end - spans[index].start) / seconds) : 1
            mix = mix.map { ($0.span, $0.weight * (1 - k)) }
            mix.append((spans[index], k))
        }
        return mix.filter { $0.weight > 0.0005 }
    }
}

public enum MascotStyle: Sendable {
    /// Made to read in the island's 24 pt circle.
    case face
    /// Large and detailed, for a card, the icon and the About window.
    case full
}

/// Tishka himself: light, drawn as vector shapes computed from a `MascotFrame`. No images, no engine, no state.
/// A platform shell replays the canvas with whatever it draws with.
///
/// Each form lives in its own directory behind the same four members; `frame.look.form` says which one draws.
public enum Mascot {
    /// The mascot in a `size` × `size` box, origin top left, y down, on black.
    public static func draw(_ frame: MascotFrame, style: MascotStyle = .face, size: Double) -> VectorCanvas {
        switch frame.look.form {
        case .whirl: WhirlForm.draw(frame, style: style, size: size)
        case .comet: CometForm.draw(frame, style: style, size: size)
        case .aurora: AuroraForm.draw(frame, style: style, size: size)
        case .pulse: PulseForm.draw(frame, style: style, size: size)
        case .ember: EmberForm.draw(frame, style: style, size: size)
        case .fireflies: FirefliesForm.draw(frame, style: style, size: size)
        }
    }

    /// How long the picture stays the same from this frame on. 0: he is moving, draw the next
    /// frame. Otherwise nothing changes for that many seconds (`.infinity`: until the frame's
    /// mood, `stirred`, `speaking` or look changes), so the shell can stop drawing and wake up then.
    /// This is what keeps Tishka at zero CPU while nothing happens.
    public static func stillFor(_ frame: MascotFrame) -> TimeInterval {
        switch frame.look.form {
        case .whirl: WhirlForm.stillFor(frame)
        case .comet: CometForm.stillFor(frame)
        case .aurora: AuroraForm.stillFor(frame)
        case .pulse: PulseForm.stillFor(frame)
        case .ember: EmberForm.stillFor(frame)
        case .fireflies: FirefliesForm.stillFor(frame)
        }
    }

    /// A look's icon artwork, without the rounded-square plate. The app's own icon is the default look.
    public static func icon(size: Double, look: MascotLook = MascotLook()) -> VectorCanvas {
        switch look.form {
        case .whirl: WhirlForm.icon(size: size, accent: look.accent)
        case .comet: CometForm.icon(size: size, accent: look.accent)
        case .aurora: AuroraForm.icon(size: size, accent: look.accent)
        case .pulse: PulseForm.icon(size: size, accent: look.accent)
        case .ember: EmberForm.icon(size: size, accent: look.accent)
        case .fireflies: FirefliesForm.icon(size: size, accent: look.accent)
        }
    }

    /// The plate behind a form's icon: a vertical gradient, top to bottom.
    public static func iconGradient(for form: MascotForm = MascotLook().form) -> (top: RGBA, bottom: RGBA) {
        switch form {
        case .whirl: WhirlForm.iconGradient
        case .comet: CometForm.iconGradient
        case .aurora: AuroraForm.iconGradient
        case .pulse: PulseForm.iconGradient
        case .ember: EmberForm.iconGradient
        case .fireflies: FirefliesForm.iconGradient
        }
    }
}

/// What a form's directory holds before its real drawing lands: a plain disc of its colour, dim when asleep.
enum MascotPlaceholder {
    static func draw(_ frame: MascotFrame, size: Double, tint: RGBA) -> VectorCanvas {
        var canvas = VectorCanvas()
        let color = (frame.look.accent ?? tint).opacity(frame.mood == .sleep ? 0.35 : 1)
        canvas.fill(VectorPath { $0.addCircle(center: CGPoint(x: size / 2, y: size / 2), radius: size * 0.3) }, color)
        return canvas
    }
}
