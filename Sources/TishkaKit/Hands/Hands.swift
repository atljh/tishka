import Foundation
import TishkaCore

/// Tishka's hands on this Mac: instant commands, and tasks carried out step by step by a model
/// that sees the screen. Everything that decides (what asks first, what is refused, when to stop)
/// is `HandsEngine` in TishkaCore; this gives it the real desktop and the island.
@MainActor public final class Hands: HandsPort {
    private let engine: HandsEngine
    let presence = PresenceWatch()

    /// - Parameters:
    ///   - island: shows what he is doing, his questions and how a task ended.
    ///   - llm: the user's model. A task needs one that takes images and tools.
    ///   - willAct: called right before keys go to another app. A window of Tishka's own that has the keyboard
    ///     gives it back then; one that still has it half a second later fails that step.
    ///   - stepAside: called right before he presses what lies under the island, with the seconds it takes.
    ///   - isWriting: the user is in the middle of writing to Tishka; he sends no key until they are done.
    public init(island: Island, llm: any LLMClient, willAct: @escaping @MainActor () -> Void = {}, stepAside: @escaping @MainActor (Double) -> Void = { _ in },
                isWriting: @escaping @MainActor () -> Bool = { false }) {
        let input = NativeInput()
        engine = HandsEngine(llm: llm, desktop: MacDesktop(input: input, willAct: willAct, stepAside: stepAside, isWriting: isWriting, onPointing: { island.setPointing($0) }),
                             mac: MacCommands(input: input),
                             work: { island.setWork($0) }, post: { island.post($0) })
        engine.chessEngine = { try await ChessEngine.answer($0) }
        // A locked or dark screen, sleep, another user: nobody is there to see what he does, or to answer him.
        presence.start { [weak engine] why, away in engine?.absence(why, away) }
    }

    /// Music transport for "pause the music": takes "play", "pause", "next" or "previous" and
    /// returns the name of the track that is on afterwards, nil when nothing is playing.
    /// Not set: he says he cannot control music yet.
    public var musicControl: (@MainActor (String, MusicPlayer?) async -> String?)? {
        get { engine.musicControl }
        set { engine.musicControl = newValue }
    }

    public var isBusy: Bool { engine.isBusy }

    public func instant(_ text: String) async -> HandsReply? {
        await engine.instant(text)
    }

    /// The beginning of a sentence that is still being said.
    public func ahead(_ text: String) {
        Task { await engine.ahead(text) }
    }

    public func early(_ text: String, before: String) async { await engine.early(text, before: before) }

    public func opens(_ text: String) async -> Bool { await engine.opens(text) }
    public func chess(_ text: String) async -> Bool? { await engine.chess(text) }

    public func run(task: String, asked: String, before: String = "") async -> HandsOutcome {
        await engine.run(task: task, asked: asked, before: before)
    }

    public func show(task: String, asked: String, saying: @escaping @MainActor (String) -> Void) async -> HandsOutcome {
        await engine.show(task: task, asked: asked, saying: saying)
    }

    public func hear(_ words: String) -> Bool { engine.hear(words) }

    public func screenshot() async throws -> Data {
        try await engine.screenshot()
    }

    public func stop() {
        engine.stop()
    }

    /// The user's Allow or Cancel on a question the hands asked. An answer to a question that is
    /// no longer waiting does nothing.
    public func answer(_ id: String, approved: Bool) {
        engine.answer(id, approved: approved)
    }
}
