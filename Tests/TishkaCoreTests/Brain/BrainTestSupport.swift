import Foundation
import Testing
@testable import TishkaCore
#if os(Windows)
import WinSDK
#endif

private let scratchRoot: URL = {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-brain-tests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    atexit { try? FileManager.default.removeItem(at: scratchRoot) }
    return directory
}()

/// A new folder for one test's files, gone when the run ends. A test names every file it uses: none falls back to
/// `Paths`, and with it to the real `~/.tishka`.
func scratchDirectory() throws -> URL {
    let directory = scratchRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

func fixture(_ name: String) throws -> Data {
    let fixtures = try #require(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
    return try Data(contentsOf: fixtures.appendingPathComponent("brain/\(name)"))
}

/// Seconds this thread has worked. A busy machine makes a test wait, and waiting is not what a limit on work is about.
func threadSeconds() -> Double {
    #if os(Windows)
    var begun = FILETIME(), ended = FILETIME(), kernel = FILETIME(), user = FILETIME()
    GetThreadTimes(GetCurrentThread(), &begun, &ended, &kernel, &user)
    return [kernel, user].reduce(0) { $0 + Double(UInt64($1.dwHighDateTime) << 32 | UInt64($1.dwLowDateTime)) / 1e7 }
    #else
    var time = timespec()
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
    return Double(time.tv_sec) + Double(time.tv_nsec) / 1e9
    #endif
}

/// A JSON value written as JSON: expectations read like the providers' documentation, key order included.
func json(_ text: String) throws -> JSONValue { try JSONValue.parse(text) }

/// Collects what an `onText` is given.
final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [String] = []
    var pieces: [String] { lock.withLock { all } }
    func take(_ piece: String) { lock.withLock { all.append(piece) } }
}

/// The error a request fails with.
func failure(of request: () async throws -> LLMReply) async -> LLMError {
    do {
        _ = try await request()
        Issue.record("the request should have failed")
    } catch let error as LLMError {
        return error
    } catch {
        Issue.record("the request failed with \(type(of: error)), not with a sentence")
    }
    return LLMError(kind: .other, provider: .claude, message: "")
}

/// His settings file, as his sentences name it. A suite that compares them reads this before anything else: until some suite
/// has chosen a home for the tests it is still about to change.
let settingsFile: String = {
    IslandTestHome.use()
    return Paths.shown(Paths.settings.path)
}()

/// A key store over a scratch file with these lines.
func keys(_ lines: String = "") throws -> KeyStore {
    let file = try scratchDirectory().appendingPathComponent(".env")
    if !lines.isEmpty { try Data(lines.utf8).write(to: file) }
    return KeyStore(file: file)
}

/// A transport that answers from a script and keeps what it was sent. No socket anywhere.
final class ScriptedWire: WireTransport, @unchecked Sendable {
    enum Step {
        /// A response whose body arrives in these chunks; `then` ends the body with an error.
        case respond(status: Int = 200, headers: [String: String] = [:], chunks: [Data], then: Error? = nil)
        /// No response at all.
        case fail(Error)
        /// Nothing arrives until the task is cancelled.
        case hang
    }

    private let lock = NSLock()
    private var steps: [Step]
    private var sent: [WireRequest] = []
    /// What says so at `/api/version`; nil: another server. That question is none of the `requests`.
    private let ollama: String?

    init(_ steps: [Step], ollama: String? = nil) { self.steps = steps; self.ollama = ollama }

    var requests: [WireRequest] { lock.withLock { sent } }

    /// The body of request `index`, as JSON.
    func body(_ index: Int = 0) throws -> JSONValue {
        try JSONValue.parse(try #require(requests[index].body))
    }

    func send(_ request: WireRequest) async throws -> WireResponse {
        if request.url.path == "/api/version" {
            let (body, feed) = AsyncThrowingStream<Data, Error>.makeStream()
            feed.yield(Data((ollama ?? "404 page not found").utf8))
            feed.finish()
            return WireResponse(status: ollama == nil ? 404 : 200, body: body)
        }
        let step: Step? = lock.withLock {
            sent.append(request)
            return steps.isEmpty ? nil : steps.removeFirst()
        }
        switch step {
        case .respond(let status, let headers, let chunks, let then):
            let (body, feed) = AsyncThrowingStream<Data, Error>.makeStream()
            for chunk in chunks { feed.yield(chunk) }
            feed.finish(throwing: then)
            return WireResponse(status: status, headers: headers, body: body)
        case .fail(let error):
            throw error
        case .hang:
            try await Task.sleep(nanoseconds: 60_000_000_000)
            throw WireFailure.timedOut
        case nil:
            Issue.record("the transport was asked more often than the script expects")
            throw WireFailure.unreachable
        }
    }
}

extension ScriptedWire.Step {
    static func respond(_ body: Data) -> ScriptedWire.Step { .respond(chunks: [body]) }

