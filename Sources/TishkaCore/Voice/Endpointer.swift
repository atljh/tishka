import Foundation

/// Decides, one frame at a time, whether somebody is talking and when they have stopped.
///
/// It measures the room for the first moment, keeps tracking it while it is quiet, and counts as
/// speech only what stands well above it. Feed it one loudness value per frame of `frameSize`
/// samples at `sampleRate`: the constants below are in frames of that length. A voice too soft for
/// that may still be read by the recogniser: its words count too (`heardWords`).
public struct Endpointer: Sendable {
    /// Samples per second of the audio it is fed.
    public static let sampleRate = 16_000.0
    /// Samples in one frame.
    public static let frameSize = 1024
    /// One decision and one level value per frame.
    public static let frameMs = Double(frameSize) / sampleRate * 1000

    static let calibrateMs = 200.0   // right after the microphone opens nothing is speech: the room is being measured
    static let settleMs = 1500.0     // what was measured may have been a voice: until then the level drops at once to anything quieter
    static let spokeMs = 250.0       // this much talking before a pause may end it: a cough is not a question
    static let silenceMs = 1000.0    // this long quiet after talking: done
    static let wordsMs = 2000.0      // the same where only the recogniser hears the voice: its words come late, and in bursts
    static let gapMs = 500.0         // two words of one sentence are closer together than this
    static let nothingMs = 6000.0    // never started talking: give up
    static let maxMs = 60_000.0      // nothing records longer than this

    /// What counts as speech. Both numbers were tuned on processed audio in the reference; a raw
    /// microphone is quieter, so they stay adjustable without a rebuild.
    public struct Thresholds: Sendable, Equatable {
        /// Loudness (RMS of samples in -1…1) below which nothing is speech, however quiet the room.
        public var minSpeech: Double
        /// Speech must also be this many times louder than the room.
        public var overNoise: Double
        /// Taken for the room before it has been measured: louder than most rooms are.
        var unknownRoom: Double { 4 * minSpeech }

        public init(minSpeech: Double = 0.012, overNoise: Double = 3) {
            self.minSpeech = minSpeech; self.overNoise = overNoise
        }

        /// `TISHKA_VOICE_MIN_SPEECH` and `TISHKA_VOICE_OVER_NOISE`, for tuning on real hardware.
        public init(environment: [String: String]) {
            self.init()
            func positive(_ name: String) -> Double? { environment[name].flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil } }
            if let value = positive("TISHKA_VOICE_MIN_SPEECH") { minSpeech = value }
            if let value = positive("TISHKA_VOICE_OVER_NOISE") { overNoise = value }
        }
    }

    /// What one frame added up to.
    public struct Decision: Sendable, Equatable {
        /// This frame is speech.
        public var speech: Bool
        /// Enough has been said for a pause to mean "finished".
        public var spoke: Bool
        /// Stop recording: a pause after speech, nothing said for too long, or the cap.
        public var done: Bool
    }

    public let thresholds: Thresholds
    /// The room's loudness as tracked so far.
    public private(set) var noise: Double
    /// The room has been measured: `noise` is not that of somebody who was already talking.
    public var settled: Bool { carried || total > Self.settleMs }
    /// Loud enough to be speech in this room.
    public var threshold: Double { max(thresholds.minSpeech, noise * thresholds.overNoise) }
    /// Enough talking stood out from the room to be sure of it.
    public var loud: Bool { talked >= Self.spokeMs }
    /// Enough has been said for a pause to mean "finished".
    public var spoke: Bool { loud || worded }
    /// Whether somebody is in the middle of a sentence: a gap between two words is not the end of
    /// it. nil: nobody was heard, but not for long enough to be sure of it.
    public var talking: Bool? { quiet >= Self.gapMs ? false : talked > 0 ? true : nil }
    /// The cap was reached: whatever was said, the recording is over.
    public var full: Bool { total >= Self.maxMs }
    /// How long nobody has talked, in milliseconds.
    public private(set) var quiet: Double
    private var carried: Bool
    private var talked = 0.0, total = 0.0, worded = false

    /// - Parameter noise: the room's level from the recording before, when the microphone stayed
    ///   open in between: nothing is measured again, so the first word is not taken for the room.
    ///   Infinite: it is loud here, nobody knows how loud. nil: nothing is known, and a first
    ///   moment louder than most rooms is taken for a voice.
    /// - Parameter quiet: how long nobody has talked there.
    public init(thresholds: Thresholds = Thresholds(), noise: Double? = nil, quiet: Double = 0) {
        self.thresholds = thresholds
        self.quiet = quiet
        self.noise = noise ?? thresholds.unknownRoom
        carried = noise?.isFinite == true
    }

    /// The next frame's loudness (`rms(_:)` of its samples).
    public mutating func feed(rms: Double) -> Decision {
        total += Self.frameMs
        // A voice has a dip every few hundred milliseconds, a fan has none: the quietest moment is the room.
        if !carried, total <= Self.settleMs { noise = min(noise, rms) }
        if !carried, total <= Self.calibrateMs { return Decision(speech: false, spoke: false, done: false) }
        let speech = rms > threshold
        if speech {
            talked += Self.frameMs
            quiet = 0
        } else {
            quiet += Self.frameMs
            noise += (rms - noise) * (rms < noise ? 0.3 : 0.05)   // settles fast when it gets quieter, slowly when louder
        }
        // A sound that has only just begun is never cut off: it may be the first word.
        let over = spoke ? quiet >= (loud ? Self.silenceMs : Self.wordsMs) : total >= Self.nothingMs && quiet >= Self.silenceMs
        return Decision(speech: speech, spoke: spoke, done: over || full)
    }

    /// The recogniser has read new words. Where little or nothing of them stood out from the
    /// room, that is how somebody talking is noticed.
    public mutating func heardWords() {
        guard !loud else { return }
        worded = true
        quiet = 0
    }

    /// The sound comes from another microphone now: the room is measured again. What was said so far still counts.
    public mutating func remeasure() {
        noise = thresholds.unknownRoom
        carried = false
        total = 0
    }

    /// Loudness of a frame: the root mean square of its samples.
    public static func rms(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count)).squareRoot()
    }

    /// 0…1 for the island's dot.
    public static func level(rms: Double) -> Double { min(1, rms * 10) }
}
