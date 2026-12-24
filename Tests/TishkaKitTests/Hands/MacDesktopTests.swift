import AppKit
import ApplicationServices
import Foundation
import Testing
@testable import TishkaCore
@testable import TishkaKit

/// A small window of the test process, far off every screen: the only thing whose accessibility
/// tree these tests read. Nothing of it is ever visible.
@MainActor enum Offscreen {
    /// Well past the lower left corner of every display there is, however they are arranged.
    static let frame: CGRect = {
        let displays = NSScreen.screens.map(\.frame).reduce(CGRect.zero) { $0.union($1) }
        return CGRect(x: displays.minX - 4000, y: displays.minY - 4000, width: 320, height: 220)
    }()

    static let window: NSWindow = {
        NSApplication.shared.finishLaunching()   // a process answers accessibility requests only once it has launched as an app
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.title = "Hands test"
        window.isReleasedWhenClosed = false
        let content = NSView(frame: CGRect(origin: .zero, size: frame.size))
        let send = NSButton(title: "Send", target: nil, action: nil)
        send.frame = CGRect(x: 10, y: 10, width: 80, height: 30)
        let to = NSTextField(string: "ana@example.com")
        to.placeholderString = "To"
        to.frame = CGRect(x: 10, y: 60, width: 200, height: 24)
        let password = NSSecureTextField(string: "hunter2")
        password.frame = CGRect(x: 10, y: 100, width: 200, height: 24)
        let remember = NSButton(checkboxWithTitle: "Remember", target: nil, action: nil)
        remember.state = .on
        remember.frame = CGRect(x: 10, y: 140, width: 140, height: 24)
        let note = NSTextField(labelWithString: "Inbox (3)")
        note.frame = CGRect(x: 10, y: 180, width: 140, height: 20)
        [send, to, password, remember, note].forEach(content.addSubview)
        window.contentView = content
        window.orderFrontRegardless()
        return window
    }()

    static var screenHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// The window as Accessibility and events place it: pt, origin at the top left of the main display.
    static var region: CGRect {
        CGRect(x: frame.minX, y: screenHeight - frame.maxY, width: frame.width, height: frame.height)
    }
}

@MainActor @Suite(.serialized) struct MacDesktopTests {
    let sink = EventSink()

    /// The off-screen window as the reader lists it. This process answers for itself on its main thread, which the other
    /// tests may keep for longer than the reader waits: it is asked again until all four of its controls are there.
    private func listed(by reader: AccessibilityReader, display: CGRect) async throws -> HandsScreen {
        for _ in 0..<20 {
            let screen = await reader.elements(of: HandsApp(name: "Test", pid: getpid()), display: display)
            if screen.elements.count >= 4 { return screen }
        }
        throw HandsError("the test process never answered for itself")
    }

    /// Reads the test process's own off-screen window, and only when this process may use Accessibility at all.
    @Test(.enabled(if: AXIsProcessTrusted() && screenIsUp))
    func anAppIsReadAsControlsAndLabelsWithoutItsPasswordFields() async throws {
        let window = Offscreen.window
        #expect(window.frame.origin == Offscreen.frame.origin, "it stayed off every screen")
        let reader = AccessibilityReader()
        let me = HandsApp(name: "Test", pid: getpid())
        let screen = try await listed(by: reader, display: Offscreen.region.insetBy(dx: -20, dy: -20))
        #expect(screen.windows == [HandsWindow(app: "Test", title: "Hands test", front: true)])
        let lines = screen.elements.map { "\($0.role) \($0.name ?? "-") \($0.value ?? "-")" }
        #expect(lines.contains("AXButton Send -"))
        #expect(lines.contains("AXTextField To ana@example.com"))
        #expect(lines.contains("AXCheckBox Remember 1"), "a checkbox shows whether it is ticked")
        #expect(lines.contains("AXStaticText - Inbox (3)"))
        #expect(!HandsStepText.table(screen, scale: 1).contains("hunter2") && !screen.elements.contains { $0.subrole == "AXSecureTextField" })
        #expect(screen.elements.map(\.id) == Array(1...screen.elements.count))
        let send = screen.elements.first { $0.name == "Send" }
        #expect(send.map { Offscreen.region.contains($0.frame) } == true, "frames are in screen points from the top left")

        // Only what is on the main display is listed: seen from the real one, this window is not there.
        let real = await reader.elements(of: me, display: CGDisplayBounds(CGMainDisplayID()))
        #expect(!real.elements.contains { $0.name == "Send" })
        await #expect(throws: HandsError("no element #999 on screen now")) { try await reader.press(999) }
    }

