import Foundation

/// Decides, one frame at a time, whether somebody is talking and when they have stopped.
///
/// It measures the room for the first moment, keeps tracking it while it is quiet, and counts as
/// speech only what stands well above it. Feed it one loudness value per frame of `frameSize`
/// samples at `sampleRate`: the constants below are in frames of that length.
public struct Endpointer: Sendable {
    /// Samples per second of the audio it is fed.
    public static let sampleRate = 16_000.0
    /// Samples in one frame.
    public static let frameSize = 1024
    /// One decision and one level value per frame.
    public static let frameMs = Double(frameSize) / sampleRate * 1000

    static let calibrateMs = 200.0   // the room's own level, measured right after the microphone opens
    static let spokeMs = 250.0       // this much talking before a pause may end it: a cough is not a question
    static let silenceMs = 1000.0    // this long quiet after talking: done
    static let nothingMs = 6000.0    // never started talking: give up
    static let maxMs = 60_000.0      // nothing records longer than this

    /// What counts as speech. Both numbers were tuned on processed audio in the reference; a raw
    /// microphone is quieter, so they stay adjustable without a rebuild.
    public struct Thresholds: Sendable, Equatable {
        /// Loudness (RMS of samples in -1…1) below which nothing is speech, however quiet the room.
        public var minSpeech: Double
        /// Speech must also be this many times louder than the room.
        public var overNoise: Double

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
    /// The room has been measured: `noise` means something.
    public var calibrated: Bool { carried || total > Self.calibrateMs }
    /// The cap was reached: whatever was said, the recording is over.
    public var full: Bool { total >= Self.maxMs }
    private let carried: Bool
    private var talked = 0.0, quiet = 0.0, total = 0.0

    /// - Parameter noise: the room's level from the recording before, when the microphone stayed
    ///   open in between: nothing is measured again, so the first word is not taken for the room.
    public init(thresholds: Thresholds = Thresholds(), noise: Double? = nil) {
        self.thresholds = thresholds
        self.noise = noise ?? 0
        carried = noise != nil
    }

    /// The next frame's loudness (`rms(_:)` of its samples).
    public mutating func feed(rms: Double) -> Decision {
        total += Self.frameMs
        if !carried, total <= Self.calibrateMs {
            noise = max(noise, rms)
            return Decision(speech: false, spoke: false, done: false)
        }
        let speech = rms > max(thresholds.minSpeech, noise * thresholds.overNoise)
        if speech {
            talked += Self.frameMs
            quiet = 0
        } else {
            quiet += Self.frameMs
            noise += (rms - noise) * (rms < noise ? 0.3 : 0.05)   // settles fast when it gets quieter, slowly when louder
        }
        let spoke = talked >= Self.spokeMs
        let done = (spoke && quiet >= Self.silenceMs) || (!spoke && total >= Self.nothingMs) || full
        return Decision(speech: speech, spoke: spoke, done: done)
    }

    /// Loudness of a frame: the root mean square of its samples.
    public static func rms(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count)).squareRoot()
    }

    /// 0…1 for the island's dot.
    public static func level(rms: Double) -> Double { min(1, rms * 10) }
}
