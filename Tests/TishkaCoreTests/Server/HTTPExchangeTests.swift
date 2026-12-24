import Foundation
import Testing
@testable import TishkaCore

/// The same pseudo-random bytes on every run: a failure must be repeatable.
struct HookTestRandom: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite struct HTTPExchangeTests {
    static let health = #"{"name":"Tishka","version":"0.1.0","pid":1}"#
    static let ok = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
    static let proceed = "HTTP/1.1 100 Continue\r\n\r\n"

    /// What a whole conversation came to.
    struct Outcome: Equatable {
        var reply = ""
        var finished = false
        var event: HTTPExchange.Event?
    }

    /// Feeds the pieces one after another, as separate reads would.
    static func run(_ pieces: [[UInt8]], closing: Bool = false) -> Outcome {
        var exchange = HTTPExchange(health: health)
        var outcome = Outcome()
        func take(_ step: HTTPExchange.Step) {
            outcome.reply += String(decoding: step.reply, as: UTF8.self)
            if step.event != nil {
                #expect(outcome.event == nil, "an exchange hands on one event at most")
                #expect(step.finished)
                outcome.event = step.event
            }
            outcome.finished = outcome.finished || step.finished
        }
        for piece in pieces { take(exchange.receive(piece)) }
        if closing { take(exchange.end()) }
        return outcome
    }

    static func run(_ text: String, closing: Bool = false) -> Outcome { run([Array(text.utf8)], closing: closing) }

    static func post(_ body: String, headers: String = "", path: String = "/event") -> String {
        "POST \(path) HTTP/1.1\r\nHost: localhost\r\nUser-Agent: curl/8.14.1\r\nAccept: */*\r\n\(headers)Content-Length: \(body.utf8.count)\r\n\r\n\(body)"
    }

    static func status(_ outcome: Outcome) -> String { String(outcome.reply.prefix(12)) }

    // MARK: The two requests we know

    @Test func aPostIsAnsweredAndHandedOn() {
        let body = #"{"hook_event_name":"Stop","session_id":"s1"}"#
        let outcome = Self.run(Self.post(body, headers: "Content-Type: application/json\r\nX-Tishka-App: com.apple.Terminal\r\nX-Tishka-Term: Apple_Terminal\r\n"))
        #expect(outcome == Outcome(reply: Self.ok, finished: true, event: .init(body: Data(body.utf8), app: "com.apple.Terminal", term: "Apple_Terminal")))
    }

    @Test func healthSaysWhoListens() {
        let expected = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(Self.health.utf8.count)\r\nConnection: close\r\n\r\n\(Self.health)"
        #expect(Self.run("GET /health HTTP/1.1\r\nHost: localhost\r\n\r\n") == Outcome(reply: expected, finished: true))
        #expect(Self.run("GET /health?verbose=1 HTTP/1.0\r\n\r\n") == Outcome(reply: expected, finished: true))
    }

    /// However the bytes are cut into reads, the outcome is the same.
    @Test func everyWayOfCuttingARequest() {
        let body = "{\"hook_event_name\":\"Stop\",\"session_id\":\"s1\",\"text\":\"a\\r\\n\\r\\nb\"}\r\n\r\n\u{0}tail"
        let whole = Array(Self.post(body, headers: "Expect: 100-continue\r\nx-tishka-app: com.apple.Terminal\r\n").utf8)
        let expected = Outcome(reply: Self.proceed + Self.ok, finished: true, event: .init(body: Data(body.utf8), app: "com.apple.Terminal", term: nil))
        #expect(Self.run([whole]) == expected)
        for cut in 1..<whole.count {
            #expect(Self.run([Array(whole[..<cut]), Array(whole[cut...])]) == expected, "cut at \(cut)")
        }
        #expect(Self.run(whole.map { [$0] }) == expected)
        var random = HookTestRandom(seed: 7)
        for _ in 0..<200 {
            var pieces: [[UInt8]] = [], rest = whole[...]
            while !rest.isEmpty {
                let size = Int.random(in: 1...40, using: &random)
                pieces.append(Array(rest.prefix(size)))
                rest = rest.dropFirst(size)
            }
            #expect(Self.run(pieces) == expected)
        }
    }

