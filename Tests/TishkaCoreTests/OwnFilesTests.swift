import Foundation
import Testing
@testable import TishkaCore

/// The log, and the folder it lies in. There is one of each in a process, so each of these has a process of its own.
@Suite struct OwnFilesTests {
    @Test func nothingIsWrittenUntilTheAppOpensTheLog() async {
        await #expect(processExitsWith: .success) {
            let home = try HookTestFolder()
            setenv("TISHKA_HOME", home.url.path, 1)
            Log.info("too early")
            Log.flush()
            #expect(home.names().isEmpty)
            Log.open()
            Log.info("now")
            Log.flush()
            let log = try String(contentsOf: Paths.log, encoding: .utf8)
            #expect(log.contains("now") && !log.contains("too early"))
        }
    }

    @Test func nothingOfAPayloadReachesTheLog() async {
        await #expect(processExitsWith: .success) {
            let home = try HookTestFolder(), secret = "tulip-7431"
            setenv("TISHKA_HOME", home.url.path, 1)
            Log.open()
            Log.info("open")
            let server = EventServer { _ in }
            try server.start()
            for body in [#"{"hook_event_name":"UserPromptSubmit","session_id":"\#(secret)","cwd":"/w/\#(secret)","prompt":"\#(secret)"}"#,
                         #"{"hook_event_name":"Stop","last_assistant_message":"\#(secret)""#, #"{"hook_event_name":"\#(secret)"}"#, secret] {
                _ = SocketClient.request("POST", "/event", body: Data(body.utf8), socket: Paths.socket, timeout: 20)
            }
            #expect(EventServer.ping())   // all of them are through
            server.stop()
            Log.flush()
            let log = try String(contentsOf: Paths.log, encoding: .utf8)
            #expect(log.contains("open") && !log.contains(secret), "\(log)")
        }
    }

    /// Made by hand for the keys (`mkdir ~/.tishka`), it is open to every user of the Mac, and so is what lies in it.
    @Test func hisHomeIsClosedToOthersWhoeverMadeIt() async {
        await #expect(processExitsWith: .success) {
            let home = try HookTestFolder()
            setenv("TISHKA_HOME", home.url.path, 1)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.url.path)
            let server = EventServer { _ in }
            try server.start()
            #expect(HookTestFolder.has(home.url, mode: 0o700))
            server.stop()
        }
    }
}
