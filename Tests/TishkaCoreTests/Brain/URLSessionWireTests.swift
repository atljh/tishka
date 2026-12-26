// Apple's URLSession only: it is the one the app ships on. The open Foundation's is built, not driven.
#if canImport(Darwin)
import Foundation
import Testing
@testable import TishkaCore

// The real transport with nothing on the network: a `URLProtocol` answers in its place, and a
// `data:` URL is answered by the system itself. No socket is opened.

/// What the stand-in network was asked, and which transfers were ended from our side.
private final class Asked: @unchecked Sendable {
    struct Request {
        var url: URL
        var method: String
        var headers: [String: String]
        var body: Data
    }

    private let lock = NSLock()
    private var all: [Request] = []
    private var ended: Set<String> = []
    private var open: [String: StandIn] = [:]

    func add(_ request: Request, from transfer: StandIn) {
        lock.withLock { all.append(request); open[request.url.lastPathComponent] = transfer }
    }
    func end(_ path: String) { lock.withLock { _ = ended.insert(path) } }
    func request(_ path: String) -> Request? { lock.withLock { all.first { $0.url.lastPathComponent == path } } }
    func transfer(_ path: String) -> StandIn? { lock.withLock { open[path] } }
    func isEnded(_ path: String) -> Bool { lock.withLock { ended.contains(path) } }
    var hosts: Set<String> { lock.withLock { Set(all.compactMap(\.url.host)) } }
}

/// Answers every request of its session. The last part of the address says how.
private final class StandIn: URLProtocol, @unchecked Sendable {
    static let asked = Asked()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(buffer, count: count) }
            stream.close()
        }
        StandIn.asked.add(.init(url: url, method: request.httpMethod ?? "", headers: request.allHTTPHeaderFields ?? [:], body: body),
                          from: self)

        // Typed as a stream of events, as Claude's replies are: the system holds back the first
        // bytes of an answer of no stated type, to guess what it is.
        func answer(_ status: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse {
            HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                            headerFields: headers.merging(["Content-Type": "text/event-stream"]) { given, _ in given })!
        }
        func head(_ status: Int, _ headers: [String: String] = [:]) {
            client.urlProtocol(self, didReceive: answer(status, headers), cacheStoragePolicy: .notAllowed)
        }
        switch url.lastPathComponent {
        case "busy":
            head(429, ["Retry-After-Ms": "20"])
            client.urlProtocol(self, didLoad: Data("slow ".utf8))
            client.urlProtocol(self, didLoad: Data("down".utf8))
            client.urlProtocolDidFinishLoading(self)
        case "empty":
            head(204)
            client.urlProtocolDidFinishLoading(self)
        case "moved":
            let there = URL(string: "http://elsewhere.test/taken")!
            let redirect = answer(307, ["Location": there.absoluteString])
            client.urlProtocol(self, wasRedirectedTo: URLRequest(url: there), redirectResponse: redirect)
            // Followed, the transfer is taken from here and asked again over there. Not followed,
            // the redirect is the answer.
            client.urlProtocol(self, didReceive: redirect, cacheStoragePolicy: .notAllowed)
            client.urlProtocol(self, didLoad: Data("moved".utf8))
            client.urlProtocolDidFinishLoading(self)
        case "dropped", "open", "unread":
            head(200)
            client.urlProtocol(self, didLoad: Data("first".utf8))   // and nothing more, unless the test drops the connection
        case "silent":
            break
        case let number:
            client.urlProtocol(self, didFailWithError: NSError(domain: NSURLErrorDomain, code: Int(number) ?? 0))
        }
    }

    override func stopLoading() {
        StandIn.asked.end(request.url?.lastPathComponent ?? "")
    }

    /// The connection is lost, mid-body.
    func drop() {
        client?.urlProtocol(self, didFailWithError: NSError(domain: NSURLErrorDomain, code: -1005))
    }
}

@Suite struct URLSessionWireTests {
    private static let wire = URLSessionWire(protocols: [StandIn.self])

    /// Its idle timer runs on while a busy machine keeps the test waiting for its turn: over a minute on GitHub's Macs.
    private func send(_ path: String, headers: [String: String] = [:], body: Data? = nil) async throws -> WireResponse {
        try await URLSessionWireTests.wire.send(WireRequest(url: URL(string: "http://stand.in/\(path)")!, headers: headers, body: body, timeout: 600))
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<5000 where !condition() { try? await Task.sleep(nanoseconds: 1_000_000) }
    }

