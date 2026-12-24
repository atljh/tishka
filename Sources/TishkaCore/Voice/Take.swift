import Foundation

/// One recording, frame by frame: what the island's dot should show, which frames go on to be
/// transcribed, and when it is over. It never sees the samples; `Frame` is whatever the shell
/// records in (tests use numbers).
public struct Take<Frame> {
    /// How the recording ends.
    public enum Mode: Sendable {
        /// Ends by itself: a pause after speech, or nothing said at all.
        case auto
        /// Ends when its owner says so (a key is being held); a pause means nothing.
        case held
    }

    /// Which frames go to the transcriber.
    public enum Feed: Sendable {
        /// Every frame is transcribed from the first one: the user just asked to be heard.
        case all
        /// Nothing is transcribed until somebody talks; then the moment before it goes first, so
        /// the first sound is not lost. For listening that may go on for hours.
        case fromSpeech
    }

    /// What one frame set off.
    public struct Step {
        /// 0…1, for the island.
        public var level: Double
        /// Frames to hand to the transcriber now, oldest first.
        public var transcribe: [Frame]
        /// The recording ended with this frame.
        public var ended: Bool
    }

    /// Frames kept from before the first sound: about half a second.
    public static var preRoll: Int { 8 }

    public let mode: Mode
    /// Enough was said to be worth transcribing.
    public private(set) var spoke = false
    /// Frames have gone to the transcriber.
    public private(set) var transcribing: Bool
    /// The room's level, for the take that follows on the same open microphone. nil while it is
    /// still being measured: a take cut short in its first moment has nothing to hand on.
    public var noise: Double? { endpointer.calibrated ? endpointer.noise : nil }
    /// It ran to the cap.
    public var full: Bool { endpointer.full }
    private var endpointer: Endpointer
    private var kept: [Frame] = []

    public init(mode: Mode, feed: Feed, endpointer: Endpointer = Endpointer()) {
        self.mode = mode
        self.endpointer = endpointer
        transcribing = feed == .all
    }

    /// The next frame, with its loudness.
    public mutating func feed(_ frame: Frame, rms: Double) -> Step {
        let decision = endpointer.feed(rms: rms)
        spoke = decision.spoke
        var step = Step(level: Endpointer.level(rms: rms), transcribe: [frame], ended: mode == .auto ? decision.done : endpointer.full)
        if !transcribing {
            if decision.speech {
                transcribing = true
                step.transcribe = kept + [frame]
                kept = []
            } else {
                step.transcribe = []
                kept.append(frame)
                if kept.count > Self.preRoll { kept.removeFirst() }
            }
        }
        return step
    }
}
