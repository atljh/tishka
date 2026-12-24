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
    /// Somebody is in the middle of a sentence; nil: nobody can tell yet. What was known as the
    /// take began holds until it has heard enough itself.
    public var talking: Bool? { endpointer.talking ?? amid }
    /// What was said was said clearly, and nobody was in the middle of a sentence as the take
    /// began, or of a word as it was ended. "Do it" may be all that is left of "don't do it".
    public var whole: Bool { endpointer.loud && opening <= endpointer.threshold && endpointer.quiet > 0 }
    /// Frames have gone to the transcriber.
    public private(set) var transcribing: Bool
    /// The room's level, for the take that follows on the same open microphone. nil while it is
    /// still being measured: a take cut short in its first moment has nothing to hand on.
    public var noise: Double? { endpointer.settled ? endpointer.noise : nil }
    /// It ran to the cap.
    public var full: Bool { endpointer.full }
    private var endpointer: Endpointer
    private let amid: Bool?
    private var kept: [Frame] = []
    /// The end of a sentence that began before this take is going by.
    private var tail: Bool
    /// How loud it was as the take began: over the first few frames, where nothing is known of the moment before.
    // ponytail: a gap between two words that falls right there passes for silence. Asking for half
    // a second would turn away everybody who answers as soon as they have clicked; listening
    // before the click, on a microphone that is always open, is the way up.
    private var opening: Double
    private var openingFrames: Int

    /// - Parameter amid: whether somebody was in the middle of a sentence right before the first
    ///   frame, on the same open microphone; nil when nobody knows. A take that waits for speech
    ///   lets the rest of that sentence go by: it was not for him.
    public init(mode: Mode, feed: Feed, endpointer: Endpointer = Endpointer(), amid: Bool? = nil) {
        self.mode = mode
        self.endpointer = endpointer
        self.amid = amid
        transcribing = feed == .all
        tail = amid == true && feed == .fromSpeech
        opening = amid == true ? .infinity : 0
        openingFrames = amid == nil ? 3 : 0
    }

    /// The next frame, with its loudness.
    public mutating func feed(_ frame: Frame, rms: Double) -> Step {
        let decision = endpointer.feed(rms: rms)
        if openingFrames > 0 {
            openingFrames -= 1
            opening = max(opening, rms)
        }
        var step = Step(level: Endpointer.level(rms: rms), transcribe: [frame], ended: mode == .auto ? decision.done : endpointer.full)
        if tail {
            step.transcribe = []
            step.ended = endpointer.full   // it never pauses: that is no voice, and the room has to be measured again
            if endpointer.quiet >= Endpointer.gapMs {
                tail = false
                opening = 0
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

    /// The recogniser has read new words in it.
    public mutating func heardWords() { endpointer.heardWords() }

    /// It goes on with another microphone.
    public mutating func remeasure() { endpointer.remeasure() }

    /// Nobody has said anything to it yet: its clock has not begun.
    private mutating func startOver() { endpointer = Endpointer(thresholds: endpointer.thresholds, noise: endpointer.noise, quiet: endpointer.quiet) }
}
