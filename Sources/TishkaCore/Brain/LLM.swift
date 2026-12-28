import Foundation

// One neutral way to ask a model, whichever one the user picked. The chat, dictation and the
// hands are written against these types once; each provider translates them to its own wire.

public enum LLMProviderID: String, Sendable, CaseIterable {
    case claude, gemini, local
    /// Apple's on-device model: no key, nothing leaves the Mac, text only, short context.
    case apple

    /// It may be asked in the middle of a sentence, and the answer dropped if that goes on. A model on this Mac answers one
    /// question after the other, so that a dropped one would hold up the next, and Gemini without payment takes few a minute.
    var takesEarly: Bool { self == .claude }
}

/// Every provider names two models: a quick one for talk, a strong one for work.
public enum LLMTier: String, Sendable { case fast, strong }

public struct LLMCapabilities: Sendable, Equatable {
    public var provider: LLMProviderID
    /// Accepts screenshots.
    public var images: Bool
    public var tools: Bool
    /// The text arrives as it is written, rather than whole at the end.
    public var streams: Bool
    /// A sentence for the user when the provider cannot be used right now (no key, server not running). nil: ready.
    public var problem: String?
    /// It can work on the Mac: it sees the screen and says what to do there.
    var hasHands: Bool { problem == nil && images && tools }
    public init(provider: LLMProviderID, images: Bool, tools: Bool, streams: Bool = false, problem: String? = nil) {
        self.provider = provider; self.images = images; self.tools = tools; self.streams = streams; self.problem = problem
    }
}

public struct LLMTool: Sendable, Equatable {
    public var name: String
    public var description: String
    /// JSON Schema of the arguments: an object schema with every property required and no extras.
    public var schema: JSONValue
    public init(name: String, description: String, schema: JSONValue) {
        self.name = name; self.description = description; self.schema = schema
    }
}

public enum LLMPart: Sendable, Equatable {
    case text(String)
    case jpeg(Data)
}

public struct LLMToolCall: Sendable, Equatable {
    public var id: String
    public var name: String
    public var arguments: JSONValue
    public init(id: String, name: String, arguments: JSONValue) { self.id = id; self.name = name; self.arguments = arguments }
}

public struct LLMToolResult: Sendable, Equatable {
    /// The id of the call this answers.
    public var id: String
    public var parts: [LLMPart]
    public var isError: Bool
    public init(id: String, parts: [LLMPart], isError: Bool = false) { self.id = id; self.parts = parts; self.isError = isError }
    public init(id: String, text: String, isError: Bool = false) { self.init(id: id, parts: [.text(text)], isError: isError) }
}

/// What the model said in one turn.
public struct LLMAssistantTurn: Sendable, Equatable {
    public var text: String
    public var toolCalls: [LLMToolCall]
    /// The turn exactly as the provider sent it (thinking blocks, signatures). A client sends this
    /// back as is when it is its own; text and calls are the fallback for any other provider.
    public var raw: JSONValue?
    /// Which provider `raw` belongs to.
    public var provider: LLMProviderID?
    public init(text: String, toolCalls: [LLMToolCall] = [], raw: JSONValue? = nil, provider: LLMProviderID? = nil) {
        self.text = text; self.toolCalls = toolCalls; self.raw = raw; self.provider = provider
    }
}

public enum LLMMessage: Sendable, Equatable {
    case user([LLMPart])
    case assistant(LLMAssistantTurn)
    /// The results of every call of the assistant turn just before, in the same order.
    case toolResults([LLMToolResult])

    public static func user(_ text: String) -> LLMMessage { .user([.text(text)]) }
    public static func assistant(_ text: String) -> LLMMessage { .assistant(LLMAssistantTurn(text: text)) }
}

public struct LLMRequest: Sendable, Equatable {
    public enum ToolChoice: Sendable, Equatable { case auto, none }
    public enum Effort: String, Sendable { case low, medium, high }

    public var tier = LLMTier.fast
    public var system = ""
    public var messages: [LLMMessage]
    public var tools: [LLMTool] = []
    public var toolChoice = ToolChoice.auto
    /// At most one tool call per turn (for tools that must not run side by side).
    public var oneToolAtATime = false
    /// A cap on the whole answer. Thinking counts against it on most providers, so leave room.
    public var maxTokens = 2000
    public var effort: Effort? = .low
    /// The system prompt repeats between requests: let the provider cache it.
    public var cacheSystem = false
    /// Ask for a JSON object of this schema instead of prose, where the provider can.
    public var jsonSchema: JSONValue?
    /// Give up if nothing at all arrives for this long. nil: the provider's own patience (a local model needs more of it).
    public var timeout: TimeInterval?

    public init(tier: LLMTier = .fast, system: String = "", messages: [LLMMessage], tools: [LLMTool] = [],
                maxTokens: Int = 2000) {
        self.tier = tier; self.system = system; self.messages = messages; self.tools = tools; self.maxTokens = maxTokens
    }
}

public struct LLMReply: Sendable, Equatable {
    public enum Stop: Sendable, Equatable {
        case end
        /// Run `turn.toolCalls`, send the results, ask again.
        case toolUse
        case maxTokens
        case refusal
        case other(String)
        /// Claude's own word for a reply that never took the shape its tools or its schema ask for. Nothing in it counts.
        static let misshapen = Self.other("schema_enforcement_failed")
    }
    public var turn: LLMAssistantTurn
    public var stop: Stop
    public var text: String { turn.text }
    public init(turn: LLMAssistantTurn, stop: Stop) { self.turn = turn; self.stop = stop }
}