    @Test(.enabled(if: AXIsProcessTrusted() && screenIsUp))
    func aListedElementIsReadAgainAsItIsNow() async throws {
        let button = try #require(Offscreen.window.contentView?.subviews.first as? NSButton)
        let reader = AccessibilityReader()
        let screen = try await listed(by: reader, display: Offscreen.region)
        let id = try #require(screen.elements.first { $0.name == "Send" }?.id)
        button.title = "Delete account"
        defer { button.title = "Send" }
        let now = await reader.inspect(id)
        #expect(now?.role == "AXButton" && now?.name == "Delete account", "the page has changed it since the list was read")
        #expect(await reader.inspect(999) == nil)
    }

    @Test func aStaleElementIsNeverPressed() async {
        let reader = AccessibilityReader()
        await #expect(throws: HandsError("no element #1 on screen now")) { try await reader.press(1) }
        await #expect(throws: HandsError("no element #0 on screen now")) { try await reader.focus(0) }
    }

    @Test func tishkaNeverReadsOrQuitsHimself() async {
        let desktop = MacDesktop(input: sink.input())
        let me = HandsApp(name: "Tishka", pid: getpid())
        #expect(await desktop.elements(of: me) == HandsScreen())
        #expect(!desktop.quit(me))
        #expect(!desktop.runningApps().contains { $0.pid == getpid() })
        #expect(desktop.frontApp()?.pid != getpid())
    }

    @Test func heNeverClicksHisOwnWindowsOrTypesIntoThem() {
        let window = Offscreen.window
        let inside = CGPoint(x: Offscreen.region.midX, y: Offscreen.region.midY)
        let outside = CGPoint(x: 200, y: 200)
        func refusal(_ input: HandsInput, keyboardIsOurs: Bool = false) -> String? {
            MacDesktop.refusal(of: input, keyboardIsOurs: keyboardIsOurs, windows: [window], screenHeight: Offscreen.screenHeight)
        }
        #expect(refusal(.click(at: inside, button: .left, count: 1, modifiers: []))?.contains("own window covers that point") == true)
        #expect(refusal(.click(at: outside, button: .left, count: 1, modifiers: [])) == nil)
        #expect(refusal(.drag(from: outside, to: inside, modifiers: [])) != nil && refusal(.drag(from: inside, to: outside, modifiers: [])) != nil)
        #expect(refusal(.type("hello"), keyboardIsOurs: true)?.contains("own window has the keyboard") == true)
        #expect(refusal(.key(KeyCombo(key: "return"), repeats: 1), keyboardIsOurs: true) != nil && refusal(.hold(KeyCombo(key: "a"), seconds: 1), keyboardIsOurs: true) != nil)
        #expect(refusal(.type("hello")) == nil && refusal(.press(element: 1), keyboardIsOurs: true) == nil)
        // A window that lets clicks through (the drop, its bubble) covers nothing.
        window.ignoresMouseEvents = true
        defer { window.ignoresMouseEvents = false }
        #expect(refusal(.click(at: inside, button: .left, count: 1, modifiers: [])) == nil)
    }

    @Test func aRefusedClickPostsNothingAndAnAllowedKeyGoesOut() async throws {
        _ = Offscreen.window
        let desktop = MacDesktop(input: sink.input())
        let inside = CGPoint(x: Offscreen.region.midX, y: Offscreen.region.midY)
        await #expect(throws: HandsError.self) { try await desktop.perform(.click(at: inside, button: .left, count: 1, modifiers: [])) }
        #expect(sink.events.isEmpty)
        // The test process never has the keyboard, so keys pass: into the sink, not into the system.
        try await desktop.perform(.key(KeyCombo(modifiers: .command, key: "t"), repeats: 1))
        #expect(sink.types == [.keyDown, .keyUp])
        await #expect(throws: HandsError("no element #3 on screen now")) { try await desktop.perform(.press(element: 3)) }
    }

