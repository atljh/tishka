#if os(Windows)
import Foundation
import WinSDK

/// The same calls in the words of Winsock. Windows has had Unix sockets since 2018 (Windows 10, 1803): a file, no port.
extension UnixSocket {
    /// `sun_path` less its terminator.
    static var pathLimit: Int { MemoryLayout.size(ofValue: sockaddr_un().sun_path) - 1 }

    /// Winsock has to be woken once in a process.
    private static let awake: Bool = {
        var data = WSADATA()
        return WSAStartup(0x0202, &data) == 0
    }()

    typealias Descriptor = SOCKET
    static func hangUp(_ descriptor: SOCKET) { closesocket(descriptor) }

    private static func opened(_ path: String, _ call: (SOCKET, UnsafePointer<sockaddr>, Int32) -> Int32) -> (descriptor: SOCKET?, error: Int32) {
        let bytes = Array(path.replacingOccurrences(of: "/", with: "\\").utf8)
        guard awake, !bytes.isEmpty, bytes.count <= pathLimit, !bytes.contains(0) else { return (nil, Int32(WSAENAMETOOLONG)) }
        var address = sockaddr_un()
        address.sun_family = ADDRESS_FAMILY(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let descriptor = socket(Int32(AF_UNIX), Int32(SOCK_STREAM), 0)
        guard descriptor != INVALID_SOCKET else { return (nil, WSAGetLastError()) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { call(descriptor, $0, Int32(MemoryLayout<sockaddr_un>.size)) }
        }
        guard result == 0 else {
            let error = WSAGetLastError()
            closesocket(descriptor)
            return (nil, error)
        }
        prepare(descriptor)
        return (descriptor, 0)
    }

    /// Never blocks, and no process he starts gets it.
    static func prepare(_ descriptor: SOCKET) {
        var on: u_long = 1
        ioctlsocket(descriptor, Int32(bitPattern: 0x8004_667E), &on)   // FIONBIO
        SetHandleInformation(HANDLE(bitPattern: UInt(descriptor)), DWORD(HANDLE_FLAG_INHERIT), 0)
    }

    static func connected(to path: String) -> SOCKET? { opened(path) { connect($0, $1, $2) }.descriptor }
    static func bound(to path: String) -> (descriptor: SOCKET?, error: Int32) { opened(path) { bind($0, $1, $2) } }

    private static func isReady(_ descriptor: SOCKET, toWrite: Bool, until deadline: DispatchTime) -> Bool {
        let now = DispatchTime.now().uptimeNanoseconds
        let left = deadline.uptimeNanoseconds > now ? deadline.uptimeNanoseconds - now : 0
        var entry = WSAPOLLFD(fd: descriptor, events: SHORT(toWrite ? 0x0010 : 0x0100), revents: 0)   // POLLWRNORM, POLLRDNORM
        return WSAPoll(&entry, 1, Int32(min(UInt64(Int32.max), (left + 999_999) / 1_000_000))) > 0
    }

    static func receive(_ descriptor: SOCKET, into buffer: UnsafeMutableRawBufferPointer, until deadline: DispatchTime) -> Int? {
        while true {
            let count = recv(descriptor, buffer.baseAddress?.assumingMemoryBound(to: CChar.self), Int32(clamping: buffer.count), 0)
            if count >= 0 { return Int(count) }
            guard WSAGetLastError() == WSAEWOULDBLOCK else { return 0 }
            guard isReady(descriptor, toWrite: false, until: deadline) else { return nil }
        }
    }

    static func sendAll(_ descriptor: SOCKET, _ data: Data, until deadline: DispatchTime) -> Bool {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Bool in
            var sent = 0
            while sent < bytes.count {
                let count = send(descriptor, (bytes.baseAddress! + sent).assumingMemoryBound(to: CChar.self), Int32(clamping: bytes.count - sent), 0)
                if count > 0 { sent += Int(count); continue }
                guard count < 0, WSAGetLastError() == WSAEWOULDBLOCK, isReady(descriptor, toWrite: true, until: deadline) else { return false }
            }
            return true
        }
    }

    /// The file at `path` is a socket's. Foundation does not say so on Windows; the tag of its reparse point does.
    static func isSocket(_ path: String) -> Bool {
        var found = WIN32_FIND_DATAW()
        guard let search = path.withCString(encodedAs: UTF16.self, { FindFirstFileW($0, &found) }), search != INVALID_HANDLE_VALUE else { return false }
        FindClose(search)
        return found.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0 && found.dwReserved0 == 0x8000_0023   // IO_REPARSE_TAG_AF_UNIX
    }
}

/// Listens at the socket for `EventServer`, on a thread that sleeps until somebody connects.
final class WindowsEar: @unchecked Sendable {
    /// One connection, as `EventServer.Visit`. Touched on the thread only.
    private final class Visit {
        let connection: SOCKET, news: HANDLE?, deadline: Date
        var exchange: HTTPExchange, event: HTTPExchange.Event?, isOver = false
        init(_ connection: SOCKET, _ news: HANDLE?, _ exchange: HTTPExchange, until deadline: Date) {
            self.connection = connection; self.news = news; self.exchange = exchange; self.deadline = deadline
        }
    }
    // Of <winsock2.h>, where they are made from one another.
    private static let reads = 0x01, accepts = 0x08, closes = 0x20

    private let path: String, patience: TimeInterval, health: String
    private let onEvent: @Sendable (HTTPExchange.Event) -> Void
    private let listener: SOCKET, lock: HANDLE
    private let callers = CreateEventW(nil, true, false, nil), over = CreateEventW(nil, true, false, nil)
    private let ended = DispatchSemaphore(value: 0)
    private var visits: [Visit] = []
    private var thread: DWORD = 0

