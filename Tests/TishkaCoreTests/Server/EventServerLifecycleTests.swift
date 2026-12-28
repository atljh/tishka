import Foundation
import Testing
@testable import TishkaCore

/// Taking the socket and giving it back: modes, stale files, a second instance, paths that do not fit.
extension EventServerTests {
    @Test func theSocketIsForTheUserAlone() throws {
        let folder = try HookTestFolder()
        let socket = folder.file("made/by/us/hook.sock")
        let server = EventServer(socket: socket) { _ in }
        try server.start()
        #expect(HookTestFolder.has(socket, mode: 0o600))
        #expect(HookTestFolder.has(socket.deletingLastPathComponent(), mode: 0o700))
        #expect(EventServer.ping(socket: socket))
        try server.start()                                       // already listening: nothing happens
        #expect(EventServer.ping(socket: socket))
        server.stop()

        // A folder that was there before is somebody's: its mode is not ours to change.
        let theirs = folder.file("theirs")
        try FileManager.default.createDirectory(at: theirs, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o755])
        let second = EventServer(socket: theirs.appendingPathComponent("hook.sock")) { _ in }
        try second.start()
        #expect(HookTestFolder.has(theirs, mode: 0o755))
        #expect(HookTestFolder.has(theirs.appendingPathComponent("hook.sock"), mode: 0o600))
        second.stop()
    }

    @Test func stoppingRemovesTheSocketAndStartingAgainWorks() throws {
        let fixture = try HookTestServer()
        #expect(fixture.settle("first"))
        fixture.server.stop()
        #expect(!FileManager.default.fileExists(atPath: fixture.socket.path))
        #expect(!EventServer.ping(socket: fixture.socket))
        #expect(fixture.post(["hook_event_name": "Stop", "session_id": "lost"]) == nil)
        fixture.server.stop()                                    // twice is fine

        try fixture.server.start()
        #expect(fixture.settle("second"))
        #expect(fixture.events.map(\.session) == ["first", "second"])
    }

    /// To start afresh somebody throws his folder away while he runs. He listens on a file nobody can find then, until he
    /// is asked to start once more.
    @Test func aFolderThrownAwayIsMadeAgain() throws {
        let folder = try HookTestFolder(), socket = folder.file("home/hook.sock")
        let server = EventServer(socket: socket) { _ in }
        try server.start()
        try FileManager.default.removeItem(at: onWindows ? socket : folder.file("home"))   // Windows keeps the folder: the lock in it is in use
        #expect(!EventServer.ping(socket: socket))
        try server.start()
        #expect(EventServer.ping(socket: socket) && HookTestFolder.has(socket, mode: 0o600))
        // The guard against a second copy is there again as well.
        #expect(throws: EventServer.Failure.alreadyRunning(path: socket.path)) { try EventServer(socket: socket) { _ in }.start() }
        server.stop()
        #expect(folder.names(in: "home").allSatisfy { $0 != "hook.sock" })
    }

    @Test func aSocketLeftBehindIsReplaced() throws {
        let fixture = try HookTestServer(start: false)
        // What a crashed instance leaves: the file, and nobody behind it.
        let stale = try #require(UnixSocket.bound(to: fixture.socket.path).descriptor)
        close(stale)
        #expect(fixture.folder.names().contains(fixture.socket.lastPathComponent))
        #expect(!EventServer.ping(socket: fixture.socket))

        try fixture.server.start()
        #expect(fixture.settle())
        #expect(HookTestFolder.has(fixture.socket, mode: 0o600))
    }

    @Test func aSecondInstanceIsRefused() throws {
        let fixture = try HookTestServer()
        let second = EventServer(socket: fixture.socket) { _ in }
        #expect(throws: EventServer.Failure.alreadyRunning(path: fixture.socket.path)) { try second.start() }
        // The same answer when only the first one's reply says it is alive.
        if !onWindows {   // where nobody can take the lock away
            try FileManager.default.removeItem(atPath: fixture.socket.path + ".lock")
            #expect(throws: EventServer.Failure.alreadyRunning(path: fixture.socket.path)) { try second.start() }
        }
        #expect(fixture.settle("still-here"))

        fixture.server.stop()
        try second.start()
        #expect(EventServer.ping(socket: fixture.socket))
        second.stop()
        #expect(!FileManager.default.fileExists(atPath: fixture.socket.path))
    }

    @Test func whatIsNotOursIsLeftAlone() throws {
        let fixture = try HookTestServer(start: false)
        try Data("precious".utf8).write(to: fixture.socket)
        #expect(throws: EventServer.Failure.notASocket(path: fixture.socket.path)) { try fixture.server.start() }
        #expect(try Data(contentsOf: fixture.socket) == Data("precious".utf8))
        try FileManager.default.removeItem(at: fixture.socket)

        // Someone put another file where our socket was: stopping does not delete it.
        try fixture.server.start()
        try FileManager.default.removeItem(at: fixture.socket)
        try Data("theirs".utf8).write(to: fixture.socket)
        fixture.server.stop()
        #expect(try Data(contentsOf: fixture.socket) == Data("theirs".utf8))
    }

    @Test func aPathTooLongForASocketIsSaidClearly() throws {
        let folder = try HookTestFolder()
        let socket = folder.file(String(repeating: "long/", count: 30) + "hook.sock")
        let server = EventServer(socket: socket) { _ in }
        do {
            try server.start()
            Issue.record("a path of \(socket.path.utf8.count) bytes was accepted")
        } catch let failure as EventServer.Failure {
            #expect(failure == .pathTooLong(path: socket.path, limit: UnixSocket.pathLimit))
            #expect(failure.description.contains(socket.path) && failure.description.contains("TISHKA_HOME"))
        }
        #expect(!FileManager.default.fileExists(atPath: folder.file("long").path))        // nothing was made on the way
        #expect(!EventServer.ping(socket: socket))

        let fits = folder.file(String(repeating: "f", count: UnixSocket.pathLimit - folder.url.path.utf8.count - 1))
        #expect(fits.path.utf8.count == UnixSocket.pathLimit)
        let edge = EventServer(socket: fits) { _ in }
        try edge.start()
        #expect(EventServer.ping(socket: fits))
        edge.stop()
    }

    @Test func pingTellsTishkaFromSilence() throws {
        let folder = try HookTestFolder()
        #expect(!EventServer.ping(socket: folder.file("nothing.sock")))
        try Data().write(to: folder.file("file.sock"))
        #expect(!EventServer.ping(socket: folder.file("file.sock")))

        // Somebody listens and never answers: the answer is "no", after a while.
        let mute = folder.file("mute.sock")
        let listener = try #require(UnixSocket.bound(to: mute.path).descriptor)
        defer { close(listener) }
        #expect(listen(listener, 4) == 0)
        let started = Date()
        #expect(!EventServer.ping(socket: mute))
        let waited = Date().timeIntervalSince(started)
        #expect(waited > 2 && waited < 30, "\(waited)")
    }

    @Test func stoppingFromInsideTheCallback() throws {
        let folder = try HookTestFolder()
        let socket = folder.file("hook.sock")
        let stopped = DispatchSemaphore(value: 0)
        let box = HookTestBox()
        let server = EventServer(socket: socket) { _ in
            box.server?.stop()
            stopped.signal()
        }
        box.server = server
        try server.start()
        _ = SocketClient.request("POST", "/event", body: Data(HookTest.stop("s").utf8), socket: socket)
        #expect(stopped.wait(timeout: .now() + 30) == .success)
        #expect(!FileManager.default.fileExists(atPath: socket.path))
        server.stop()
        #expect(!EventServer.ping(socket: socket))
        box.server = nil
    }

    @Test func aForgottenServerCleansUp() throws {
        let folder = try HookTestFolder()
        let socket = folder.file("hook.sock")
        let silent: HookTestClient
        do {
            var server = EventServer(socket: socket, patience: 60) { _ in }
            try server.start()
            silent = try #require(HookTestClient(socket))
            #expect(EventServer.ping(socket: socket))
            // Its queue holds it too, until it is done with the ping. After that the end of this scope is the server's end.
            for _ in 0..<500 where !isKnownUniquelyReferenced(&server) { usleep(10_000) }
        }
        #expect(!FileManager.default.fileExists(atPath: socket.path))
        #expect(silent.readToEnd() == "")
        silent.hangUp()
        let next = EventServer(socket: socket) { _ in }
        try next.start()
        #expect(EventServer.ping(socket: socket))
        next.stop()
    }

    @Test func everyFailureHasSomethingToSay() {
        let failures: [EventServer.Failure] = [.pathTooLong(path: "/p", limit: 103), .alreadyRunning(path: "/p"), .notASocket(path: "/p"),
                                               .system("bind: Address already in use")]
        for failure in failures {
            #expect(!failure.description.isEmpty && !failure.description.contains("—"))
        }
    }
}