    /// Announces an app to this process only, as the system does when one comes to the front. None is really touched.
    private func announce(_ app: NSRunningApplication?) {
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                                                   userInfo: app.map { [NSWorkspace.applicationUserInfoKey: $0] })
    }

    @Test(.timeLimit(.minutes(1))) func theRestOfTheKeysStaysUnsentOnceAnotherAppIsInFront() async throws {
        let desktop = MacDesktop(input: sink.input(pace: NativeInput.Pace(key: 0.02, chunk: 0.02)))
        let front = NSWorkspace.shared.frontmostApplication
        let other = try #require(NSWorkspace.shared.runningApplications.first { $0.processIdentifier != front?.processIdentifier })
        let long: [HandsInput] = [.type(String(repeating: "abcdefgh", count: 400)), .key(KeyCombo(key: "down"), repeats: 100), .hold(KeyCombo(key: "down"), seconds: 300)]
        for input in long {
            sink.events = []
            let sending = Task { try await desktop.perform(input) }
            await sink.eventually { !sink.events.isEmpty }
            if front != nil { announce(front) }   // it was in front already: nothing has changed
            announce(other)
            await #expect(throws: HandsError("another app came to the front while the keys were going out, so the rest of them did not; look again first")) {
                try await sending.value
            }
            #expect(sink.events.count < 200 && sink.types.last == .keyUp, "and nothing is left held down")
        }
    }

    @Test func stoppingTheTaskIsNotAnotherAppsDoing() async {
        let desktop = MacDesktop(input: sink.input())
        let holding = Task { try await desktop.perform(.hold(KeyCombo(key: "down"), seconds: 300)) }
        await sink.eventually { !sink.events.isEmpty }
        holding.cancel()
        await #expect(throws: CancellationError.self) { try await holding.value }
        #expect(sink.types == [.keyDown, .keyUp])
    }

    @Test(.timeLimit(.minutes(1))) func heAsksForTheKeyboardAndWaitsUntilItIsFree() async {
        var asked = 0
        let desktop = MacDesktop(input: sink.input(), willAct: { asked += 1 })
        #expect(await desktop.freeKeyboard() && asked == 1, "no window of the test process ever has it")

        let center = NotificationCenter(), name = Notification.Name("let go")
        var kept = true
        #expect(await MacDesktop.settles(name, from: center, within: 0.05) { !kept } == false, "a window that keeps it fails the step")
        async let freed = MacDesktop.settles(name, from: center, within: 600) { !kept }
        let letting = Task {
            // Announced again and again: when the waiting began is not for the test to know.
            while !Task.isCancelled {
                kept = false
                center.post(name: name, object: nil)
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        #expect(await freed, "it is told, not asking again and again")
        letting.cancel()
        #expect(await MacDesktop.settles(name, from: center, within: 600) { true })
    }

    @Test func whatTheDesktopReportsAboutThisMac() async {
        let desktop = MacDesktop(input: sink.input())
        #expect(desktop.screenSize.width > 0 && desktop.screenSize == CGDisplayBounds(CGMainDisplayID()).size)
        #expect(desktop.permissions() == SetupState(accessibility: AXIsProcessTrusted(), screen: CGPreflightScreenCaptureAccess()))
        #expect(desktop.runningApps().contains { $0.bundleID == "com.apple.finder" })
        #expect(await desktop.locateApp("Finder") == "/System/Library/CoreServices/Finder.app")
        #expect(await desktop.locateApp("settings")?.hasSuffix("/System Settings.app") == true)
        #expect(await desktop.locateApp("Safari.app")?.hasSuffix("/Safari.app") == true)
        #expect(await desktop.locateApp("xyzzy no such app") == nil)
        #expect(await desktop.locateApp("../../etc") == nil)
        // The end of a task that never began shows and removes nothing.
        desktop.end()
        desktop.say("nothing to see")
    }
}

@MainActor @Suite struct MacCommandsTests {
    @Test func onlyDisksSomeonePluggedInAreEjected() {
        func ejectable(root: Bool? = false, local: Bool? = true, ejects: Bool? = false, removable: Bool? = false, inside: Bool? = true) -> Bool {
            MacCommands.ejectable(root: root, local: local, ejects: ejects, removable: removable, inside: inside)
        }
        #expect(ejectable(inside: false), "an external drive")
        #expect(ejectable(ejects: true), "a disk image")
        #expect(ejectable(removable: true), "a card")
        #expect(!ejectable(), "an internal volume")
        #expect(!ejectable(root: true, inside: false), "never the startup disk")
        #expect(!ejectable(local: false, ejects: true) && !ejectable(local: nil, inside: false), "not a network share")
        #expect(!ejectable(inside: nil), "unknown is not external")
    }

    /// A listener of the test's own on the loopback interface, found the way "what's on port N" finds it.
    @Test func aListenerIsFoundByItsPort() async throws {
        let handle = FileHandle(fileDescriptor: socket(AF_INET, SOCK_STREAM, 0), closeOnDealloc: true), listener = handle.fileDescriptor
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, length) == 0 && listen(listener, 1) == 0 && getsockname(listener, $0, &length) == 0 }
        }
        try #require(bound)
        let port = Int(UInt16(bigEndian: address.sin_port))
        let mac = MacCommands(input: EventSink().input())
        let found = try await mac.listeners(on: port)
        #expect(found.map(\.pid) == [getpid()] && found.first?.user == mac.userName && found.first?.name.isEmpty == false)
        #expect(mac.ownPID == getpid())
        try handle.close()
        #expect(try await mac.listeners(on: port).isEmpty, "nobody there any more")
    }
}

