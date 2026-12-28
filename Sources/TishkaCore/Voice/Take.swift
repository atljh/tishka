import Foundation

/// One recording, frame by frame: what the island's dot should show, which frames go on to be
/// transcribed, and when it is over. It never sees the samples; `Frame` is whatever the shell
/// records in (tests use numbers).
public struct Take<Frame> {
    /// How the recording ends.
    public enum Mode: Sendable {
        /// Ends by itself: a pause after speech, or nothing said at all.
        case auto
        /// Ends when its owner says so (a dictation), or after `Dictation.longest`; a pause means nothing.
        case held
    }

    /// Which frames go to the transcriber.
    public enum Feed: Sendable {
        /// Every frame is transcribed from the first one: the user just asked to be heard.
        case all
        /// Nothing is transcribed until somebody talks; then the moment before it goes first, so
        /// the first sound is not lost. For listening that may go on for hours: until then no
        /// time counts, and it does not end.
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
    public var spoke: Bool { endpointer.spoke }
    /// Frames have gone to the transcriber.
    public private(set) var transcribing: Bool
    /// The end of a sentence that began before this take is going by.
    public private(set) var tail: Bool
    /// The room's level, for the take that follows on the same open microphone. nil while it is
    /// still being measured: a take cut short in its first moment has nothing to hand on.
    public var noise: Double? { endpointer.settled ? endpointer.noise : nil }
    /// The level, the words and the pauses it goes by.
    var endpointer: Endpointer
    private var kept: [Frame] = []

    /// - Parameter endpointer: what is known of the room so far. A take that waits for speech and
    ///   begins in the middle of a sentence (nobody has paused for long enough to end one) lets
    ///   the rest of that sentence go by: it was not for him.
    public init(mode: Mode, feed: Feed, endpointer: Endpointer = Endpointer()) {
        self.mode = mode
        self.endpointer = endpointer
        transcribing = feed == .all
        tail = feed == .fromSpeech && endpointer.quiet < Endpointer.silenceMs
    }

    /// The next frame, with its loudness.
    public mutating func feed(_ frame: Frame, rms: Double) -> Step {
        let decision = endpointer.feed(rms: rms)
        var step = Step(level: Endpointer.level(rms: rms), transcribe: [frame], ended: mode == .auto ? decision.done : endpointer.total >= Dictation.longest * 1000)
        if tail {
            step.transcribe = []
            step.ended = false
            if endpointer.quiet >= Endpointer.silenceMs {
                tail = false
                startOver()
            }
        } else if !transcribing {
            if decision.speech {
                transcribing = true
                step.transcribe = kept + [frame]
                kept = []
            } else {
                step.transcribe = []
                kept.append(frame)
                // Until the room is measured any of this may have been a voice: all of it is kept.
                if endpointer.settled {
                    kept.removeFirst(max(0, kept.count - Self.preRoll))
                    startOver()
                }
            }
        }
        return step
    }

    /// Nobody has said anything to it yet: its clock has not begun.
    private mutating func startOver() { endpointer = Endpointer(thresholds: endpointer.thresholds, noise: endpointer.noise) }
}
