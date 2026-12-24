import Foundation
import TishkaCore

/// Tishka's hands on this Mac: instant commands, and tasks carried out step by step by a model
/// that sees the screen. Everything that decides (what asks first, what is refused, when to stop)
/// is `HandsEngine` in TishkaCore; this gives it the real desktop and the island.
@MainActor public final class Hands: HandsPort {
    private let engine: HandsEngine

    /// - Parameters:
    ///   - island: shows what he is doing, his questions and how a task ended.
    ///   - llm: the user's model. A task needs one that takes images and tools.
    public init(island: Island, llm: any LLMClient) {
        let input = NativeInput()
        engine = HandsEngine(llm: llm, desktop: MacDesktop(input: input), mac: MacCommands(input: input),
                             work: { island.setWork($0) }, post: { island.post($0) })
    }

    /// Music transport for "pause the music": takes "play", "pause", "next" or "previous" and
    /// returns the name of the track that is on afterwards, nil when nothing is playing.
    /// Not set: he says he cannot control music yet.
    public var musicControl: (@MainActor (String) async -> String?)? {
        get { engine.musicControl }
        set { engine.musicControl = newValue }
    }

    public var isBusy: Bool { engine.isBusy }

    public func instant(_ text: String) async -> HandsReply? {
        await engine.reply(to: text)
    }

    public func run(task: String) async -> HandsOutcome {
        await engine.run(task: task)
    }

    public func screenshot() async -> Data? {
        await engine.screenshot()
    }

    public func stop() {
        engine.stop()
    }

    /// The user's Allow or Cancel on a question the hands asked. An answer to a question that is
    /// no longer waiting does nothing.
    public func answer(confirm id: String, approved: Bool) {
        engine.answer(confirm: id, approved: approved)
    }
}
