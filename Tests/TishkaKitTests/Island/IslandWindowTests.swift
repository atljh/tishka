import AppKit
import SwiftUI
import Testing
import TishkaCore
@testable import TishkaKit

/// The panel, built but never put on screen.
@MainActor @Suite(.serialized, .enabled(if: !NSScreen.screens.isEmpty)) struct IslandWindowTests {
    private func controller() -> IslandWindowController {
        _ = NSApplication.shared
        // In-memory settings and an island that keeps no state file: nothing of the user's is read.
        return IslandWindowController(island: Island(stateFile: nil), settings: SettingsStore(file: nil))
    }

    private func snapshot(_ name: String) throws -> IslandSnapshot {
        try #require(IslandFixtures.named(name, .en)).snapshot
    }

    @Test func thePanelIsConfiguredToFloatWithoutTakingFocus() {
        let controller = controller(), panel = controller.window
        #expect(!controller.isVisible)
        #expect(panel.styleMask.contains(.nonactivatingPanel) && !panel.styleMask.contains(.titled))
        #expect(panel.level.rawValue == NSWindow.Level.mainMenu.rawValue + 3)
        #expect(panel.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]))
        #expect(!panel.canBecomeKey && !panel.canBecomeMain)
        #expect(!panel.isOpaque && !panel.hasShadow && panel.backgroundColor == .clear)
        #expect(!panel.hidesOnDeactivate && !panel.isMovable && !panel.isReleasedWhenClosed && panel.isFloatingPanel)
        #expect(panel.isExcludedFromWindowsMenu && panel.animationBehavior == .none)
        #expect(!panel.ignoresMouseEvents)   // never assigned: transparent pixels pass clicks through
        #expect(panel.appearance?.name == .darkAqua)
        // AppKit does not get to move it out of the menu bar.
        let high = NSRect(x: 100, y: 100_000, width: 40, height: 24)
        #expect(panel.constrainFrameRect(high, to: NSScreen.screens.first) == high)
    }

    @Test func thePanelIsTheShapesBoxCarriedPastTheDisplaysEdge() throws {
        let controller = controller(), panel = controller.window
        let screen = try #require(NSScreen.island("primary"))
        let metrics = screen.islandMetrics
        #expect(panel.frame == screen.global(metrics.reach(metrics.closed(trailing: 0))))
        #expect(panel.frame.maxY == screen.frame.maxY + IslandMetrics.overhang && panel.frame.midX.rounded() == screen.centreX)

        for name in ["message", "question", "tiles-8", "chat-replying", "rest"] {
            let snapshot = try snapshot(name)
            controller.apply(snapshot, animated: true)   // not on screen: applied at once
            let place = IslandLayout.place(snapshot, ctx: IslandContext(metrics: metrics))
            #expect(panel.frame == screen.global(metrics.reach(place.rect)), "\(name)")
            // The stage keeps its place on the display whatever the panel's frame is.
            let stage = try #require(panel.contentView?.subviews.first)
            let onScreen = panel.convertToScreen(stage.frame)
            #expect(onScreen.midX == screen.centreX && onScreen.maxY == screen.frame.maxY + IslandMetrics.overhang, "\(name)")
            #expect(stage.frame.size == CGSize(width: metrics.stage.width, height: metrics.stage.height + IslandMetrics.overhang))
        }
        #expect(!controller.isVisible)
    }

    @Test func theKeyboardIsWantedOnlyWhileTheChatFieldShows() throws {
        let controller = controller(), panel = controller.window
        controller.apply(try snapshot("chat-typing"), animated: false)
        #expect(panel.wantsKeyboard && panel.canBecomeKey)
        #expect(!panel.isKeyWindow)   // not on screen: nothing was taken
        controller.apply(try snapshot("chat-listening"), animated: false)
        #expect(!panel.wantsKeyboard && !panel.canBecomeKey)
        controller.apply(try snapshot("chat-typing"), animated: false)
        controller.apply(try snapshot("rest"), animated: false)
        #expect(!panel.canBecomeKey && !panel.canBecomeMain)
    }

    @Test func aPointerAtTheDisplaysTopEdgeIsOverAPanelThatEndsThere() {
        let panel = CGRect(x: 1260, y: 1413, width: 40, height: 27)   // the top of a 1440 pt display
        #expect(IslandWindowController.pointer(CGPoint(x: 1280, y: 1440), isOver: panel))
        #expect(IslandWindowController.pointer(CGPoint(x: 1260, y: 1414), isOver: panel))
        #expect(!IslandWindowController.pointer(CGPoint(x: 1280, y: 1413), isOver: panel))   // the row under it
        #expect(!IslandWindowController.pointer(CGPoint(x: 1300, y: 1430), isOver: panel))
        #expect(!IslandWindowController.pointer(CGPoint(x: 1259, y: 1430), isOver: panel))
    }

    @Test func itStaysInScreenshotsUnlessAskedNotTo() {
        let controller = controller()
        #expect(controller.window.sharingType == .readOnly)
        controller.hiddenFromCapture = true
        #expect(controller.window.sharingType == .none)
        controller.hiddenFromCapture = false
        #expect(controller.window.sharingType == .readOnly)
    }

    @Test func hintsCanBeNarrowedWithoutShowingAnything() throws {
        let controller = controller()
        controller.apply(try snapshot("tiles-1"), animated: false)
        let before = controller.window.frame
        controller.hints = IslandHints(handsFree: false, dictation: false)
        #expect(controller.hints == IslandHints(handsFree: false, dictation: false))
        #expect(controller.window.frame.width == before.width)
        #expect(!controller.isVisible)
    }
}

