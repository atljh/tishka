import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// Listens on a Unix socket for what Claude Code's hooks post, and hands on island events.
///
/// A payload is parsed, mapped and dropped on the server's own queue; only the events leave it. Nothing on that queue
/// waits for a client. At rest the server costs nothing: one dispatch source on the listening descriptor, no timer, no thread.
public final class EventServer: @unchecked Sendable {
    /// Why the server could not start.
    public enum Failure: Error, Equatable, CustomStringConvertible {
        /// The socket's path does not fit the system's limit (`limit` bytes).
        case pathTooLong(path: String, limit: Int)
        /// Another instance holds the socket.
        case alreadyRunning(path: String)
        /// Something that is not a socket sits at the path; it is left alone.
        case notASocket(path: String)
        /// A system call failed: which one, and the system's reason.
        case system(String)

        public var description: String {
            switch self {
            case .pathTooLong(let path, let limit):
                return tr("The path to the hook socket is too long for the system (\(limit) bytes at most): \(Paths.shown(path)). Point TISHKA_HOME at a folder with a shorter path.",
                          "Путь к сокету для хуков слишком длинный для системы (не больше \(limit) байт): \(Paths.shown(path)). Укажите в TISHKA_HOME папку с путём покороче.")
            case .alreadyRunning(let path):
                return tr("\(AppInfo.name) is already running (he holds \(Paths.shown(path))).", "Тишка уже запущен (он держит \(Paths.shown(path))).")
            case .notASocket(let path):
                return tr("\(Paths.shown(path)) exists and is not a socket. Move it away and start \(AppInfo.name) again.",
                          "\(Paths.shown(path)) уже есть, и это не сокет. Уберите его и запустите Тишку снова.")
            case .system(let reason):
                return tr("Could not open the hook socket (\(reason)).", "Не удалось открыть сокет для хуков (\(reason)).")
            }
        }
    }

    #if os(Windows)
    fileprivate typealias Listening = WindowsEar
    #else
    /// What exists while the server listens.
    fileprivate struct Listening {
        var descriptor: Int32
        var source: DispatchSourceRead
        var lockFile: Int32?
        /// The socket file we made: only that one is ours to delete.
        var device: UInt64, inode: UInt64
    }

    /// One connection, from the moment it is let in until its event is handed on. Touched on the server's queue only.
    fileprivate final class Visit: @unchecked Sendable {
        let connection: Int32
        var exchange: HTTPExchange
        /// Fires when more of the request has come. Most are there whole at once and never need it.
        var source: DispatchSourceRead?
        /// We have hung up.
        var isOver = false
        var event: HTTPExchange.Event?

        init(_ connection: Int32, _ exchange: HTTPExchange) {
            self.connection = connection
            self.exchange = exchange
        }
    }

    /// In the order they connected. Touched on `queue` only.
    private var visits: [Visit] = []
    private let queue = DispatchQueue(label: "tishka.hook-server")
    private static let owner = DispatchSpecificKey<ObjectIdentifier>()
    #endif

    private let socket: URL
    private let onEvents: @Sendable ([IslandEvent]) -> Void
    /// The longest one connection may take, start to end.
    private let patience: TimeInterval
    private let mapper: HookMapper
    private let health: String
    private let lock = NSLock()
    private var listening: Listening?
    /// Connections open at once; more wait in the system's queue. An app may have 256 files open, and needs some for itself.
    #if os(Windows)
    static let connectionLimit = 62   // the system waits for 64 things at a time, and the listener and the end are two of them
    #else
    static let connectionLimit = 64
    #endif

    /// - Parameters:
    ///   - socket: where to listen. Its folder is created (user only) when missing.
    ///   - mapper: remembers what the hooks asked; whoever hears elsewhere that it is settled tells it so.
    ///   - onEvents: called on the server's queue, in the order the hooks connected. Never with an empty list.
    public convenience init(socket: URL = Paths.socket, mapper: HookMapper = HookMapper(), onEvents: @escaping @Sendable ([IslandEvent]) -> Void) {
        self.init(socket: socket, patience: 1.5, mapper: mapper, onEvents: onEvents)
    }

    // The hook's curl gives up after one second, so a client that is still silent after `patience` is not a hook.
    init(socket: URL, patience: TimeInterval, mapper: HookMapper = HookMapper(), onEvents: @escaping @Sendable ([IslandEvent]) -> Void) {
        self.socket = socket
        self.patience = patience
        self.mapper = mapper
        self.onEvents = onEvents
        health = (["name": .string(AppInfo.name), "version": .string(AppInfo.version),
                   "pid": JSONValue(Int(ProcessInfo.processInfo.processIdentifier))] as JSONValue).serialized()
        #if !os(Windows)
        queue.setSpecific(key: Self.owner, value: ObjectIdentifier(self))
        #endif
    }