/// A model that cannot see: enough to run the real wiring up to the point where a task would start.
private struct BlindModel: LLMClient {
    func capabilities() async -> LLMCapabilities { LLMCapabilities(provider: .apple, images: false, tools: false) }
    func complete(_ request: LLMRequest, onText: (@Sendable (String) -> Void)?) async throws -> LLMReply {
        throw LLMError(kind: .unsupported, provider: .apple, message: "not in this test")
    }
}

@MainActor @Suite struct HandsWiringTests {
    @Test func theHandsAnswerThroughTheIslandWithoutTouchingTheMac() async {
        let hands = Hands(island: Island(), llm: BlindModel())
        #expect(!hands.isBusy)
        #expect(await hands.instant("what is the weather like") == nil, "not a command: the chat answers")
        #expect(await hands.instant("pause the music")?.text == "I can't control music yet.")
        hands.musicControl = { $0 == "pause" ? "Midnight City" : nil }
        #expect(await hands.instant("pause the music")?.text == "Paused Midnight City.")
        #expect(await hands.run(task: "  ").error == "Tell me what to do on your Mac.")
        // A task with a model that cannot see ends before anything on the Mac is asked for or touched.
        let outcome = await hands.run(task: "tidy up my desktop files")
        #expect(outcome.state == .failed && outcome.error?.contains("a model that sees the screen") == true)
        #expect(!hands.isBusy)
        hands.answer("nobody asked", approved: true)
        hands.stop()
    }

    /// Asked to open what is on no Mac, he asks first, so nothing can really open here.
    @Test func whateverEndsAQuestionTakesItOffTheIsland() async {
        // Told to this one watch only: a real announcement would reach every other test in the process.
        func announce(_ name: Notification.Name, to hands: Hands) {
            let changed = NSSelectorFromString("changed:")   // private over there: renamed, it must fail here and not crash
            guard hands.presence.responds(to: changed) else { Issue.record("PresenceWatch hears announcements some other way now"); return }
            hands.presence.perform(changed, with: Notification(name: name))
        }
        let endings: [(end: (Hands) -> Void, word: String)] = [
            ({ $0.stop() }, "You stopped me."),
            ({ announce(NSWorkspace.screensDidSleepNotification, to: $0) }, "I stopped because the screen locked or went dark."),
            ({ announce(Notification.Name("com.apple.screenIsLocked"), to: $0) }, "I stopped because the screen locked or went dark."),
        ]
        for ending in endings {
            let island = Island()
            let hands = Hands(island: island, llm: BlindModel())
            async let reply = hands.instant("open /nowhere/x.command")
            for _ in 0..<4000 where island.snapshot.question == nil { try? await Task.sleep(for: .milliseconds(1)) }
            #expect(island.snapshot.question?.text == "Open /nowhere/x.command? It can run or install something.")
            ending.end(hands)
            #expect(await reply?.text == ending.word)
            #expect(island.snapshot.question == nil && !hands.isBusy)
        }
    }
}
