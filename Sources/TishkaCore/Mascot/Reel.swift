import Foundation

/// A short story told in moods, over and over: how a look is shown to someone choosing one, and in the README.
/// The frames are the ones the island would ask for, history included, so what is shown is what they will get.
public enum MascotReel {
    struct Beat { var mood: Mood; var seconds: Double; var stirEvery: Double? }
    static let beats = [
        Beat(mood: .idle, seconds: 2), Beat(mood: .listening, seconds: 2.4), Beat(mood: .working, seconds: 5.2, stirEvery: 1.3),
        Beat(mood: .needsYou, seconds: 4.2), Beat(mood: .done, seconds: 2.6), Beat(mood: .working, seconds: 1.8, stirEvery: 0.9),
        Beat(mood: .failed, seconds: 2.8), Beat(mood: .dance, seconds: 4), Beat(mood: .sleep, seconds: 3.4),
    ]
    public static let seconds = beats.reduce(0) { $0 + $1.seconds }

    /// The mood `time` seconds into the story, which starts again when it is over.
    public static func mood(at time: TimeInterval) -> Mood { beats[place(time).beat].mood }

    /// The picture `time` seconds into the story. `clock` is added to every time in the frame: it must grow steadily.
    public static func frame(at time: TimeInterval, look: MascotLook, reducedMotion: Bool = false) -> MascotFrame {
        let (lap, now, start) = place(time)
        var trail = MascotTrail(mood: .sleep, at: 0)
        // The last few beats are all a change of mood can remember; on the first lap there are fewer.
        var beat = now - 3, begins = start - (1...3).reduce(0) { $0 + beats[wrapped(now - $1)].seconds }
        while beat <= now {
            if lap > 0 || beat >= 0 {
                let this = beats[wrapped(beat)], last = min(time, begins + this.seconds - 0.001) - begins
                let stirs = this.stirEvery.map { Int((last / $0).rounded(.down)) } ?? 0
                for n in 0...max(stirs, 0) { trail.note(mood: this.mood, since: begins, stirred: begins + Double(n) * (this.stirEvery ?? 0)) }
            }
            begins += beats[wrapped(beat)].seconds
            beat += 1
        }
        return trail.frame(at: time, reducedMotion: reducedMotion, look: look)
    }

    private static func wrapped(_ beat: Int) -> Int { (beat % beats.count + beats.count) % beats.count }

    /// Which time through the story, which beat of it, and when that beat began.
    private static func place(_ time: TimeInterval) -> (lap: Int, beat: Int, start: TimeInterval) {
        let time = max(time, 0), lap = Int(time / seconds)
        var start = Double(lap) * seconds
        for (index, beat) in beats.enumerated() {
            if time < start + beat.seconds { return (lap, index, start) }
            start += beat.seconds
        }
        return (lap, beats.count - 1, start - beats[beats.count - 1].seconds)
    }
}
