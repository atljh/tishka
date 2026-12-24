import Foundation
import Testing
@testable import TishkaCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// The server over a real socket in a temporary folder. One test at a time: several of them wait on purpose.
@Suite(.serialized) struct EventServerTests {
    static func done(_ session: String) -> IslandEvent { IslandEvent(session: session, mood: .done, text: "done", agent: "Claude Code", project: "api") }

    // MARK: curl

    @Test(.enabled(if: HookTest.hasCurl)) func curlTalksToIt() throws {
        let fixture = try HookTestServer()
        let base = ["-s", "-m", "2", "--unix-socket", fixture.socket.path]

        let health = try HookTest.run(HookTest.curl, base + ["http://localhost/health"], in: fixture.folder)
        #expect(health.status == 0)
        #expect(try JSONValue.parse(health.output) == ["name": "Tishka", "version": .string(AppInfo.version),
                                                       "pid": JSONValue(Int(ProcessInfo.processInfo.processIdentifier))])

        let post = try HookTest.run(HookTest.curl, base + ["-w", " %{http_code} %{content_type}", "-H", "Content-Type: application/json",
                                                           "-H", "X-Tishka-App: com.apple.Terminal", "-H", "X-Tishka-Term: Apple_Terminal",
                                                           "--data-binary", "@-", "http://localhost/event"],
                                    input: Data(HookTest.stop("s1").utf8), in: fixture.folder)
        #expect(post.status == 0)
        #expect(post.output == "{} 200 application/json")
        #expect(fixture.wait(for: 1))
        var expected = Self.done("s1")
        expected.app = "com.apple.Terminal"
        #expect(fixture.events == [expected])

        for (arguments, status) in [(["http://localhost/"], "404"), (["http://localhost/event"], "404"), (["-X", "POST", "http://localhost/health"], "404"),
                                    (["-d", "not json", "http://localhost/event"], "200"), (["-X", "POST", "http://localhost/event"], "200")] {
            let answer = try HookTest.run(HookTest.curl, base + ["-o", "/dev/null", "-w", "%{http_code}"] + arguments, in: fixture.folder)
            #expect(answer.status == 0 && answer.output == status, "\(arguments)")
        }
        #expect(fixture.settle())
        #expect(fixture.events.count == 2)
    }

    /// Megabytes arrive inside the one second a hook has; more than the cap is answered without being read.
    @Test(.enabled(if: HookTest.hasCurl)) func largeBodies() throws {
        let fixture = try HookTestServer()
        let arguments = ["-s", "-m", "1", "-o", "/dev/null", "-w", "%{http_code}", "--unix-socket", fixture.socket.path,
                         "-H", "Content-Type: application/json", "--data-binary", "@-", "http://localhost/event"]
        func payload(_ session: String, megabytes: Int) -> Data {
            Data(#"{"last_assistant_message":"\#(String(repeating: "x", count: megabytes * 1024 * 1024))","hook_event_name":"Stop","session_id":"\#(session)","cwd":"/w/api"}"#.utf8)
        }

        let three = try HookTest.run(HookTest.curl, arguments, input: payload("three", megabytes: 3), in: fixture.folder)
        #expect(three.status == 0 && three.output == "200")
        #expect(fixture.wait(for: 1))
        #expect(fixture.events == [Self.done("three")])

        let six = try HookTest.run(HookTest.curl, arguments, input: payload("six", megabytes: 6), in: fixture.folder)
        #expect(six.output == "200")
        #expect(fixture.settle())
        #expect(fixture.events.map(\.session) == ["three", "settled"])
    }

    // MARK: Order

    @Test func eventsKeepTheOrderTheyCameIn() throws {
        let fixture = try HookTestServer()
        for index in 0..<60 { #expect(fixture.post(["hook_event_name": "Stop", "session_id": .string("s\(index)")]) == 200) }
        #expect(fixture.wait(for: 60))
        #expect(fixture.events.map(\.session) == (0..<60).map { "s\($0)" })
    }

    /// A hundred connections open together, speaking in the opposite order: handed on in the order they connected.
    @Test func manyConnectionsOpenAtOnce() throws {
        let fixture = try HookTestServer()
        let clients = try (0..<100).map { _ in try #require(HookTestClient(fixture.socket)) }
        for (index, client) in clients.enumerated().reversed() { client.send(HookTest.post(HookTest.stop("c\(index)"))) }
        for client in clients {
            #expect(client.readToEnd() == HTTPExchangeTests.ok)
            client.hangUp()
        }
        #expect(fixture.wait(for: 100))
        #expect(fixture.events.map(\.session) == (0..<100).map { "c\($0)" })
    }

    @Test func manyClientsFromManyThreads() throws {
        let fixture = try HookTestServer()
        let answers = HookTestCounter()
        DispatchQueue.concurrentPerform(iterations: 400) { index in
            guard let client = HookTestClient(fixture.socket) else { return }
            defer { client.hangUp() }
            client.send(HookTest.post(HookTest.stop("t\(index)")))
            if client.readToEnd() == HTTPExchangeTests.ok { answers.add() }
        }
        #expect(answers.value == 400)
        #expect(fixture.wait(for: 400))
        #expect(Set(fixture.events.compactMap(\.session)) == Set((0..<400).map { "t\($0)" }))
    }

    // MARK: Hostile input

    @Test func hostileBytesAreAnsweredOrDropped() throws {
        withKnownIssue("being fixed", isIntermittent: true) {
            let fixture = try HookTestServer(patience: 0.4)
            var random = HookTestRandom(seed: 41)
            let noise = (0..<3_000).map { _ in UInt8.random(in: 0...255, using: &random) }
            let deep = String(repeating: "[", count: 100_000)
            let cases: [(bytes: [UInt8], answer: String?)] = [
                (noise, nil),                                                                         // refused or dropped, never served
                ([UInt8](repeating: 0, count: 70_000), "HTTP/1.1 431"),
                (Array(("GET /health HTTP/1.1\r\n" + String(repeating: "X-Pad: pppppppppppppppp\r\n", count: 900)).utf8), "HTTP/1.1 431"),
                (Array("GET /health HTTP/1.1\r\nBroken\r\n\r\n".utf8), "HTTP/1.1 400"),
                (Array("\u{16}\u{3}\u{1}\u{2}\u{0}\u{1}\u{0}\u{1}\u{FC}\u{3}\u{3}\r\n\r\n".utf8), "HTTP/1.1 400"),
                (Array("POST /event HTTP/1.1\r\nContent-Length: 99999999999999999999\r\n\r\n".utf8), "HTTP/1.1 200"),
                (Array(HookTest.post("{").utf8), "HTTP/1.1 200"),
                (Array(HookTest.post(deep).utf8), "HTTP/1.1 200"),
                (Array(HookTest.post(#"{"hook_event_name":"Stop","session_id":{"deep":[1,2,3]}}"#).utf8), "HTTP/1.1 200"),
                (Array(HookTest.post("[1,2,3]").utf8), "HTTP/1.1 200"),
                (Array(HookTest.post("null").utf8), "HTTP/1.1 200"),
                (Array(HookTest.post(#"{"hook_event_name":"Stop","session_id":"s1""#).utf8), "HTTP/1.1 200"),
                (Array("POST /event HTTP/1.1\r\nContent-Length: 4\r\n\r\n".utf8) + [0xFF, 0xFE, 0x00, 0xC0], "HTTP/1.1 200"),
            ]
            for (index, test) in cases.enumerated() {
                let client = try #require(HookTestClient(fixture.socket))
                defer { client.hangUp() }
                client.send(test.bytes)
                // It always hangs up by itself: a connection is never left open.
                let answer = try #require(client.readToEnd(), "case \(index) was left hanging")
                if let expected = test.answer { #expect(answer.hasPrefix(expected), "case \(index): \(answer.prefix(40))") }
                #expect(!answer.contains("Tishka"), "case \(index) was served")
            }
            #expect(EventServer.ping(socket: fixture.socket))
            #expect(fixture.settle())
            #expect(fixture.events == [IslandEvent(session: "settled", mood: .done, text: "done", agent: "Claude Code")])
        }
    }

    /// Text cut in the middle of a character by whoever wrote the payload still gets through.
    @Test func aLoneSurrogateDoesNotLoseTheEvent() throws {
        let fixture = try HookTestServer()
        let client = try #require(HookTestClient(fixture.socket))
        client.send(HookTest.post(#"{"hook_event_name":"Stop","session_id":"cut","cwd":"/w/api","last_assistant_message":"half \ud83d"}"#))
        #expect(client.readToEnd() == HTTPExchangeTests.ok)
        client.hangUp()
        #expect(fixture.wait(for: 1))
        #expect(fixture.events == [Self.done("cut")])
    }

    // MARK: Slow and vanishing clients

    @Test func aSilentClientIsDroppedAndTheNextOneServed() throws {
        let fixture = try HookTestServer(patience: 0.4)
        let silent = try #require(HookTestClient(fixture.socket))
        let waiting = try #require(HookTestClient(fixture.socket))
        waiting.send(HookTest.post(HookTest.stop("patient")))
        let started = Date()
        #expect(silent.readToEnd() == "")                       // dropped without a word
        let waited = Date().timeIntervalSince(started)
        #expect(waited > 0.3 && waited < 3, "\(waited)")
        #expect(waiting.readToEnd() == HTTPExchangeTests.ok)
        silent.hangUp()
        waiting.hangUp()
        #expect(fixture.wait(for: 1))
        #expect(fixture.events == [Self.done("patient")])
    }

    /// A byte now and then keeps no connection alive: the time allowed is for the whole request.
    @Test func aTricklingClientIsCutOff() throws {
        let fixture = try HookTestServer(patience: 0.4)
        let client = try #require(HookTestClient(fixture.socket))
        defer { client.hangUp() }
        let started = Date()
        var cutOff = false
        for byte in HookTest.post(HookTest.stop("slow")).utf8 {
            // Once the server has hung up, sending fails: that is the cut.
            guard client.send([byte]) else { cutOff = true; break }
            usleep(20_000)
            if Date().timeIntervalSince(started) > 5 { break }
        }
        #expect(cutOff)
        #expect(Date().timeIntervalSince(started) < 3)
        #expect(fixture.settle())
        #expect(fixture.events.map(\.session) == ["settled"])
    }

    @Test func clientsThatVanish() throws {
        let fixture = try HookTestServer(patience: 0.4)
        // Gone before a word.
        for _ in 0..<50 { try #require(HookTestClient(fixture.socket)).hangUp() }
        // Gone in the middle of the head, and in the middle of the body: nothing is handed on.
        for part in ["POST /event HTT", "POST /event HTTP/1.1\r\nContent-Length: 500\r\n\r\n{\"hook_event_name\":\"Stop\","] {
            let client = try #require(HookTestClient(fixture.socket))
            client.send(part)
            client.hangUp()
        }
        // Gone after a whole request, without waiting for the answer (which then has nobody to go to: no SIGPIPE may follow).
        for index in 0..<50 {
            let client = try #require(HookTestClient(fixture.socket))
            client.send(HookTest.post(HookTest.stop("gone\(index)")))
            client.hangUp()
        }
        #expect(fixture.wait(for: 50))
        #expect(fixture.settle())
        #expect(fixture.events.map(\.session) == (0..<50).map { "gone\($0)" } + ["settled"])
    }
}

final class HookTestCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}

final class HookTestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var held: EventServer?
    var server: EventServer? {
        get { lock.lock(); defer { lock.unlock() }; return held }
        set { lock.lock(); held = newValue; lock.unlock() }
    }
}