    @Test func theStatusAndTheHeadersComeWithTheFirstBytes() async throws {
        let response = try await send("busy", headers: ["x-api-key": "sk-test", "Content-Type": "application/json"], body: Data(#"{"q":1}"#.utf8))
        #expect(response.status == 429)
        #expect(response.headers["retry-after-ms"] == "20")
        #expect(String(decoding: try await response.data(), as: UTF8.self) == "slow down")

        let asked = try #require(StandIn.asked.request("busy"))
        #expect(asked.method == "POST" && asked.body == Data(#"{"q":1}"#.utf8))
        #expect(asked.headers["x-api-key"] == "sk-test" && asked.headers["Content-Type"] == "application/json")
    }

    @Test func anAnswerWithoutABodyHasItsStatusToo() async throws {
        let response = try await send("empty")
        #expect(response.status == 204)
        #expect(try await response.data().isEmpty)
    }

    @Test func anErrorNumberBecomesItsFailure() async {
        for (number, failure) in [(-1001, WireFailure.timedOut), (-1005, .connectionLost), (-1022, .needsHTTPS),
                                  (-1004, .unreachable), (-1009, .unreachable)] {
            await #expect(throws: failure) { try await send("\(number)") }
        }
    }

    @Test func aConnectionLostMidBodyEndsTheBodyWithIt() async throws {
        let response = try await send("dropped")
        #expect(response.status == 200)
        StandIn.asked.transfer("dropped")?.drop()
        await #expect(throws: WireFailure.connectionLost) { try await response.data() }
    }

    @Test func aRedirectIsNotFollowed() async throws {
        let response = try await send("moved", headers: ["x-api-key": "sk-test"], body: Data("the prompt".utf8))
        #expect(response.status == 307)
        #expect(response.headers["location"] == "http://elsewhere.test/taken")
        _ = try? await response.data()
        // Neither the key nor the prompt went where the server pointed.
        #expect(StandIn.asked.hosts == ["stand.in"])
    }

    @Test func cancellingBeforeAnAnswerEndsTheCallAndTheTransfer() async {
        let call = Task { try await send("silent") }
        await until { StandIn.asked.request("silent") != nil }
        call.cancel()
        await #expect(throws: CancellationError.self) { try await call.value }
        await until { StandIn.asked.isEnded("silent") }
        #expect(StandIn.asked.isEnded("silent"))
    }

    @Test func cancellingMidBodyEndsTheBodyAndTheTransfer() async throws {
        let response = try await send("open")
        let reading = Task { try await response.data() }
        reading.cancel()
        await #expect(throws: CancellationError.self) { try await reading.value }
        await until { StandIn.asked.isEnded("open") }
        #expect(StandIn.asked.isEnded("open"))
    }

    @Test func droppingTheBodyUnreadEndsTheTransfer() async throws {
        #expect(try await send("unread").status == 200)
        await until { StandIn.asked.isEnded("unread") }
        #expect(StandIn.asked.isEnded("unread"))
    }
}

/// Every call comes back, whenever its task is cancelled: a call that does not would leave the
/// chat busy for ever.
@Suite struct URLSessionWireCancellationTests {
    /// Starts `count` sends at once, cancels each after `delay(index)` nanoseconds (nil: before
    /// it runs), and returns what came back. A send that never returns is missing from the list.
    private func outcomes(of count: Int, cancelAfter delay: (@Sendable (Int) -> UInt64)?) async -> [String] {
        let url = URL(string: "data:text/plain;base64,aGVsbG8=")!
        let back = Heard()
        for index in 0..<count {
            let call = Task.detached {
                do {
                    _ = try await URLSessionWire.shared.send(WireRequest(method: "GET", url: url, timeout: 5))
                    back.take("answered")
                } catch {
                    back.take("\(type(of: error))")
                }
            }
            guard let delay else { call.cancel(); continue }
            Task.detached {
                try? await Task.sleep(nanoseconds: delay(index))
                call.cancel()
            }
        }
        for _ in 0..<5000 where back.pieces.count < count { try? await Task.sleep(nanoseconds: 1_000_000) }
        return back.pieces
    }

    @Test func aSendCancelledBeforeItStartsDoesNotWaitForTheTransfer() async throws {
        let wire = URLSessionWire(protocols: [StandIn.self])
        let request = WireRequest(url: URL(string: "http://stand.in/empty")!)
        _ = try await wire.send(request)
        // The session calls back on one serial queue, and that is held here: only `send` itself can
        // answer. An answer left to the end of the transfer was lost whenever that end came before
        // the call was registered: once in thousands of sends, and then the chat was busy for ever.
        let hold = DispatchSemaphore(value: 0)
        try #require(wire.session).delegateQueue.addOperation { hold.wait() }
        let back = Heard()
        let call = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try await wire.send(request) } catch { back.take("\(type(of: error))") }
        }
        for _ in 0..<5000 where back.pieces.isEmpty { try? await Task.sleep(nanoseconds: 1_000_000) }
        #expect(back.pieces == ["CancellationError"])
        hold.signal()
        await call.value
    }

    @Test func aSendCancelledBeforeItStartsComesBackCancelled() async {
        for _ in 0..<20 {
            #expect(await outcomes(of: 200, cancelAfter: nil) == Array(repeating: "CancellationError", count: 200))
        }
    }

    @Test func aSendCancelledWhileItStartsComesBack() async {
        for _ in 0..<20 {
            #expect(await outcomes(of: 200, cancelAfter: { UInt64($0 % 50) * 2_000 }).count == 200)
        }
    }

    @Test func anAnswerThatIsNotHTTPIsNoAnswer() async {
        #expect(await outcomes(of: 1, cancelAfter: { _ in 2_000_000_000 }) == ["WireFailure"])
    }
}
#endif
