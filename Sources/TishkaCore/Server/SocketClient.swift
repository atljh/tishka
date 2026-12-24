import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// One HTTP request over the hook socket: what `tishka fire`, `demo` and `status` speak, and `EventServer.ping`.
enum SocketClient {
    struct Reply: Equatable {
        var status: Int
        var body: String
    }

    /// Sends one request and reads the whole answer.
    /// - Parameter headers: extra headers; one whose value is empty or could not be a header value is left out.
    /// - Returns: nil when nobody listens at `socket`, when the answer is not HTTP, or when it did not come within `timeout`.
    static func request(_ method: String, _ path: String, body: Data? = nil, headers: [(name: String, value: String)] = [],
                        socket: URL = Paths.socket, timeout: TimeInterval = 1) -> Reply? {
        #if canImport(Darwin) || canImport(Glibc) || canImport(Musl)
        guard let descriptor = UnixSocket.connected(to: socket.path) else { return nil }
        defer { close(descriptor) }
        let deadline = DispatchTime.now() + timeout

        var head = "\(method) \(path) HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n"
        for header in headers where !header.value.isEmpty && header.value.utf8.allSatisfy({ $0 >= 0x20 && $0 != 0x7F }) {
            head += "\(header.name): \(header.value)\r\n"
        }
        if let body { head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n" }
        // An answer can come before everything is sent (a body the server will not take), so a failed send is not the end.
        _ = UnixSocket.sendAll(descriptor, Data((head + "\r\n").utf8) + (body ?? Data()), until: deadline)

        var received: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 4096)
        while received.count < 64 * 1024 {
            guard let count = buffer.withUnsafeMutableBytes({ UnixSocket.receive(descriptor, into: $0, until: deadline) }), count > 0 else { break }
            received.append(contentsOf: buffer[..<count])
        }
        return parse(received)
        #else
        return nil
        #endif
    }

    /// The status and the body of a complete HTTP answer. nil for anything else, a cut-off body included.
    static func parse(_ bytes: [UInt8]) -> Reply? {
        let text = String(decoding: bytes, as: UTF8.self)
        guard let blank = text.range(of: "\r\n\r\n") else { return nil }
        let lines = text[..<blank.lowerBound].components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ", maxSplits: 2)
        guard first.count >= 2, first[0].hasPrefix("HTTP/1."), first[1].utf8.count == 3, let status = Int(first[1]) else { return nil }
        var body = String(text[blank.upperBound...])
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].lowercased() == "content-length", let length = Int(parts[1].trimmingCharacters(in: .whitespaces)) else { continue }
            guard length >= 0, body.utf8.count >= length else { return nil }
            body = String(decoding: body.utf8.prefix(length), as: UTF8.self)
        }
        return Reply(status: status, body: body)
    }
}
