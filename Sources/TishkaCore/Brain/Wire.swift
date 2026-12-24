import Foundation

// The little HTTP the model clients need. A request goes out, the status and headers come back,
// then the body as it arrives. `WireTransport` is a protocol so tests script the answers: no test
// opens a socket.

struct WireRequest: Sendable, Equatable {
    var method = "POST"
    var url: URL
    var headers: [String: String] = [:]
    var body: Data?
    /// Give up when nothing arrives for this long.
    var timeout: TimeInterval = 60
}

struct WireResponse: Sendable {
    var status: Int
    /// Names in lower case.
    var headers: [String: String] = [:]
    /// The body as it arrives. Dropping it unread cancels the transfer.
    var body: AsyncThrowingStream<Data, Error>

    /// The whole body. Everything read here is a reply or an error message: anything larger is not ours.
    /// A cancelled reader gets `CancellationError`, never half a body.
    func data(limit: Int = 8 << 20) async throws -> Data {
        var data = Data()
        for try await chunk in body {
            data.append(chunk)
            guard data.count <= limit else { throw WireFailure.unreachable }
        }
        // For a cancelled task the stream ends without a word, or with the transfer's own cancel: whichever is faster.
        try Task.checkCancellation()
        return data
    }
}

/// Why no answer came. A cancelled request throws `CancellationError`, as everywhere.
enum WireFailure: Error, Equatable {
    case timedOut
    /// The connection dropped. Worth another try while nothing has been received.
    case connectionLost
    /// The system refused plain http to a public host (App Transport Security).
    case needsHTTPS
    case unreachable
}

protocol WireTransport: Sendable {
    /// Sends the request and returns as soon as the status is known.
    func send(_ request: WireRequest) async throws -> WireResponse
}

enum Wire {
    typealias Sleep = @Sendable (TimeInterval) async throws -> Void

    static let retries = 2
    /// A server that asks for a longer pause than this gets no silent wait: the user hears "try again" instead.
    static let longestWait: TimeInterval = 8
    static let sleep: Sleep = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }

    /// Sends with a small retry: a busy or failing server (429, 5xx) and a dropped connection get
    /// two more tries, after the pause the server asks for or a short growing one. Once a body is
    /// being read nothing is retried.
    static func send(_ request: WireRequest, over transport: any WireTransport, sleep: Sleep = Wire.sleep) async throws -> WireResponse {
        var attempt = 0
        while true {
            let pause: TimeInterval
            do {
                let response = try await transport.send(request)
                guard attempt < retries, response.status == 429 || response.status >= 500,
                      let wait = wait(asked: response.headers, attempt: attempt) else { return response }
                pause = wait
            } catch WireFailure.connectionLost where attempt < retries {
                pause = backoff(attempt)
            }
            attempt += 1
            try await sleep(pause)
        }
    }

    /// The pause before the next try; nil when the server asks for more than is worth waiting.
    static func wait(asked headers: [String: String], attempt: Int) -> TimeInterval? {
        let asked = headers["retry-after-ms"].flatMap { Double($0) }.map { $0 / 1000 } ?? headers["retry-after"].flatMap { Double($0) }
        guard let asked, asked >= 0 else { return backoff(attempt) }
        return asked <= longestWait ? asked : nil
    }

    private static func backoff(_ attempt: Int) -> TimeInterval { 0.5 * pow(2, Double(attempt)) }

    /// The payload of a `data:` line of a server-sent event stream; nil for every other line
    /// (event names, comments, the blank line between events).
    static func eventData(_ line: String) -> Substring? {
        guard line.hasPrefix("data:") else { return nil }
        let rest = line.dropFirst(5)
        return rest.first == " " ? rest.dropFirst() : rest
    }
}

/// Cuts a byte stream into lines, wherever the chunks happen to break.
struct WireLines {
    private var pending = Data()

    /// A line still open is larger than any event: the stream is not what it claims to be.
    static let longestLine = 4 << 20

    /// The lines completed by `chunk`, without their line ends.
    mutating func append(_ chunk: Data) throws -> [String] {
        pending.append(chunk)
        var lines: [String] = []
        var start = pending.startIndex
        while let newline = pending[start...].firstIndex(of: 0x0A) {
            var line = pending[start..<newline]
            if line.last == 0x0D { line = line.dropLast() }
            lines.append(String(decoding: line, as: UTF8.self))
            start = pending.index(after: newline)
        }
        pending = Data(pending[start...])
        guard pending.count <= WireLines.longestLine else { throw WireFailure.unreachable }
        return lines
    }
}
