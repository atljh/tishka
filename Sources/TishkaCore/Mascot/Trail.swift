import Foundation

/// What a mascot's view remembers between frames: the last few moods and stirs, so every change of mood and
/// every stir starts from exactly what was showing. Tell it what the island says; ask it for frames.
public struct MascotTrail: Sendable, Equatable {
    /// Stirs this close together are one: the blend to the first has not finished.
    public static let merge = 0.6
    public private(set) var spans: [MoodSpan]

    /// - Parameter time: now, on the clock the frames will use. The first mood counts as long settled.
    public init(mood: Mood = .idle, at time: TimeInterval) {
        spans = [MoodSpan(mood: mood, start: time - 3600)]
    }

    /// The island's word: the mood, when it began, and when something last happened.
    public mutating func note(mood: Mood, since start: TimeInterval, stirred: TimeInterval) {
        let last = spans[spans.count - 1]
        if mood != last.mood || start != last.start {
            spans.append(MoodSpan(mood: mood, start: start, stirred: max(stirred, start)))
        } else if stirred - last.shown >= Self.merge, stirred > last.stirred {
            spans.append(MoodSpan(mood: mood, start: start, stirred: stirred, shown: stirred))
        } else {
            return
        }
        if spans.count > 6 { spans.removeFirst(spans.count - 6) }
    }

    public func frame(at time: TimeInterval, speaking: Bool = false, reducedMotion: Bool = false, lively: Bool = false,
                      look: MascotLook = MascotLook()) -> MascotFrame {
        let now = spans[spans.count - 1], before = Array(spans.dropLast())
        return MascotFrame(time: time, mood: now.mood, moodStart: now.start, previous: before.last?.mood ?? now.mood, stirred: now.stirred,
                           speaking: speaking, reducedMotion: reducedMotion, lively: lively, look: look, before: before)
    }
}
