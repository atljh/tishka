import Foundation
@testable import TishkaCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

#if os(Windows)
import WinSDK
let onWindows = true
func usleep(_ microseconds: UInt32) { Thread.sleep(forTimeInterval: Double(microseconds) / 1_000_000) }
func setenv(_ name: String, _ value: String, _ overwrite: Int32) {
    if overwrite != 0 || ProcessInfo.processInfo.environment[name] == nil { _ = _putenv_s(name, value) }
}
func unsetenv(_ name: String) { _ = _putenv_s(name, "") }
let SHUT_WR = SD_SEND
@discardableResult func close(_ socket: SOCKET) -> Int32 { closesocket(socket) }
func listen(_ socket: SOCKET, _ waiting: Int32) -> Int32 { WinSDK.listen(socket, waiting) }
#else
let onWindows = false
#endif

/// A fresh folder under the system's temporary directory, gone with the value.
/// Its name is short on purpose: a socket's path has to fit about a hundred bytes.
final class HookTestFolder: Sendable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("tk-" + String(UInt32.random(in: 0...UInt32.max), radix: 16), isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func file(_ name: String) -> URL { url.appendingPathComponent(name) }

    /// The names of everything in the folder, or in a folder inside it, sorted.
    func names(in inner: String = "") -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: file(inner).path)) ?? []).sorted()
    }

    /// The permission bits of something inside, as `ls -l` would show them.
    static func mode(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
    }

    /// Whether those are its permission bits. Windows has none: there a file belongs to the user because their folder does.
    static func has(_ url: URL, mode: Int) -> Bool { onWindows || self.mode(url) == mode }

    /// Where a link points, with the slashes this way round.
    static func link(_ url: URL) throws -> String {
        try FileManager.default.destinationOfSymbolicLink(atPath: url.path).replacingOccurrences(of: "\\", with: "/")
    }
}

/// A server on a socket of its own, keeping what it hands on.
/// Waiting is generous throughout: on a busy machine a test may stand still for seconds. A test about clients that are cut off says how soon.
final class HookTestServer: @unchecked Sendable {
    let folder: HookTestFolder
    let socket: URL
    private(set) var server: EventServer!
    private let lock = NSLock()
    private var batches: [[IslandEvent]] = []
    private let arrived = DispatchSemaphore(value: 0)

    init(patience: TimeInterval = 60, start: Bool = true, at name: String = "hook.sock") throws {
        folder = try HookTestFolder()
        socket = folder.file(name)
        server = EventServer(socket: socket, patience: patience) { [weak self] events in self?.take(events) }
        if start { try server.start() }
    }

    deinit { server.stop() }

    private func take(_ events: [IslandEvent]) {
        lock.lock()
        batches.append(events)
        lock.unlock()
        arrived.signal()
    }

    /// Waits for `count` more deliveries.
    func wait(for count: Int, timeout: TimeInterval = 30) -> Bool {
        let deadline = DispatchTime.now() + timeout
        for _ in 0..<count where arrived.wait(timeout: deadline) == .timedOut { return false }
        return true
    }

    /// Everything handed on so far, in order.
    var events: [IslandEvent] {
        lock.lock()
        defer { lock.unlock() }
        return batches.flatMap { $0 }
    }

    /// Posts a payload the way the CLI does. The answer's status, nil when nobody answered.
    @discardableResult func post(_ payload: JSONValue, app: String = "") -> Int? {
        SocketClient.request("POST", "/event", body: Data(payload.serialized().utf8), headers: [(AppInfo.appHeader, app)], socket: socket, timeout: 30)?.status
    }

    /// Posts a `Stop` for `session` and waits until that very event has come out the other end: everything sent before it has been
    /// dealt with by then. Posts again when it was itself too slow for a server with little patience.
    func settle(_ session: String = "settled") -> Bool {
        guard (0..<20).contains(where: { _ in post(["hook_event_name": "Stop", "session_id": .string(session)]) == 200 }) else { return false }
        // Not just the next delivery: one that came earlier may not have been waited for.
        let deadline = DispatchTime.now() + 30
        while !events.contains(where: { $0.session == session }) {
            if arrived.wait(timeout: deadline) == .timedOut { return false }
        }
        return true
    }
}

/// A bare connection to a server, for saying things no HTTP client would.
struct HookTestClient {
    let descriptor: UnixSocket.Descriptor

    /// Connects, trying again for a moment while the server's queue of waiting connections is full.
    init?(_ socket: URL) {
        for _ in 0..<400 {
            if let descriptor = UnixSocket.connected(to: socket.path) {
                self.descriptor = descriptor
                return
            }
            usleep(5_000)
        }
        return nil
    }

    @discardableResult func send(_ bytes: [UInt8]) -> Bool { UnixSocket.sendAll(descriptor, Data(bytes), until: .now() + 30) }
    @discardableResult func send(_ text: String) -> Bool { send(Array(text.utf8)) }

    /// What the server says until it hangs up. nil when it has not hung up in time.
    func readToEnd(timeout: TimeInterval = 30) -> String? {
        var received: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 4096)
        let deadline = DispatchTime.now() + timeout
        while true {
            guard let count = buffer.withUnsafeMutableBytes({ UnixSocket.receive(descriptor, into: $0, until: deadline) }) else { return nil }
            if count == 0 { return String(decoding: received, as: UTF8.self) }
            received.append(contentsOf: buffer[..<count])
        }
    }

    /// Says that nothing more will be sent, and goes on listening.
    func finishSending() { shutdown(descriptor, Int32(SHUT_WR)) }

    func hangUp() { UnixSocket.hangUp(descriptor) }
}

enum HookTest {
    static let curl = "/usr/bin/curl"
    static var hasCurl: Bool { FileManager.default.isExecutableFile(atPath: curl) }

    /// A POST as the hook's curl writes it.
    static func post(_ body: String, headers: String = "") -> String {
        "POST /event HTTP/1.1\r\nHost: localhost\r\nUser-Agent: curl/8.14.1\r\nAccept: */*\r\nContent-Type: application/json\r\n\(headers)Content-Length: \(body.utf8.count)\r\n\r\n\(body)"
    }

    static func stop(_ session: String) -> String { #"{"hook_event_name":"Stop","session_id":"\#(session)","cwd":"/w/api"}"# }

    /// Runs a program to its end, with `input` on its standard input. Its exit status and everything it printed.
    static func run(_ program: String, _ arguments: [String], input: Data = Data(), environment: [String: String]? = nil,
                    in folder: HookTestFolder) throws -> (status: Int32, output: String) {
        let stdin = folder.file("stdin-" + String(UInt32.random(in: 0...UInt32.max), radix: 16))
        try input.write(to: stdin)
        defer { try? FileManager.default.removeItem(at: stdin) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        if let environment { process.environment = environment }
        process.standardInput = try FileHandle(forReadingFrom: stdin)
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let printed = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: printed, as: UTF8.self))
    }
}