public struct LLMError: Error, Sendable, Equatable {
    public enum Kind: String, Sendable {
        case noKey, keyRejected, rateLimited, overloaded, unreachable, modelMissing, tooLong, timedOut, unsupported, other
    }
    public var kind: Kind
    public var provider: LLMProviderID
    public var status: Int?
    /// One sentence for the user, in the app's language. Never contains a key.
    public var message: String
    public init(kind: Kind, provider: LLMProviderID, status: Int? = nil, message: String) {
        self.kind = kind; self.provider = provider; self.status = status; self.message = message
    }
}

/// A model that can be asked. `LLMRouter` (the user's choice) is the one the features get; each
/// provider is one too, and so is the scripted fake in tests.
public protocol LLMClient: Sendable {
    /// What can be asked of it right now.
    func capabilities() async -> LLMCapabilities
    /// One request, one reply. `onText` gets the text as it arrives, where the provider streams
    /// (otherwise once, at the end). Throws `LLMError`, or `CancellationError` when the task is cancelled.
    func complete(_ request: LLMRequest, onText: (@Sendable (String) -> Void)?) async throws -> LLMReply
}

extension LLMClient {
    public func complete(_ request: LLMRequest) async throws -> LLMReply { try await complete(request, onText: nil) }
}

// MARK: - Ports between the features

/// What the Mac is up to, in one word, for the chat's "right now" note.
public enum AmbientMood: String, Sendable, CaseIterable { case idle, away, battery, hot, focus, music }

/// How a task of Tishka's hands ended.
public struct HandsOutcome: Sendable, Equatable {
    public enum State: String, Sendable { case done, stopped, refused, failed }
    public var state: State
    /// What was done, in order, one short line each (at most 10).
    public var actions: [String]
    /// What he noted along the way; the last one is the result (at most 6).
    public var notes: [String]
    /// The app the task ended in.
    public var app: String?
    /// With `.failed`: one sentence for the user.
    public var error: String?
    /// The user called a halt: Stop, Esc twice, a screen that was locked or went dark. It ends more than this task:
    /// nothing else they had asked for may run after it.
    public var halted: Bool
    /// What the user said while it ran, each changing what was wanted.
    public var added: [String]
    /// What he was to press or to write in was not there by that name, or there were several.
    var lost = false
    /// The last of `added` ended the task, and nobody has answered it.
    var unheard = false
    public init(state: State, actions: [String] = [], notes: [String] = [], app: String? = nil, error: String? = nil, halted: Bool = false,
                added: [String] = []) {
        self.state = state; self.actions = actions; self.notes = notes; self.app = app; self.error = error; self.halted = halted; self.added = added
    }
}

/// The answer to something done at once, without a model.
public struct HandsReply: Sendable, Equatable {
    /// The line to show, and to say unless `isSeen`.
    public var text: String
    /// It quotes what is on the user's screen: shown to the user, but kept out of what a model is later told.
    public var quotesScreen: Bool
    /// It says no more than what has just happened before the user's eyes: shown, and not read out.
    public var isSeen: Bool
    public init(_ text: String, quotesScreen: Bool = false, isSeen: Bool = false) { self.text = text; self.quotesScreen = quotesScreen; self.isSeen = isSeen }
}

/// What the chat can ask of Tishka's hands. Implemented on macOS; the chat works without it.
@MainActor public protocol HandsPort: AnyObject {
    /// Things done at once, without a model: "lock the screen", "open Safari", "next tab",
    /// "what's on port 3000?". nil if `text` is not one of them.
    func instant(_ text: String) async -> HandsReply?
    /// Whether it begins with something that he can open here ("open Notes and write a list"), so that it is for his hands.
    func opens(_ text: String) async -> Bool
    /// Whether it asks for a move at the chessboard in front of them: to be shown (true) or made. nil: neither.
    func chess(_ text: String) async -> Bool?
    /// Do something on the Mac. Reports progress to the island itself, asks before anything
    /// consequential, never throws.
    /// - Parameters:
    ///   - asked: the user's own words: the task is a model's.
    ///   - before: what was said last, when the task is their words too and may speak of it.
    func run(task: String, asked: String, before: String) async -> HandsOutcome
    /// Show the user where something is, or the way to it: they press, his hands only point. Otherwise like `run`.
    /// - Parameter saying: gets the words beside each ring as it comes up, to read them aloud.
    func show(task: String, asked: String, saying: @escaping @MainActor (String) -> Void) async -> HandsOutcome
    /// They have paused in the middle of saying this, or it is all of it: he may ask the model already, and does nothing yet.
    func early(_ text: String, before: String) async
    /// Something the user says while a task runs: it counts from then on. false: none does, so it was not for his hands.
    func hear(_ words: String) -> Bool
    /// The screen right now, as a JPEG at most 1024 px on its long edge. Without the permission it is asked for, and the error says so.
    func screenshot() async throws -> Data
    func stop()
}

extension HandsPort {
    public func early(_ text: String, before: String) async {}
    public func chess(_ text: String) async -> Bool? { nil }
}

/// The conversation with Tishka, as the voice and the island see it.
@MainActor public protocol ChatPort: AnyObject {
    /// A turn is in progress; `send` would be refused.
    var isBusy: Bool { get }
    /// Say something to Tishka. Accepted, it is echoed on the island (nobody else repeats it there), and the reply
    /// streams after it. `onText` gets the same pieces, and what he shows the user (to speak them); `onEnd` runs exactly once when the turn is
    /// over, however it ended.
    func send(_ text: String, onText: (@MainActor (String) -> Void)?, onEnd: (@MainActor () -> Void)?)
    /// Something said while a turn runs: "stop" ends it, anything else goes to the task his hands are at, and shows.
    /// false: it was for nobody.
    @discardableResult func interject(_ text: String) -> Bool
    /// Stop the turn in progress, if any.
    func cancel()
}
