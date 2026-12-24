import Foundation
import Testing
@testable import TishkaCore

@Suite struct WireRetryTests {
    private let request = WireRequest(url: URL(string: "https://example.invalid/v1")!)

    /// Records the pauses instead of waiting them out.
    private final class Pauses: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [TimeInterval] = []
        var waited: [TimeInterval] { lock.withLock { all } }
        func sleep(_ seconds: TimeInterval) { lock.withLock { all.append(seconds) } }
    }

    @Test func aBusyServerIsAskedAgainAfterAGrowingPause() async throws {
        let wire = ScriptedWire([.respond(529, "busy"), .respond(503, "busy"), .respond(200, "fine")])
        let pauses = Pauses()
        let response = try await Wire.send(request, over: wire, sleep: { pauses.sleep($0) })
        #expect(response.status == 200)
        #expect(wire.requests.count == 3)
        #expect(pauses.waited == [0.5, 1])
    }

    @Test func givesUpAfterTwoMoreTries() async throws {
        let wire = ScriptedWire([.respond(500, "a"), .respond(500, "b"), .respond(500, "c")])
        let response = try await Wire.send(request, over: wire, sleep: { _ in })
        #expect(response.status == 500)
        #expect(String(decoding: try await response.data(), as: UTF8.self) == "c")
        #expect(wire.requests.count == 3)
    }

    @Test func waitsAsLongAsTheServerAsks() async throws {
        let wire = ScriptedWire([.respond(429, headers: ["retry-after": "3"], "slow down"),
                                 .respond(429, headers: ["retry-after-ms": "250", "retry-after": "9"], "slow down"),
                                 .respond(200, "fine")])
        let pauses = Pauses()
        _ = try await Wire.send(request, over: wire, sleep: { pauses.sleep($0) })
        #expect(pauses.waited == [3, 0.25])
    }

    @Test func doesNotSitThroughALongPause() async throws {
        let wire = ScriptedWire([.respond(429, headers: ["retry-after": "60"], "come back later")])
        let pauses = Pauses()
        let response = try await Wire.send(request, over: wire, sleep: { pauses.sleep($0) })
        #expect(response.status == 429)
        #expect(pauses.waited.isEmpty)
        #expect(wire.requests.count == 1)
    }

    @Test func aDroppedConnectionIsTriedAgain() async throws {
        let wire = ScriptedWire([.fail(WireFailure.connectionLost), .respond(200, "fine")])
        let response = try await Wire.send(request, over: wire, sleep: { _ in })
        #expect(response.status == 200)
        #expect(wire.requests.count == 2)
    }

    @Test func aDroppedConnectionGivesUpInTheEnd() async {
        let wire = ScriptedWire([.fail(WireFailure.connectionLost), .fail(WireFailure.connectionLost), .fail(WireFailure.connectionLost)])
        await #expect(throws: WireFailure.connectionLost) { try await Wire.send(request, over: wire, sleep: { _ in }) }
        #expect(wire.requests.count == 3)
    }

    @Test func otherFailuresAndOtherStatusesAreNotRetried() async throws {
        for failure in [WireFailure.timedOut, .unreachable, .needsHTTPS] {
            let wire = ScriptedWire([.fail(failure)])
            await #expect(throws: failure) { try await Wire.send(request, over: wire, sleep: { _ in }) }
            #expect(wire.requests.count == 1)
        }
        for status in [400, 401, 404] {
            let wire = ScriptedWire([.respond(status, "no")])
            #expect(try await Wire.send(request, over: wire, sleep: { _ in }).status == status)
            #expect(wire.requests.count == 1)
        }
    }

    @Test func aCancelledPauseEndsTheRequest() async {
        let wire = ScriptedWire([.respond(500, "a")])
        await #expect(throws: CancellationError.self) {
            try await Wire.send(request, over: wire, sleep: { _ in throw CancellationError() })
        }
    }
}

@Suite struct WireLinesTests {
    @Test func linesSurviveAnyChunking() throws {
        let text = "event: a\r\ndata: {\"text\":\"привет, мир\"}\n\ndata: last\n"
        for size in [1, 2, 3, 5, 7, 64, 1000] {
            var lines = WireLines()
            var seen: [String] = []
            for chunk in Data(text.utf8).chunks(of: size) { seen += try lines.append(chunk) }
            #expect(seen == ["event: a", "data: {\"text\":\"привет, мир\"}", "", "data: last"], "chunks of \(size)")
        }
    }

    @Test func anUnfinishedLineIsNotALine() throws {
        var lines = WireLines()
        #expect(try lines.append(Data("data: {\"half".utf8)).isEmpty)
        #expect(try lines.append(Data("\":1}\n".utf8)) == ["data: {\"half\":1}"])
    }

    @Test func aLineWithoutEndIsRefused() {
        var lines = WireLines()
        #expect(throws: WireFailure.unreachable) {
            _ = try lines.append(Data(repeating: UInt8(ascii: "x"), count: WireLines.longestLine + 1))
        }
    }

    @Test func picksThePayloadOfDataLines() {
        #expect(Wire.eventData("data: {\"a\":1}") == "{\"a\":1}")
        #expect(Wire.eventData("data:{\"a\":1}") == "{\"a\":1}")
        #expect(Wire.eventData("event: ping") == nil)
        #expect(Wire.eventData(": comment") == nil)
        #expect(Wire.eventData("") == nil)
    }

    @Test func aBodyThatIsTooLargeIsRefused() async {
        let (body, feed) = AsyncThrowingStream<Data, Error>.makeStream()
        feed.yield(Data(count: 600))
        feed.yield(Data(count: 600))
        feed.finish()
        await #expect(throws: WireFailure.unreachable) { _ = try await WireResponse(status: 200, body: body).data(limit: 1000) }
    }

    @Test func aCancelledReaderAlwaysHearsOfTheCancel() async {
        // Its stream ends without a word, or with the transfer's own cancel: whichever is faster.
        for end in [nil, CancellationError()] as [Error?] {
            let (body, feed) = AsyncThrowingStream<Data, Error>.makeStream()
            let reading = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                feed.yield(Data("half".utf8))
                feed.finish(throwing: end)
                return try await WireResponse(status: 200, body: body).data()
            }
            await #expect(throws: CancellationError.self) { try await reading.value }
        }
    }
}