    @Test func theInterimAnswerComesBeforeTheBody() {
        let body = String(repeating: "x", count: 3_000)
        let request = Self.post(body, headers: "Expect: 100-continue\r\n")
        let head = Array(request.utf8.dropLast(body.utf8.count))
        var exchange = HTTPExchange(health: Self.health)
        #expect(exchange.receive(head) == HTTPExchange.Step(reply: Data(Self.proceed.utf8)))
        #expect(exchange.receive(Array(body.utf8.prefix(1_000))) == HTTPExchange.Step())
        let last = exchange.receive(Array(body.utf8.dropFirst(1_000)))
        #expect(last == HTTPExchange.Step(reply: Data(Self.ok.utf8), finished: true, event: .init(body: Data(body.utf8))))
        #expect(exchange.receive(Array("more".utf8)) == HTTPExchange.Step(finished: true))

        #expect(Self.run(Self.post("{}", headers: "EXPECT: 100-Continue\r\n")).reply == Self.proceed + Self.ok)
        #expect(Self.run(Self.post("{}", headers: "Expect: something-else\r\n")).reply == Self.ok)
    }

    @Test func headersAreReadWhateverTheirCase() {
        let outcome = Self.run("POST /event HTTP/1.1\r\nCONTENT-LENGTH: 2\r\nX-TISHKA-APP:   com.apple.Terminal \t\r\nx-tishka-term:iTerm.app\r\n\r\n{}")
        #expect(outcome.event == .init(body: Data("{}".utf8), app: "com.apple.Terminal", term: "iTerm.app"))
        #expect(Self.run(Self.post("{}", headers: "X-Tishka-App:\r\nX-Tishka-Term: \r\n")).event == .init(body: Data("{}".utf8), app: "", term: ""))
        #expect(Self.run(Self.post("{}", headers: "X-Tishka-App: one\r\nX-Tishka-App: two\r\n")).event?.app == "two")
        #expect(Self.run(Self.post("{}", path: "/event?from=fire")).event != nil)
    }

    @Test func onlyTheBodyThatWasAnnouncedIsTaken() {
        #expect(Self.run(Self.post("{}") + "GET /health HTTP/1.1\r\n\r\n").event?.body == Data("{}".utf8))
        #expect(Self.run("POST /event HTTP/1.1\r\nContent-Length: 2\r\nContent-Length: 2\r\n\r\n{}").event?.body == Data("{}".utf8))
        #expect(Self.run("POST /event HTTP/1.1\r\nContent-Length: 0002\r\n\r\n{}").event?.body == Data("{}".utf8))
    }

    // MARK: Answered at once

    @Test func aPostWithNothingToReadIsAnsweredAtOnce() {
        for request in ["POST /event HTTP/1.1\r\nHost: localhost\r\n\r\n", "POST /event HTTP/1.1\r\nContent-Length: 0\r\n\r\n",
                        "POST /event HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n2\r\n{}\r\n0\r\n\r\n",
                        "POST /event HTTP/1.1\r\nContent-Length: 2\r\nTransfer-Encoding: chunked\r\n\r\n{}"] {
            #expect(Self.run(request) == Outcome(reply: Self.ok, finished: true), "\(request)")
        }
    }

