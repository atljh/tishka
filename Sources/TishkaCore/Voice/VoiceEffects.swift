import Foundation

/// What the microphone is wanted for; dictation also has to type.
public enum VoiceUse: Sendable { case listening, dictation }

/// A recording on its way to becoming text. The shell makes one per recording, so one that is
/// still being finished never gets in the way of the next.
@MainActor public protocol TranscriptSession: AnyObject {
    /// The next frame: `Endpointer.frameSize` samples at `Endpointer.sampleRate`, mono.
    func feed(_ frame: [Float])
    /// No more frames. Returns the text of everything fed; an empty string when nothing was said.
    func finish() async -> Result<String, VoiceProblem>
    /// Stop: nothing of it is wanted. A `finish()` that is waiting returns at once.
    func cancel()
}

/// What `VoiceFlow` needs done in the world. The shell wires these to the island, the chat, the
/// microphone, the recogniser, the synthesiser and the pasteboard; tests record them.
public struct VoiceEffects {
    // MARK: The island
    /// `Island.setHandsFree`, and so on down to `chatNotice`: the island's calls of the same names.
    public var setHandsFree: @MainActor (Bool) -> Void = { _ in }
    public var setDictating: @MainActor (Bool) -> Void = { _ in }
    /// What has been dictated so far; it may still change. `stays`: the dictation goes on without the key.
    public var dictated: @MainActor (_ text: String, _ stays: Bool) -> Void = { _, _ in }
    /// Take Esc from every app, or give it back: while something is dictated, and until it is typed, it is for `cancelDictation`.
    public var holdEscape: @MainActor (Bool) -> Void = { _ in }
    public var setLevel: @MainActor (Double) -> Void = { _ in }
    public var chatListening: @MainActor (Bool) -> Void = { _ in }
    public var chatHeard: @MainActor (String) -> Void = { _ in }
    public var chatNotice: @MainActor (String) -> Void = { _ in }
    /// A short line beside the notch while a dictation is being tidied.
    public var status: @MainActor (String) -> Void = { _ in }
    /// Show the tiles for a moment: hands-free was switched, or a dictation began, from anywhere.
    public var reveal: @MainActor () -> Void = {}
    /// The chat is on the island (it has not been tucked away).
    public var chatOpen: @MainActor () -> Bool = { true }
    /// He began to read a reply aloud, or he is done or was stopped: once each for a reply.
    public var setSpeaking: @MainActor (Bool) -> Void = { _ in }
    /// Tishka's hands ask "May I?" right now, and nobody has answered yet.
    public var confirmPending: @MainActor () -> Bool = { false }
    /// Tell them no. There is no way to tell them yes from here: Allow takes a hand.
    public var cancelConfirm: @MainActor () -> Void = {}
    /// They are at work for the chat, and can be told something meanwhile.
    public var handsAtWork: @MainActor () -> Bool = { false }

    // MARK: The chat
    /// `ChatPort.isBusy`: a turn is running, and another cannot be sent.
    public var chatBusy: @MainActor () -> Bool = { false }
    /// `ChatPort.send`: `onText` gets the reply in pieces, an empty one for what is done and can be seen, and `onEnd` runs
    /// once when the turn is over. It shows the message by itself.
    public var send: @MainActor (_ text: String, _ onText: @escaping @MainActor (String) -> Void,
                                 _ onEnd: @escaping @MainActor () -> Void) -> Void = { _, _, onEnd in onEnd() }

    /// `ChatPort.interject`: something said while a turn runs. false: it was for nobody.
    public var interject: @MainActor (String) -> Bool = { _ in false }
    /// `HandsEngine.ahead`: the beginning of a sentence that is still being said.
    public var ahead: @MainActor (String) -> Void = { _ in }
    /// `Brain.early`: what has been said when they paused.
    public var early: @MainActor (String) -> Void = { _ in }

    // MARK: The Mac
    /// What stands in the way (a permission, a missing usage string). nil: go ahead.
    public var problem: @MainActor (VoiceUse) -> VoiceProblem? = { _ in nil }
    /// Ask for a permission that is missing: macOS's own question, or System Settings where only they can change the answer.
    /// Only ever for a click. Returns whether he has it now.
    public var allow: @MainActor (Permission) async -> Bool = { _ in false }
    /// Open the microphone; frames then arrive through `VoiceFlow.frame`. Returns once it is
    /// open, or with the reason it is not.
    public var openMic: @MainActor () async -> VoiceProblem? = { nil }
    /// Close it. Never called while it is still opening.
    public var closeMic: @MainActor () -> Void = {}
    /// Start turning a recording into text. `onPartial` gets the text so far while it is being said.
    public var transcribe: @MainActor (_ onPartial: (@MainActor @Sendable (String) -> Void)?) -> any TranscriptSession = { _ in Deaf() }
    /// Read a sentence out loud, after the ones before it.
    public var say: @MainActor (String) -> Void = { _ in }
    /// Stop talking at once and forget what was queued.
    public var stopSpeaking: @MainActor () -> Void = {}
    /// Type text at the caret, in the app it was dictated into. Returns why it could not, or nil when it is typed.
    public var paste: @MainActor (String, FrontApp?) async -> VoiceProblem? = { _, _ in nil }
    /// Watch (or stop watching) ordinary key presses; they arrive through `VoiceFlow.keyCancelled` and `typed`.
    public var watchKeys: @MainActor (Bool) -> Void = { _ in }
    /// How long nobody has touched the mouse or the keyboard, in seconds.
    public var untouched: @MainActor () -> TimeInterval = { 0 }

    // MARK: Time
    /// The clock every deadline is measured on.
    public var now: @MainActor () -> Date = { Date() }
    /// Call `tick()` at this moment (nil: nothing is pending). Replaces any earlier request.
    public var schedule: @MainActor (Date?) -> Void = { _ in }
    /// How the tidy-up's time limit waits.
    public var sleep: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }

    public init() {}
}

/// The transcriber of a flow nobody wired up.
private final class Deaf: TranscriptSession {
    func feed(_ frame: [Float]) {}
    func finish() async -> Result<String, VoiceProblem> { .failure(.failed) }
    func cancel() {}
}