    static func respond(_ body: String) -> ScriptedWire.Step { .respond(Data(body.utf8)) }

    static func respond(_ status: Int, headers: [String: String] = [:], _ body: Data) -> ScriptedWire.Step {
        .respond(status: status, headers: headers, chunks: [body])
    }

    static func respond(_ status: Int, headers: [String: String] = [:], _ body: String) -> ScriptedWire.Step {
        .respond(status, headers: headers, Data(body.utf8))
    }
}

extension Data {
    /// Cut into pieces of `size` bytes: a stream never breaks where the events do.
    func chunks(of size: Int) -> [Data] {
        stride(from: 0, to: count, by: size).map { subdata(in: $0..<Swift.min($0 + size, count)) }
    }
}

/// A model that answers from a script and keeps what it was asked.
final class ScriptedLLM: LLMClient, @unchecked Sendable {
    enum Step {
        /// A reply; `pieces` go to `onText` first, as a streaming provider sends them.
        case reply(LLMReply, pieces: [String] = [])
        case fail(Error)
        /// Never answers: waits to be cancelled.
        case hang
        /// Answers only once its task is cancelled, as a client that does not watch for it would.
        case late(LLMReply)
    }

    private let lock = NSLock()
    private var steps: [Step]
    private var asked: [LLMRequest] = []
    let abilities: LLMCapabilities

    init(_ provider: LLMProviderID = .claude, images: Bool = true, tools: Bool = true, problem: String? = nil, _ steps: [Step] = []) {
        abilities = LLMCapabilities(provider: provider, images: images, tools: tools, streams: provider == .claude || provider == .apple, problem: problem)
        self.steps = steps
    }

    var requests: [LLMRequest] { lock.withLock { asked } }

    func capabilities() async -> LLMCapabilities { abilities }

    func complete(_ request: LLMRequest, onText: (@Sendable (String) -> Void)?) async throws -> LLMReply {
        let step: Step? = lock.withLock {
            asked.append(request)
            return steps.isEmpty ? nil : steps.removeFirst()
        }
        switch step {
        case .reply(let reply, let pieces):
            for piece in pieces { onText?(piece) }
            return reply
        case .fail(let error):
            throw error
        case .hang:
            try await Task.sleep(nanoseconds: 60_000_000_000)
            throw CancellationError()
        case .late(let reply):
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            return reply
        case nil:
            Issue.record("the model was asked more often than the script expects")
            throw LLMError(kind: .other, provider: abilities.provider, message: "unscripted")
        }
    }
}

extension ScriptedLLM.Step {
    /// A reply that streams as `text`.
    static func says(_ text: String, stop: LLMReply.Stop = .end) -> ScriptedLLM.Step {
        .reply(LLMReply(turn: LLMAssistantTurn(text: text), stop: stop), pieces: text.isEmpty ? [] : [text])
    }

    /// A reply that asks for tools, with `text` beside the calls.
    static func calls(_ text: String = "", _ calls: LLMToolCall...) -> ScriptedLLM.Step {
        .reply(LLMReply(turn: LLMAssistantTurn(text: text, toolCalls: calls), stop: .toolUse), pieces: text.isEmpty ? [] : [text])
    }

    /// A verdict of the claims check.
    static func verdict(_ json: String) -> ScriptedLLM.Step { .reply(LLMReply(turn: LLMAssistantTurn(text: json), stop: .end)) }
}

func useComputer(_ task: String, id: String = "call-1") -> LLMToolCall {
    LLMToolCall(id: id, name: "use_computer", arguments: ["task": .string(task)])
}

func lookAtScreen(id: String = "call-look") -> LLMToolCall {
    LLMToolCall(id: id, name: "look_at_screen", arguments: [:])
}

extension LLMMessage {
    /// The text of a user or assistant message, for assertions.
    var text: String {
        switch self {
        case .user(let parts): return parts.compactMap { if case .text(let text) = $0 { return text } else { return nil } }.joined()
        case .assistant(let turn): return turn.text
        case .toolResults: return ""
        }
    }
}