    @Test func aBodyOverTheCapIsNeverRead() {
        let limit = HTTPExchange.bodyLimit
        #expect(limit == 5 * 1024 * 1024)
        for length in ["\(limit + 1)", "99999999999", "9223372036854775807", "99999999999999999999999999999"] {
            let outcome = Self.run("POST /event HTTP/1.1\r\nExpect: 100-continue\r\nContent-Length: \(length)\r\n\r\n{\"hook_event_name\":\"Stop\"}")
            #expect(outcome == Outcome(reply: Self.ok, finished: true), "\(length)")
        }
        var exchange = HTTPExchange(health: Self.health)
        #expect(exchange.receive(Array("POST /event HTTP/1.1\r\nContent-Length: \(limit)\r\n\r\n".utf8)) == HTTPExchange.Step())
        let chunk = [UInt8](repeating: UInt8(ascii: "x"), count: 1024 * 1024)
        for _ in 0..<4 { #expect(exchange.receive(chunk) == HTTPExchange.Step()) }
        let last = exchange.receive(chunk)
        #expect(last.finished && last.event?.body.count == limit)
    }

    @Test func anythingElseIsNotFound() {
        for line in ["GET / HTTP/1.1", "GET /event HTTP/1.1", "POST /health HTTP/1.1", "PUT /event HTTP/1.1", "DELETE /event HTTP/1.1",
                     "POST /event/ HTTP/1.1", "POST /events HTTP/1.1", "POST /EVENT HTTP/1.1", "GET /stream HTTP/1.1", "POST /focus HTTP/1.1",
                     "OPTIONS /event HTTP/1.1", "HEAD /health HTTP/1.1", "GET /health/ HTTP/1.1", "GET //health HTTP/1.1"] {
            let outcome = Self.run("\(line)\r\nContent-Length: 2\r\n\r\n{}")
            #expect(Self.status(outcome) == "HTTP/1.1 404" && outcome.finished && outcome.event == nil, "\(line)")
        }
    }

    // MARK: Refused

    @Test func whatIsNotARequestIsRefused() {
        for line in ["", " ", "GET", "GET /health", "GET /health HTTP/2", "GET /health HTTP/1.1 extra", "get /health HTTP/1.1", "GET health HTTP/1.1",
                     "GET  /health HTTP/1.1", "GET /health  HTTP/1.1", " GET /health HTTP/1.1", "GET /health HTTP/1.1 ", "GET /hea\tlth HTTP/1.1",
                     "GET /héalth HTTP/1.1", "GET /health\u{0} HTTP/1.1", "G3T /health HTTP/1.1", "GET http://localhost/health HTTP/1.1", "\u{16}\u{3}\u{1}"] {
            let outcome = Self.run("\(line)\r\nHost: localhost\r\n\r\n")
            #expect(Self.status(outcome) == "HTTP/1.1 400" && outcome.finished && outcome.event == nil, "\(line.debugDescription)")
        }
    }

    @Test func brokenHeadersAreRefused() {
        for header in ["NoColon", ": empty name", "Content Length: 2", " folded: line", "\tfolded: line", "Bad\u{0}Name: x", "X: bell\u{7}", "X: del\u{7F}",
                       "Content-Length: two", "Content-Length: -1", "Content-Length: +2", "Content-Length: 2 2", "Content-Length:", "Content-Length: 0x2",
                       "Content-Length: ٢", "Content-Length: 2.0", "Content-Length: 3\r\nContent-Length: 2", "X: lone\rreturn", "Имя: x"] {
            let outcome = Self.run("POST /event HTTP/1.1\r\n\(header)\r\nContent-Length: 2\r\n\r\n{}")
            #expect(Self.status(outcome) == "HTTP/1.1 400" && outcome.finished && outcome.event == nil, "\(header.debugDescription)")
        }
    }

    @Test func aHeadThatNeverEndsIsCutOff() {
        let limit = HTTPExchange.headLimit
        #expect(limit == 16 * 1024)
        let line = "GET /health HTTP/1.1\r\n"
        let padding = { (count: Int) in "X-Pad: " + String(repeating: "p", count: count - 9) + "\r\n" }      // `count` bytes in all

        // Exactly at the limit, the blank line included: fine. One byte over: refused.
        let atLimit = line + padding(limit - line.utf8.count - 2) + "\r\n"
        #expect(atLimit.utf8.count == limit)
        #expect(Self.status(Self.run(atLimit)) == "HTTP/1.1 200")
        #expect(Self.status(Self.run(line + padding(limit - line.utf8.count - 1) + "\r\n")) == "HTTP/1.1 431")

        // No end in sight: refused as soon as the limit is passed, not before.
        var exchange = HTTPExchange(health: Self.health)
        #expect(exchange.receive(Array(line.utf8)) == HTTPExchange.Step())
        #expect(exchange.receive([UInt8](repeating: UInt8(ascii: "a"), count: limit - line.utf8.count)) == HTTPExchange.Step())
        let over = exchange.receive([UInt8(ascii: "a")])
        #expect(over.finished && String(decoding: over.reply, as: UTF8.self).hasPrefix("HTTP/1.1 431"))

        #expect(Self.status(Self.run([[UInt8](repeating: 0, count: 200_000)])) == "HTTP/1.1 431")
        // Line feeds alone never end a head.
        #expect(Self.run("GET /health HTTP/1.1\n\n") == Outcome())
    }

    @Test func aRequestCutShortGivesNothing() {
        let request = Self.post(#"{"hook_event_name":"Stop","session_id":"s1"}"#)
        for cut in 0..<request.utf8.count {
            let outcome = Self.run([Array(request.utf8.prefix(cut))], closing: true)
            #expect(outcome.finished && outcome.event == nil && (outcome.reply.isEmpty || outcome.reply == Self.proceed), "cut at \(cut)")
        }
        var exchange = HTTPExchange(health: Self.health)
        #expect(exchange.end() == HTTPExchange.Step(finished: true))
        #expect(exchange.receive(Array(request.utf8)) == HTTPExchange.Step(finished: true))
    }

    // MARK: Whatever comes

    /// Noise, and real requests with damage: never a crash, never an event whose body is not what was announced.
    @Test func hostileBytesNeverBreakIt() {
        var random = HookTestRandom(seed: 2026)
        let valid = Array(Self.post(#"{"hook_event_name":"Stop","session_id":"s1"}"#, headers: "Expect: 100-continue\r\nX-Tishka-App: com.apple.Terminal\r\n").utf8)
        let spice: [[UInt8]] = [Array("\r\n".utf8), Array("\r\n\r\n".utf8), Array("Content-Length: ".utf8), Array("Content-Length: 5\r\n".utf8), [0], [0xFF, 0xFE],
                                Array("POST /event HTTP/1.1\r\n".utf8), Array(":".utf8), Array("Transfer-Encoding: chunked\r\n".utf8), Array("99999999999999999999".utf8)]
        for round in 0..<3_000 {
            var bytes: [UInt8]
            switch round % 3 {
            case 0:
                bytes = (0..<Int.random(in: 0...600, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) }
            case 1:
                bytes = valid
                for _ in 0..<Int.random(in: 1...6, using: &random) {
                    let at = Int.random(in: 0..<bytes.count, using: &random)
                    switch Int.random(in: 0..<4, using: &random) {
                    case 0: bytes[at] = UInt8.random(in: 0...255, using: &random)
                    case 1: bytes.remove(at: at)
                    case 2: bytes.insert(contentsOf: spice.randomElement(using: &random)!, at: at)
                    default: bytes.removeSubrange(at...)
                    }
                    if bytes.isEmpty { bytes = [UInt8(ascii: "P")] }
                }
            default:
                bytes = (0..<Int.random(in: 1...12, using: &random)).flatMap { _ in spice.randomElement(using: &random)! }
            }
            var pieces: [[UInt8]] = [], rest = bytes[...]
            while !rest.isEmpty {
                let size = Int.random(in: 1...64, using: &random)
                pieces.append(Array(rest.prefix(size)))
                rest = rest.dropFirst(size)
            }
            let outcome = Self.run(pieces, closing: true)
            #expect(outcome.finished)
            if let event = outcome.event {
                #expect(outcome.reply.hasSuffix(Self.ok))
                #expect(event.body.count <= bytes.count && !event.body.isEmpty)
            }
        }
    }

    @Test func theClientReadsOnlyWholeAnswers() {
        #expect(SocketClient.parse(Array(Self.ok.utf8)) == .init(status: 200, body: "{}"))
        #expect(SocketClient.parse(Array("HTTP/1.1 404 Not Found\r\ncontent-length: 2\r\n\r\n{}trailing".utf8)) == .init(status: 404, body: "{}"))
        #expect(SocketClient.parse(Array("HTTP/1.0 200 OK\r\n\r\nto the end".utf8)) == .init(status: 200, body: "to the end"))
        #expect(SocketClient.parse(Array("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\n{}".utf8)) == nil)
        #expect(SocketClient.parse(Array("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n".utf8)) == nil)
        #expect(SocketClient.parse(Array("SSH-2.0-OpenSSH\r\n\r\n".utf8)) == nil)
        #expect(SocketClient.parse(Array("HTTP/1.1 20 OK\r\n\r\n".utf8)) == nil)
        #expect(SocketClient.parse(Array("HTTP/1.1 abc OK\r\n\r\n".utf8)) == nil)
        #expect(SocketClient.parse([]) == nil)
        #expect(SocketClient.parse([0xFF, 0x00, 0x0D, 0x0A, 0x0D, 0x0A]) == nil)
    }
}
