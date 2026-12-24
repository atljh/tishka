import Foundation

/// Just enough HTTP for curl: one request on one connection, read as its bytes arrive.
/// Pure: bytes in; what to send back and whether to hang up out. No socket, no clock.
///
/// `POST /event` is always answered `200 {}` once its body is complete, whatever the body holds: a hook
/// must never see an error. `GET /health` says who is listening. Anything else is 404.
struct HTTPExchange {
    /// A request line and headers longer than this, the blank line that ends them included, are refused.
    static let headLimit = 16 * 1024
    /// A body longer than this is answered at once and never read.
    static let bodyLimit = 5 * 1024 * 1024

    /// A complete `POST /event`: the body, and the two headers our hook sends with it.
    struct Event: Equatable {
        var body = Data()
        var app: String?
        var term: String?
    }

    /// What the connection has to do after some bytes came in.
    struct Step: Equatable {
        /// Bytes to send now.
        var reply = Data()
        /// The exchange is over: hang up after sending.
        var finished = false
        /// With `finished`: an event body to hand on.
        var event: Event?
    }

    private enum State {
        case head
        case body(Event, remaining: Int)
        case finished
    }

    private var state = State.head
    private var head: [UInt8] = []
    private let health: String

    /// - Parameter health: the JSON body `GET /health` answers with.
    init(health: String) { self.health = health }

    /// Takes the next bytes of the request.
    mutating func receive(_ bytes: [UInt8]) -> Step {
        bytes.withUnsafeBytes { receive($0) }
    }

    mutating func receive(_ bytes: UnsafeRawBufferPointer) -> Step {
        switch state {
        case .finished:
            return Step(finished: true)
        case .body(var event, let remaining):
            // Let go of the stored copy first, so the body grows in place: megabytes must not be copied per read.
            state = .finished
            let taken = min(remaining, bytes.count)
            if taken > 0, let base = bytes.baseAddress { event.body.append(base.assumingMemoryBound(to: UInt8.self), count: taken) }
            guard taken == remaining else {
                state = .body(event, remaining: remaining - taken)
                return Step()
            }
            return Step(reply: Self.response(200, "OK"), finished: true, event: event)
        case .head:
            let searchFrom = max(0, head.count - 3)
            head.append(contentsOf: bytes)
            guard let end = Self.endOfHead(head, from: searchFrom) else {
                return head.count > Self.headLimit ? refuse(431, "Request Header Fields Too Large") : Step()
            }
            guard end + 4 <= Self.headLimit else { return refuse(431, "Request Header Fields Too Large") }
            let rest = Array(head[(end + 4)...])
            let parsed = Self.parse(head[..<end])
            head = []
            guard let request = parsed else { return refuse(400, "Bad Request") }
            return route(request, rest)
        }
    }

    /// The other side closed before the request was complete: nothing to answer, nothing to hand on.
    mutating func end() -> Step {
        state = .finished
        return Step(finished: true)
    }

    // MARK: Routing

    private mutating func refuse(_ status: Int, _ reason: String) -> Step {
        state = .finished
        return Step(reply: Self.response(status, reason), finished: true)
    }

    private mutating func route(_ request: Request, _ rest: [UInt8]) -> Step {
        switch (request.method, request.path) {
        case ("GET", "/health"):
            state = .finished
            return Step(reply: Self.response(200, "OK", body: health), finished: true)
        case ("POST", "/event"):
            // Nothing to read (or more than we take, or a framing we do not speak): the answer is the same, at once.
            guard !request.chunked, let length = request.length, length > 0, length <= Self.bodyLimit else { return refuse(200, "OK") }
            var event = Event(app: request.app, term: request.term)
            event.body.reserveCapacity(length)
            state = .body(event, remaining: length)
            // curl waits up to a second for this before sending a large body, which is all the time its hook has.
            let interim = request.expectsContinue ? Data("HTTP/1.1 100 Continue\r\n\r\n".utf8) : Data()
            var step = receive(rest)
            step.reply = interim + step.reply
            return step
        default:
            return refuse(404, "Not Found")
        }
    }

