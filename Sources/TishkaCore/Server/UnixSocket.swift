import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// The POSIX calls the hook server and its client share. Every descriptor made here never blocks,
/// is not inherited by child processes, and cannot raise SIGPIPE.
enum UnixSocket {
    #if canImport(Darwin) || canImport(Glibc) || canImport(Musl)

    #if canImport(Glibc)
    private static let stream = Int32(SOCK_STREAM.rawValue)
    #else
    private static let stream = SOCK_STREAM
    #endif

    #if canImport(Darwin)
    private static let sendFlags: Int32 = 0             // SO_NOSIGPIPE on the descriptor instead
    #else
    private static let sendFlags = Int32(MSG_NOSIGNAL)
    #endif

    /// The longest path, in bytes, a socket can be bound to: `sun_path` less its terminator.
    static var pathLimit: Int { MemoryLayout.size(ofValue: sockaddr_un().sun_path) - 1 }

    private static func address(_ path: String) -> sockaddr_un? {
        let bytes = Array(path.utf8)
        guard !bytes.isEmpty, bytes.count <= pathLimit, !bytes.contains(0) else { return nil }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        #if canImport(Darwin)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        #endif
        return address
    }

    /// Non-blocking, close-on-exec, no SIGPIPE.
    static func prepare(_ descriptor: Int32) {
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        #if canImport(Darwin)
        var on: Int32 = 1
        _ = setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
    }

    private static func opened(_ path: String, _ call: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32) -> (descriptor: Int32?, error: Int32) {
        guard var address = address(path) else { return (nil, ENAMETOOLONG) }
        let descriptor = socket(AF_UNIX, stream, 0)
        guard descriptor >= 0 else { return (nil, errno) }
        prepare(descriptor)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { call(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard result == 0 else {
            let error = errno
            close(descriptor)
            return (nil, error)
        }
        return (descriptor, 0)
    }

    /// A connection to whoever listens at `path`. nil at once when nobody does: a local connect never waits.
    static func connected(to path: String) -> Int32? {
        opened(path) { connect($0, $1, $2) }.descriptor
    }

    /// A socket bound to `path`, which must not exist. Not listening yet: nobody can connect before `listen`.
    static func bound(to path: String) -> (descriptor: Int32?, error: Int32) {
        opened(path) { bind($0, $1, $2) }
    }

    /// The next waiting connection of a listening socket, prepared. Without one, the reason: `EAGAIN` when nobody waits.
    static func accepted(from listener: Int32) -> (descriptor: Int32?, error: Int32) {
        while true {
            let descriptor = accept(listener, nil, nil)
            if descriptor >= 0 {
                prepare(descriptor)
                return (descriptor, 0)
            }
            // A connection that died in the queue is not a reason to stop looking at the next one.
            if errno != EINTR && errno != ECONNABORTED { return (nil, errno) }
        }
    }

    /// Waits until `descriptor` can be read (or written), no later than `deadline`.
    private static func isReady(_ descriptor: Int32, toWrite: Bool, until deadline: DispatchTime) -> Bool {
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            let left = deadline.uptimeNanoseconds > now ? deadline.uptimeNanoseconds - now : 0
            var entry = pollfd(fd: descriptor, events: Int16(toWrite ? POLLOUT : POLLIN), revents: 0)
            let ready = poll(&entry, 1, Int32(min(UInt64(Int32.max), (left + 999_999) / 1_000_000)))
            if ready > 0 { return true }                 // readable, writable, closed or broken: the next call tells which
            if ready == 0 { return false }
            if errno != EINTR { return false }
        }
    }

    /// Reads what has arrived, waiting for it until `deadline`.
    /// - Returns: the number of bytes; 0 when no more will come, whether the other side closed or the connection broke (on Linux
    ///   one that was closed with something unread ends that way); nil when nothing came in time.
    static func receive(_ descriptor: Int32, into buffer: UnsafeMutableRawBufferPointer, until deadline: DispatchTime) -> Int? {
        while true {
            let count = recv(descriptor, buffer.baseAddress, buffer.count, 0)
            if count >= 0 { return count }
            if errno == EINTR { continue }
            guard errno == EAGAIN || errno == EWOULDBLOCK else { return 0 }
            guard isReady(descriptor, toWrite: false, until: deadline) else { return nil }
        }
    }

    /// Sends all of `data`, giving up at `deadline`. false when the other side is gone or too slow.
    static func sendAll(_ descriptor: Int32, _ data: Data, until deadline: DispatchTime) -> Bool {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Bool in
            var sent = 0
            while sent < bytes.count {
                let count = send(descriptor, bytes.baseAddress! + sent, bytes.count - sent, sendFlags)
                if count > 0 { sent += count; continue }
                if count < 0, errno == EINTR { continue }
                guard count < 0, errno == EAGAIN || errno == EWOULDBLOCK, isReady(descriptor, toWrite: true, until: deadline) else { return false }
            }
            return true
        }
    }

    #else

    // ponytail: no socket server off POSIX (Windows has AF_UNIX in WinSDK); the Windows shell adds it when it exists.
    static var pathLimit: Int { 0 }
    static func connected(to path: String) -> Int32? { nil }

    #endif
}
