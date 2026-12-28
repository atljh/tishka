import AppKit
import Testing
import TishkaCore
@testable import TishkaKit

/// The app, put together as it puts itself together, and not started: nothing on the screen, no key taken, no sound.
@MainActor @Suite(.serialized) final class WiringTests {
    private let folder: URL
    private let settings = SettingsStore(file: nil)
    private let keys = HotKeysTests.FakeSystem()
    private let panel = StandInPanel()
    private let app: Tishka
    /// He lives as long as his process, and his parts count on that.
    private static var all: [Tishka] = []

    init() throws {
        _ = AmbientSandbox.home
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("tk-\(UInt32.random(in: 0 ... .max))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        settings.update { $0.hidden = true; $0.sounds = false }
        app = Tishka(settings: settings, stateFile: folder.appendingPathComponent("state.json"), hotKeys: HotKeys(system: keys.system), panel: panel)
        Self.all.append(app)
        app.connect()
        app.island.effects.chime = { _ in }
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func wait(_ what: String, until done: () -> Bool) async {
        for _ in 0..<2_000 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(done(), "\(what)")
    }

    // MARK: A question of his hands

    /// "Stop port N", with a process of the test's own behind it: the one question that hurts nobody.
    /// - Returns: whether that process is still there once his hands are done.
    private func whenAsked(_ answer: () async -> Void) async throws -> Bool {
        let port = Int.random(in: 20_000...48_000), listener = Process()   // below those the system hands out by itself
        listener.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
        listener.arguments = ["-l", "127.0.0.1", "\(port)"]
        // Should it ever outlive the tests, `swift test` would wait for the end of what it can write to.
        (listener.standardOutput, listener.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
        try listener.run()
        defer { listener.terminate() }
        let mac = MacCommands(input: EventSink().input())   // looked at, not called up: it takes one call and goes
        for _ in 0..<200 { if try await !mac.listeners(on: port).isEmpty { break } }
        var reply: HandsReply?, over = false
        let asking = Task { reply = await app.hands.instant("stop port \(port)"); over = true }
        defer { asking.cancel() }
        var asks: Bool { if case .confirm(_, _, answered: false)? = app.island.snapshot.question?.kind { true } else { false } }
        await wait("he asks first") { asks || over }
        #expect(asks, "no question: \(reply?.text ?? "-")")
        await answer()
        await wait("the answer reaches his hands") { over }
        return listener.isRunning
    }

    @Test(arguments: [true, false]) func whatIsAnsweredOnTheCardIsDone(_ allowed: Bool) async throws {
        let alive = try await whenAsked {
            await wait("the card takes an Allow") { !keys.keys.isEmpty }
            app.island.handle(.answer(allowed))
        }
        #expect(alive == !allowed)
    }

    @Test(arguments: [HotKey.allow, .cancel]) func whatIsAnsweredOnTheKeyboardIsDone(_ key: HotKey) async throws {
        let alive = try await whenAsked {
            await wait("the keys are held") { keys.keys == [.allow, .allowKeypad, .cancel] }
            if let id = keys.id(of: key) { HotKeys.fire(id) }
        }
        #expect(alive == (key == .cancel) && keys.keys.isEmpty)
    }

    /// Esc alone, or with the Option key that is held down to dictate: the app in front gets neither.
    @Test(arguments: HotKey.dropDictation) func escIsTakenForAsLongAsADictationCanBeDropped(_ key: HotKey) {
        app.voice.flow.effects.problem = { _ in nil }
        app.voice.flow.effects.openMic = { nil }
        app.voice.flow.effects.closeMic = {}
        app.voice.flow.effects.watchKeys = { _ in }
        settings.update { $0.dictation = true }
        for time in [100, 100.2] {
            app.voice.flow.keyDown(app: nil, at: time)
            app.voice.flow.keyUp(at: time + 0.1)
        }
        #expect(keys.keys == Set(HotKey.dropDictation))
        #expect(app.island.snapshot.dictation?.stays == true)
        if let id = keys.id(of: key) { HotKeys.fire(id) }
        #expect(keys.keys.isEmpty)
        #expect(app.island.snapshot.dictation == nil)
    }

    @Test func stopStopsHisHands() async throws {
        let alive = try await whenAsked { app.island.handle(.stopWork) }
        #expect(alive)
    }

    // MARK: The chat

    @Test func oneKeyBringsTheChatAndPutsItAway() async {
        app.toggleChat()
        #expect(app.island.snapshot.chat?.typing == true && !settings.value.hidden)
        await wait("the field has the keyboard") { panel.isKeyWindow }
        app.toggleChat()
        #expect(app.island.snapshot.chat == nil)
    }

    @Test func theKeyForTheChatIsTheChosenOne() {
        defer { NativeInput.chatKey = .chat }
        app.takeChatKey()
        #expect(keys.keys == [.chat] && app.window.hints.chat == .chat)
        settings.update { $0.chatKey = "command" }
        #expect(keys.keys == [.chatCommand] && app.window.hints.chat == .chatCommand && NativeInput.chatKey == .chatCommand)
        keys.used = [.chatCommand]
        app.takeChatKey()
        #expect(keys.keys.isEmpty && app.window.hints.chat == .chatToo)
    }

    /// ⌘D has him listen for as long as the chat is there, and he does again when it is opened again. ⇧⌘Space is nobody else's.
    @Test func theChatRemembersThatHeListened() {
        app.voice.flow.effects.problem = { _ in nil }
        app.voice.flow.effects.openMic = { nil }
        app.voice.flow.effects.closeMic = {}
        app.window.hints.handsFree = true
        app.toggleChat()
        #expect(!app.voice.handsFree)
        app.island.handle(.switchVoice)
        #expect(app.voice.handsFree)
        app.island.handle(.closeChat)
        #expect(!app.voice.handsFree && settings.value.chatListens)
        app.island.openChat(typing: true)
        #expect(app.voice.handsFree)
        app.island.handle(.switchVoice)
        app.island.handle(.closeChat)
        #expect(!app.voice.handsFree && !settings.value.chatListens)
        app.toggleHandsFree()
        app.island.openChat(typing: true)
        app.island.handle(.closeChat)
        #expect(app.voice.handsFree && !settings.value.chatListens)
        app.toggleHandsFree()
        // Off and on again with the other key: it is no longer the chat's.
        app.island.openChat(typing: true)
        app.island.handle(.switchVoice)
        app.toggleHandsFree()
        app.toggleHandsFree()
        app.island.handle(.closeChat)
        #expect(app.voice.handsFree)
        app.toggleHandsFree()
        // The Mac was locked meanwhile: he has stopped, and the choice stands.
        app.island.openChat(typing: true)
        #expect(app.voice.handsFree)
        app.voice.flow.leave()
        app.island.handle(.closeChat)
        #expect(!app.voice.handsFree && settings.value.chatListens)
    }

    // MARK: The clock, the settings, the end

    @Test func whatIsDueComesByItself() async {
        app.island.reveal(for: 0.2)
        #expect(app.island.snapshot.revealed)
        await wait("the alarm rings") { !app.island.snapshot.revealed }
    }

    /// Timers do not count the time asleep. In a process of its own: every suite here would hear that the Mac woke up.
    @Test func whatIsOverdueComesOnWaking() async {
        await #expect(processExitsWith: .success) { try await WiringTests().wakes() }
    }

    private func wakes() async throws {
        app.island.effects.schedule = { _ in }
        app.island.reveal(for: 0.2)
        try await Task.sleep(for: .milliseconds(400))
        #expect(app.island.snapshot.revealed)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        await wait("he looks at the clock") { !app.island.snapshot.revealed }
    }

    @Test func theMacStaysAwakeWhileASessionWorks() async {
        app.island.post(IslandEvent(session: "s", mood: .working, project: "api", newTurn: true))
        await wait("held awake") { app.keepAwake.isHolding }
        app.island.post(IslandEvent(session: "s", mood: .done, project: "api"))
        await wait("let go") { !app.keepAwake.isHolding }
    }

    @Test func theSettingsReachTheIsland() {
        settings.update { $0.sounds = true; $0.sessions = false }
        #expect(app.island.sounds && !app.island.showSessions)
    }

    @Test func theLastWordIsKeptWhenHeQuits() {
        app.island.post(IslandEvent(session: "s", mood: .working, project: "api", newTurn: true))   // written at once
        app.island.post(IslandEvent(session: "s", mood: .done, project: "api"))                     // due two seconds later
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        #expect(Island(stateFile: folder.appendingPathComponent("state.json")).recentActivity().map(\.state) == ["done"])
    }

    /// A path has the user's name in it, and the log is what goes along with a report.
    @Test func noPathGetsIntoTheLog() async {
        await #expect(processExitsWith: .success) { try await WiringTests().disconnects() }
    }

    private func disconnects() async throws {
        setenv("TISHKA_HOME", folder.path, 1)
        setenv("CLAUDE_CONFIG_DIR", folder.path, 1)
        try Data("{ nope".utf8).write(to: folder.appendingPathComponent("settings.json"))
        Log.open()
        app.perform(.disconnectHooks)
        await wait("he says how it went") { app.island.snapshot.chat?.notice != nil }
        Log.flush()
        let log = try String(contentsOf: Paths.log, encoding: .utf8)
        #expect(log.contains("hooks:") && !log.contains(folder.lastPathComponent), "\(log)")
    }
}