    static func response(_ status: Int, _ reason: String, body: String = "{}") -> Data {
        Data("HTTP/1.1 \(status) \(reason)\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8)
    }

    // MARK: Parsing

    struct Request: Equatable {
        var method: String
        /// The request target up to its "?".
        var path: String
        /// `Content-Length`. nil: none sent. Larger than any body we take when it does not fit an `Int`.
        var length: Int?
        var chunked = false
        var expectsContinue = false
        var app: String?
        var term: String?
    }

    private static let cr = UInt8(ascii: "\r"), lf = UInt8(ascii: "\n"), space = UInt8(ascii: " "), tab = UInt8(ascii: "\t")

    /// Where the blank line that ends the head starts.
    private static func endOfHead(_ bytes: [UInt8], from start: Int) -> Int? {
        var index = start
        while index + 3 < bytes.count {
            if bytes[index] == cr, bytes[index + 1] == lf, bytes[index + 2] == cr, bytes[index + 3] == lf { return index }
            index += 1
        }
        return nil
    }

    /// The request line and the headers we read. nil for anything that is not a well-formed request.
    static func parse(_ head: ArraySlice<UInt8>) -> Request? {
        var lines: [ArraySlice<UInt8>] = []
        var lineStart = head.startIndex, index = head.startIndex
        while index < head.endIndex {
            if head[index] == cr, index + 1 < head.endIndex, head[index + 1] == lf {
                lines.append(head[lineStart..<index])
                index += 2
                lineStart = index
            } else {
                index += 1
            }
        }
        lines.append(head[lineStart...])

        // "METHOD SP target SP HTTP/1.x", printable ASCII only.
        let first = lines[0].split(separator: space, omittingEmptySubsequences: false)
        guard first.count == 3, lines[0].allSatisfy({ (0x20...0x7E).contains($0) }),
              !first[0].isEmpty, first[0].allSatisfy({ (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0) }),
              first[1].first == UInt8(ascii: "/"),
              first[2].elementsEqual("HTTP/1.1".utf8) || first[2].elementsEqual("HTTP/1.0".utf8) else { return nil }
        let target = first[1].prefix { $0 != UInt8(ascii: "?") }
        var request = Request(method: String(decoding: first[0], as: UTF8.self), path: String(decoding: target, as: UTF8.self))

        for line in lines.dropFirst() {
            // No folded lines, no names with spaces, no control characters: nothing a hook's curl would send.
            guard let colon = line.firstIndex(of: UInt8(ascii: ":")), colon > line.startIndex, line[..<colon].allSatisfy(isToken),
                  line.allSatisfy({ $0 == tab || ($0 >= 0x20 && $0 != 0x7F) }) else { return nil }
            let name = String(decoding: line[..<colon], as: UTF8.self).lowercased()
            var value = line[(colon + 1)...]
            while let byte = value.first, byte == space || byte == tab { value = value.dropFirst() }
            while let byte = value.last, byte == space || byte == tab { value = value.dropLast() }
            let text = String(decoding: value, as: UTF8.self)
            switch name {
            case "content-length":
                guard !value.isEmpty, value.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) else { return nil }
                let length = Int(text) ?? .max
                if let earlier = request.length, earlier != length { return nil }
                request.length = length
            case "transfer-encoding": request.chunked = true
            case "expect": request.expectsContinue = text.lowercased() == "100-continue"
            case AppInfo.appHeader.lowercased(): request.app = text
            case AppInfo.termHeader.lowercased(): request.term = text
            default: break
            }
        }
        return request
    }

    private static func isToken(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"): return true
        default: return "!#$%&'*+-.^_`|~".utf8.contains(byte)
        }
    }
}