private let onScreenDirectory = ProcessInfo.processInfo.environment["TISHKA_ONSCREEN"].map { URL(fileURLWithPath: $0, isDirectory: true) }

/// The real panel on the real screen, for about ten seconds:
///
///     TISHKA_ONSCREEN=/some/dir swift test --filter IslandOnScreenTests
///
/// It checks what cannot be checked offscreen (level, place, click-through, that focus stays where
/// it was) and writes screenshots of a tight box around the island plus `report.txt` to the
/// directory. It sends no events and never shows the chat's text field, so it never takes the keyboard.
@MainActor @Suite(.serialized) struct IslandOnScreenTests {
    @Test(.enabled(if: onScreenDirectory != nil), .timeLimit(.minutes(1))) func thePanelOnTheRealScreen() async throws {
        let directory = try #require(onScreenDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        setenv("TISHKA_HOME", directory.appendingPathComponent("home").path, 1)
        let started = Date()
        var report: [String] = []
        func note(_ line: String) {
            report.append(String(format: "%5.2fs  ", Date().timeIntervalSince(started)) + line)
            try? report.joined(separator: "\n").write(to: directory.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        }
        // No AppKit event pump here, on purpose. Swift parks this process's main thread in
        // `CFRunLoopRun(); exit(0)`, and pumping events with `NSApp.nextEvent` makes that run loop
        // return: the process ends with status 0 before the verdict is printed (seen three times).
        // The price: nothing that arrives as an event (hover, occlusion) is exercised by this test.
        func wait(_ seconds: TimeInterval) async throws { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

        NSApplication.shared.setActivationPolicy(.accessory)
        let frontBefore = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let screen = try #require(NSScreen.island("primary"))
        let metrics = screen.islandMetrics
        let controller = IslandWindowController(island: Island(stateFile: nil), settings: SettingsStore(file: nil))
        let panel = controller.window
        defer { controller.hide() }
        let canShoot = CGPreflightScreenCaptureAccess()
        note("display \(Int(screen.frame.width))x\(Int(screen.frame.height)) scale \(screen.backingScaleFactor), layout \(metrics.layout), bar \(metrics.bar), top \(metrics.top); screenshots \(canShoot ? "on" : "off: no screen recording permission")")

        /// A screenshot of the island's box and a margin. The main actor stays free while it is taken, so what moves keeps moving.
        func shoot(_ name: String, around rect: CGRect) async {
            guard canShoot else { return }
            let box = rect.insetBy(dx: -28, dy: 0)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-R", "\(Int(screen.frame.midX + box.minX)),0,\(Int(box.width)),\(Int(box.maxY + 28))",
                                 directory.appendingPathComponent(name + ".png").path]
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                process.terminationHandler = { _ in done.resume() }
                do { try process.run() } catch { process.terminationHandler = nil; done.resume() }
            }
        }
        func yesNo(_ flags: [Bool]) -> String { flags.map { $0 ? "yes" : "no" }.joined(separator: " ") }
        /// What the window server says about the panel, and whose window a click at a few points would land on.
        func check(_ name: String, _ place: IslandPlacement) {
            let frame = panel.frame, expected = screen.global(metrics.reach(place.rect)), shape = screen.global(place.rect)
            let info = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]])?
                .first { ($0[kCGWindowNumber as String] as? Int) == panel.windowNumber }
            let layer = info?[kCGWindowLayer as String] as? Int
            func hit(_ point: CGPoint) -> Bool { NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == panel.windowNumber }
            let inside = hit(CGPoint(x: shape.midX, y: shape.maxY - metrics.bar / 2))
            // A pointer pressed against the display's edge reports y equal to the display's height.
            let edge = [0, 0.5, 1.5].map { hit(CGPoint(x: shape.midX, y: screen.frame.maxY - $0)) }
            // The shape's first row, its last, and the row under it.
            let rows = [shape.maxY - 0.5, shape.minY + 0.5, shape.minY - 0.5].map { hit(CGPoint(x: shape.midX, y: $0)) }
            let corner = hit(CGPoint(x: shape.minX + 0.5, y: shape.minY + 0.5))
            let beside = hit(CGPoint(x: shape.minX - 3, y: shape.midY))
            let below = hit(CGPoint(x: shape.midX, y: shape.minY - 3))
            note("\(name): frame \(frame) expected \(expected); layer \(layer.map(String.init) ?? "not listed"); visible \(panel.isVisible) active-space \(panel.isOnActiveSpace)")
            note("\(name): a click would land on the island: in the middle \(inside), in a bottom corner of its box \(corner), 3 pt beside it \(beside), 3 pt below it \(below)")
            note("\(name): the same 0, 0.5 and 1.5 pt under the display's edge: \(yesNo(edge)); in the shape's first row, its last row and the row under it: \(yesNo(rows))")
            note("\(name): app active \(NSApp.isActive), panel key \(panel.isKeyWindow), frontmost app unchanged \(NSWorkspace.shared.frontmostApplication?.processIdentifier == frontBefore)")
            #expect(frame == expected, "\(name)")
            #expect(layer == NSWindow.Level.mainMenu.rawValue + 3, "\(name)")
            #expect(inside && !beside && !below, "\(name)")
            #expect(edge == [true, true, true], "\(name): a pointer thrown at the display's edge misses the island")
            #expect(rows == [true, true, false], "\(name): the shape's first row, its last row, the row under it")
            #expect(metrics.layout == .notch || !corner, "\(name): the rounded corner swallows clicks")
            #expect(!NSApp.isActive && !panel.isKeyWindow, "\(name)")
            #expect(NSWorkspace.shared.frontmostApplication?.processIdentifier == frontBefore, "\(name)")
        }
        @discardableResult func show(_ name: String, _ change: (inout IslandSnapshot) -> Void = { _ in }, midway: Bool = false) async throws -> IslandPlacement {
            var snapshot = try #require(IslandFixtures.named(name, .en)).snapshot
            change(&snapshot)
            let place = IslandLayout.place(snapshot, ctx: IslandContext(metrics: metrics))
            let before = CGRect(x: panel.frame.minX - screen.centreX, y: screen.frame.maxY - panel.frame.maxY, width: panel.frame.width, height: panel.frame.height)
            controller.apply(snapshot, animated: true)
            if midway {
                // Two pictures while it moves; each takes about a tenth of a second to take.
                note("\(name), on the way: frame \(panel.frame)")
                await shoot(name + "-midway-1", around: before.union(place.rect))
                await shoot(name + "-midway-2", around: before.union(place.rect))
            }
            try await wait(0.75)
            await shoot(name, around: place.rect)
            check(name, place)
            return place
        }

        controller.show()
        #expect(controller.isVisible)
        try await wait(0.5)
        let rest = IslandLayout.place(IslandSnapshot(), ctx: IslandContext(metrics: metrics))
        await shoot("rest", around: rest.rect)
        check("rest", rest)
        try await show("message")
        try await show("question", midway: true)
        // A confirm whose time really runs: the bar is shorter in the second picture.
        let deadline = Date().addingTimeInterval(5)
        let confirm = try await show("confirm") { $0.question?.kind = .confirm(asked: Date(), deadline: deadline, answered: false) }
        try await wait(2.4)
        await shoot("confirm-later", around: confirm.rect)
        // The chat without its text field (the field would take the keyboard): a reply long enough to scroll.
        try await show("chat-long") { $0.chat?.typing = false }
        try await show("tiles-8")
        try await show("mirror")
        try await show("rest", midway: true)

        // Asked to stay out of screenshots: is he in the next one?
        controller.hiddenFromCapture = true
        try await wait(0.3)
        await shoot("rest-out-of-capture", around: rest.rect)
        for name in ["rest", "rest-out-of-capture"] {
            let picture = (try? Data(contentsOf: directory.appendingPathComponent(name + ".png"))).flatMap { NSBitmapImageRep(data: $0) }
            let scale = picture.map { CGFloat($0.pixelsWide) / (rest.rect.width + 56) } ?? 1
            let middle = picture?.colorAt(x: Int((28 + rest.rect.width / 2) * scale), y: Int(rest.rect.midY * scale))?.usingColorSpace(.deviceRGB)
            note("\(name).png: brightness in the middle of the island \(middle.map { String(format: "%.2f", $0.brightnessComponent) } ?? "unknown")")
        }
        controller.hiddenFromCapture = false

        controller.hide()
        try await wait(0.2)
        #expect(!controller.isVisible)
        await shoot("hidden", around: rest.rect)
        note("hidden: visible \(panel.isVisible); the whole run took \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
        #expect(Date().timeIntervalSince(started) < 15)
    }
}