    init(socket: URL, patience: TimeInterval, health: String, onEvent: @escaping @Sendable (HTTPExchange.Event) -> Void) throws {
        path = socket.path
        self.patience = patience; self.health = health; self.onEvent = onEvent
        // Open to nobody else for as long as he listens: two that start together cannot each take the other's socket for a stale one.
        let held = (path + ".lock").withCString(encodedAs: UTF16.self) {
            CreateFileW($0, DWORD(GENERIC_WRITE), 0, nil, DWORD(OPEN_ALWAYS), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let held, held != INVALID_HANDLE_VALUE else {
            if GetLastError() == ERROR_SHARING_VIOLATION { throw EventServer.Failure.alreadyRunning(path: path) }
            throw EventServer.Failure.system("lock: \(GetLastError())")
        }
        do {
            if path.withCString(encodedAs: UTF16.self, { GetFileAttributesW($0) }) != INVALID_FILE_ATTRIBUTES {
                guard UnixSocket.isSocket(path) else { throw EventServer.Failure.notASocket(path: path) }
                if EventServer.ping(socket: socket) { throw EventServer.Failure.alreadyRunning(path: path) }
                Self.remove(path)
            }
            let bound = UnixSocket.bound(to: path)
            guard let descriptor = bound.descriptor else { throw EventServer.Failure.system("bind: \(bound.error)") }
            guard WSAEventSelect(descriptor, callers, Int32(Self.accepts)) == 0, listen(descriptor, Int32(SOMAXCONN)) == 0 else {
                let error = WSAGetLastError()
                closesocket(descriptor)
                Self.remove(path)
                throw EventServer.Failure.system("listen: \(error)")
            }
            listener = descriptor
            lock = held
        } catch {
            CloseHandle(held)
            CloseHandle(callers)
            CloseHandle(over)
            throw error
        }
        let ear = Thread { self.run() }
        ear.name = "tishka.hook-server"
        ear.start()
    }

    private static func remove(_ path: String) { _ = path.withCString(encodedAs: UTF16.self) { DeleteFileW($0) } }

    /// When this returns nothing more is heard, unless it is called from what was heard.
    func stop(wait: Bool) {
        SetEvent(over)
        if wait, thread != GetCurrentThreadId() {
            ended.wait()
            ended.signal()
        }
    }

    private func run() {
        thread = GetCurrentThreadId()
        while true {
            var news: [HANDLE?] = [over, callers] + visits.filter { !$0.isOver }.map(\.news)
            let first = visits.filter { !$0.isOver }.map(\.deadline).min()
            let patience = first.map { DWORD(max(0, min($0.timeIntervalSinceNow * 1000, 60_000)).rounded(.up)) } ?? INFINITE
            let woken = WSAWaitForMultipleEvents(DWORD(news.count), &news, false, patience, false)
            if woken == WSA_WAIT_FAILED { Log.error("hook server: gave up (\(WSAGetLastError()))") }
            if woken == WSA_WAIT_FAILED || WaitForSingleObject(over, 0) == WAIT_OBJECT_0 { break }
            visits.forEach(serve)
            letIn()   // now, for whoever has gone made room; what they have to say wakes this thread again
            handOn()
        }
        // The file goes first: from here on a new instance finds nothing at all.
        if UnixSocket.isSocket(path) { Self.remove(path) }
        closesocket(listener)
        visits.forEach(hangUp)
        visits = []
        [callers, over, lock].forEach { CloseHandle($0) }
        ended.signal()
    }

    /// Everybody who waits, as long as there is room. Whoever is left over is let in when one of the others goes.
    private func letIn() {
        ResetEvent(callers)
        while visits.count(where: { !$0.isOver }) < EventServer.connectionLimit {
            let connection = accept(listener, nil, nil)
            guard connection != INVALID_SOCKET else {
                if WSAGetLastError() == WSAECONNRESET { continue }
                return
            }
            UnixSocket.prepare(connection)
            let news = CreateEventW(nil, true, false, nil)
            WSAEventSelect(connection, news, Int32(Self.reads | Self.closes))
            visits.append(Visit(connection, news, HTTPExchange(health: health), until: Date(timeIntervalSinceNow: patience)))
        }
    }

    private func serve(_ visit: Visit) {
        guard !visit.isOver else { return }
        ResetEvent(visit.news)
        withUnsafeTemporaryAllocation(byteCount: 64 * 1024, alignment: 1) { bytes in
            while !visit.isOver, let count = UnixSocket.receive(visit.connection, into: bytes, until: .now()) {
                let step = count == 0 ? visit.exchange.end() : visit.exchange.receive(UnsafeRawBufferPointer(rebasing: bytes[..<count]))
                if !step.reply.isEmpty { _ = UnixSocket.sendAll(visit.connection, step.reply, until: .now()) }
                if step.finished {
                    visit.event = step.event
                    hangUp(visit)
                }
            }
        }
        if !visit.isOver, visit.deadline.timeIntervalSinceNow <= 0 { hangUp(visit) }
    }

    private func hangUp(_ visit: Visit) {
        guard !visit.isOver else { return }
        visit.isOver = true
        shutdown(visit.connection, Int32(SD_SEND))   // what was answered still gets there
        closesocket(visit.connection)
        CloseHandle(visit.news)
    }

    /// In the order they connected, as `EventServer.handOn`.
    private func handOn() {
        while let first = visits.first, first.isOver {
            visits.removeFirst()
            if let event = first.event { onEvent(event) }
        }
    }
}
#endif