    deinit { shutDown(wait: false) }

    /// Starts listening. Does nothing when already listening, unless the socket file has been removed since: then nobody
    /// can find him by it any more, and he makes a new one.
    ///
    /// A socket file left by an instance that is gone is replaced, but only after nobody answered on it;
    /// that check can take a few seconds when the other side hangs, so do not call this on a thread that must not wait.
    /// - Throws: `Failure`.
    public func start() throws {
        lock.lock()
        let lost = listening.map { !holds($0) } ?? false
        lock.unlock()
        if lost { shutDown(wait: true) }
        lock.lock()
        defer { lock.unlock() }
        guard listening == nil else { return }
        do {
            listening = try beginListening()
        } catch {
            // The name of the case, not its text: a path has no place in the log.
            Log.error("hook server: not started (\(Mirror(reflecting: error).children.first?.label ?? "unknown"))")
            throw error
        }
    }

    /// Stops listening and removes the socket file. When this returns, `onEvents` is not called any more
    /// (unless it is `onEvents` itself that calls it). Does nothing when not listening.
    public func stop() { shutDown(wait: true) }

    /// Whether an instance answers at `socket`. Returns at once when nobody listens there, and within three seconds otherwise.
    public static func ping(socket: URL = Paths.socket) -> Bool {
        guard let reply = SocketClient.request("GET", "/health", socket: socket), reply.status == 200 else { return false }
        return (try? JSONValue.parse(reply.body))?["name"]?.string == AppInfo.name
    }

    /// The file at `socket` is still the one made for it.
    private func holds(_ listening: Listening) -> Bool {
        #if os(Windows)
        return UnixSocket.isSocket(socket.path)   // nobody else can have made it: `listening` holds the lock
        #else
        var info = stat()
        return lstat(socket.path, &info) == 0 && UInt64(truncatingIfNeeded: info.st_dev) == listening.device
            && UInt64(truncatingIfNeeded: info.st_ino) == listening.inode
        #endif
    }

    private func shutDown(wait: Bool) {
        lock.lock()
        let old = listening
        listening = nil
        lock.unlock()
        guard let old else { return }
        #if os(Windows)
        old.stop(wait: wait)
        #else
        // The file goes before the descriptor: from here on a new instance finds either us answering or nothing at all.
        if holds(old) { unlink(socket.path) }
        old.source.cancel()
        if wait, DispatchQueue.getSpecific(key: Self.owner) != ObjectIdentifier(self) { queue.sync(execute: dropVisits) } else { dropVisits() }
        if let lockFile = old.lockFile { close(lockFile) }
        #endif
    }
}

private extension EventServer {
    /// The events of one hook, if it said anything of interest.
    func handOn(_ event: HTTPExchange.Event) {
        guard let payload = try? JSONValue.parse(event.body) else { return }
        let events = mapper.events(for: payload, app: event.app, term: event.term)
        if !events.isEmpty { onEvents(events) }
    }

    #if os(Windows)
    func beginListening() throws -> Listening {
        let path = socket.path
        guard path.utf8.count <= UnixSocket.pathLimit else { throw Failure.pathTooLong(path: path, limit: UnixSocket.pathLimit) }
        // The folder takes its rights from the one it is made in, and in the user's own that is the user alone.
        do { try FileManager.default.createDirectory(at: socket.deletingLastPathComponent(), withIntermediateDirectories: true) } catch {
            throw Failure.system(error.localizedDescription)
        }
        return try WindowsEar(socket: socket, patience: patience, health: health) { [weak self] in self?.handOn($0) }
    }
    #else
    func beginListening() throws -> Listening {
        let path = socket.path
        guard path.utf8.count <= UnixSocket.pathLimit else { throw Failure.pathTooLong(path: path, limit: UnixSocket.pathLimit) }
        try makeFolder()
        let lockFile = try takeLock(path + ".lock")
        do {
            try removeStale(path)
            let bound = UnixSocket.bound(to: path)
            guard let descriptor = bound.descriptor else { throw Failure.system("bind: \(String(cString: strerror(bound.error)))") }
            // Nobody can connect before `listen`, so the file is never reachable with the modes `bind` gave it.
            var info = stat()
            guard chmod(path, 0o600) == 0, lstat(path, &info) == 0, listen(descriptor, SOMAXCONN) == 0 else {
                let reason = String(cString: strerror(errno))
                close(descriptor)
                unlink(path)
                throw Failure.system("listen: \(reason)")
            }
            let source = watch(descriptor) { $0.acceptWaiting(descriptor) }
            return Listening(descriptor: descriptor, source: source, lockFile: lockFile,
                             device: UInt64(truncatingIfNeeded: info.st_dev), inode: UInt64(truncatingIfNeeded: info.st_ino))
        } catch {
            if let lockFile { close(lockFile) }
            throw error
        }
    }

