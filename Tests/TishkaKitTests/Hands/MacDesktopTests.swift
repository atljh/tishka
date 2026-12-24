import AppKit
import ApplicationServices
import Foundation
import Testing
@testable import TishkaCore
@testable import TishkaKit

/// Whatever the code under test logs goes to a throwaway folder, never to the real ~/.tishka.
let handsKitTestHome: Void = {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-hands-kit-tests-\(UUID().uuidString)")
    setenv("TISHKA_HOME", folder.path, 0)
}()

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

    /// Reads the test process's own off-screen window, and only when this process may use Accessibility at all.
    @Test(.enabled(if: AXIsProcessTrusted()))
    func anAppIsReadAsControlsAndLabelsWithoutItsPasswordFields() async {
        let window = Offscreen.window
        #expect(window.frame.origin == Offscreen.frame.origin, "it stayed off every screen")
        let reader = AccessibilityReader()
        let me = HandsApp(name: "Test", pid: getpid())
        let screen = await reader.elements(of: me, display: Offscreen.region.insetBy(dx: -20, dy: -20))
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
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(listener) }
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
        close(listener)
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
    init() { _ = handsKitTestHome }

    @Test func theHandsAnswerThroughTheIslandWithoutTouchingTheMac() async {
        #expect(ProcessInfo.processInfo.environment["TISHKA_HOME"]?.isEmpty == false, "a task writes a line to the log")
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
        hands.answer(confirm: "nobody asked", approved: true)
        hands.stop()
    }
}