    /// The folder is made for the user alone. One that exists is left as it is, unless it is Tishka's own home.
    func makeFolder() throws {
        let folder = socket.deletingLastPathComponent()
        let existed = FileManager.default.fileExists(atPath: folder.path)
        if !existed {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } catch {
                throw Failure.system(error.localizedDescription)
            }
        }
        if !existed || folder.standardizedFileURL.path == Paths.home.standardizedFileURL.path { chmod(folder.path, 0o700) }
    }

    /// Held for as long as we listen, so that two instances starting together cannot each take the other's socket for a stale one.
    /// nil where files cannot be locked: the check that nobody answers still protects an instance that is alive.
    func takeLock(_ path: String) throws -> Int32? {
        let descriptor = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return nil }
        if flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return descriptor }
        let held = errno == EWOULDBLOCK
        close(descriptor)
        if held { throw Failure.alreadyRunning(path: socket.path) }
        return nil
    }

    func removeStale(_ path: String) throws {
        guard let type = try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType else { return }
        guard type == .typeSocket else { throw Failure.notASocket(path: path) }
        if Self.ping(socket: socket) { throw Failure.alreadyRunning(path: path) }
        unlink(path)
    }

    func isListening(on descriptor: Int32) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return listening?.descriptor == descriptor
    }

    /// Calls `handler` on the queue whenever `descriptor` has something to read. Cancelling the source closes the descriptor.
    func watch(_ descriptor: Int32, _ handler: @escaping (EventServer) -> Void) -> DispatchSourceRead {
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self] in
            if let self { handler(self) }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }

    /// Lets in everybody who waits. The hook's curl has one second for all it does, so nobody is made to wait for another.
    func acceptWaiting(_ listener: Int32) {
        while isListening(on: listener) {
            guard visits.count(where: { !$0.isOver }) < Self.connectionLimit else { return lookAway() }
            let next = UnixSocket.accepted(from: listener)
            guard let connection = next.descriptor else {
                if next.error == EMFILE || next.error == ENFILE { lookAway() }
                return
            }
            let visit = Visit(connection, HTTPExchange(health: health))
            visits.append(visit)
            serve(visit)
            guard !visit.isOver else { continue }
            visit.source = watch(connection) { [weak visit] server in
                if let visit { server.serve(visit) }
            }
            // The time allowed is for the whole request, in however many pieces it comes.
            queue.asyncAfter(deadline: .now() + patience) { [weak self, weak visit] in
                guard let self, let visit else { return }
                hangUp(visit)
                handOn()
            }
        }
    }

    /// There is no room, or no descriptor, for a connection that waits, and it keeps the listener readable:
    /// stop watching for a moment instead of spinning.
    func lookAway() {
        lock.lock()
        let source = listening?.source
        lock.unlock()
        guard let source else { return }
        source.suspend()
        queue.asyncAfter(deadline: .now() + 0.1) { source.resume() }
    }

    /// Takes what has come of a request. Answers and hangs up as soon as it is whole.
    func serve(_ visit: Visit) {
        withUnsafeTemporaryAllocation(byteCount: 64 * 1024, alignment: 1) { bytes in
            while !visit.isOver, let count = UnixSocket.receive(visit.connection, into: bytes, until: .now()) {
                let step = count == 0 ? visit.exchange.end() : visit.exchange.receive(UnsafeRawBufferPointer(rebasing: bytes[..<count]))
                // Our answers are so short that the system takes them at once. When it does not, the hook has left; its event still gets through.
                if !step.reply.isEmpty { _ = UnixSocket.sendAll(visit.connection, step.reply, until: .now()) }
                if step.finished {
                    visit.event = step.event
                    hangUp(visit)
                }
            }
        }
        handOn()
    }

    func hangUp(_ visit: Visit) {
        guard !visit.isOver else { return }
        visit.isOver = true
        if let source = visit.source { source.cancel() } else { close(visit.connection) }
    }

    /// Events leave in the order their hooks connected: one still being sent holds back those behind it, for `patience` at most.
    func handOn() {
        while let first = visits.first, first.isOver {
            visits.removeFirst()
            if let event = first.event { handOn(event) }
        }
    }

    func dropVisits() {
        visits.forEach(hangUp)
        visits = []
    }
    #endif
}
