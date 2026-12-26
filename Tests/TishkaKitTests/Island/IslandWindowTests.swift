import AppKit
import SwiftUI
import Testing
import TishkaCore
@testable import TishkaKit

/// A panel that says it is on screen and never is: what would put it there, or give it the keyboard, is only written down.
/// The pointer is wherever the test puts it.
final class StandInPanel: IslandPanel {
    private(set) var log: [String] = []
    private var shown = false, key = false
    var place = CGPoint(x: -10_000, y: -10_000)
    /// Something else is in front of all of it: a full-screen app, a locked or a dark display.
    var covered = false { didSet { NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self) } }

    /// The window under him that a press at a point would hit.
    var windows: (CGPoint) -> Int = { _ in 0 }

    override var pointer: CGPoint { place }
    override func window(at point: CGPoint, below window: Int) -> Int { window == 0 && shown && frame.contains(point) ? windowNumber : windows(point) }
    override var isVisible: Bool { shown }
    override var occlusionState: NSWindow.OcclusionState { shown && !covered ? [.visible] : [] }
    override var isKeyWindow: Bool { key }
    override func orderFrontRegardless() { shown = true; log.append("front") }
    override func orderOut(_ sender: Any?) { shown = false; key = false; log.append("out"); super.orderOut(sender) }
    override func makeKey() { key = true; log.append("key"); becomeKey() }
    override func clicksElsewhere() -> Any? { nil }
    override func freeKeys() { log.append("freed") }
    /// Another app has opened a menu, and that has the keyboard now.
    func menuOpens() { key = false }
    /// What AppKit says.
    var isReallyVisible: Bool { super.isVisible }
}

/// On the Mac whose camera sits in macOS' own island. How far that reaches he can only find out by asking whose window is there.
@MainActor @Suite(.serialized, .enabled(if: !NSScreen.screens.isEmpty)) struct BesideTheSystemsIslandTests {
    private let island = Island(stateFile: nil), panel = StandInPanel()
    private let controller: IslandWindowController
    private let close = CGRect(x: -72, y: 6, width: 34, height: 34), off = CGRect(x: -118, y: 6, width: 34, height: 34)
    private var place: CGRect { controller.model.place.rect }
    private var metrics: IslandMetrics { controller.model.ctx.metrics }

    init() {
        _ = NSApplication.shared
        Self.reaches(30, 30, panel)
        controller = IslandWindowController(island: island, settings: SettingsStore(file: nil), panel: panel) { _, _ in IslandRenderer.metrics(.island) }
    }

    /// macOS' island is as wide as this to either side, and the menu bar's window lies all round it.
    private static func reaches(_ left: CGFloat, _ right: CGFloat, _ panel: StandInPanel) {
        let camera = NSScreen.island("builtin")?.centreX ?? 0
        panel.windows = { (camera - left...camera + right).contains($0.x) ? 1 : 2 }
    }
    private func reaches(_ left: CGFloat, _ right: CGFloat) { Self.reaches(left, right, panel) }

    /// Two apps that control others, as macOS 27.3 tells; the microphone; an activity with something to show on one side only.
    @Test func heSitsRightBesideItWhereverItEnds() {
        controller.show()
        #expect(place == close)
        for (left, right) in [(59, 59), (66, 77), (100, 30), (30, 120)] as [(CGFloat, CGFloat)] {
            reaches(left, right)
            controller.look()
            #expect(place == close.offsetBy(dx: 30 - left, dy: 0) && metrics.right == right + 8, "at once, and never further off than 8 pt")
            reaches(30, 30)
            controller.look()
            controller.look()
            #expect(place.maxX == -left - 8, "it may grow again in a moment")
            controller.look()
            #expect(place == close && metrics.right == 38)
        }
        reaches(59, 59)
        controller.show()
        #expect(place.maxX == -67, "grown before he came")
    }

    /// Under the pointer it is 4 pt longer at both ends, and shorter again when that has gone.
    @Test(arguments: [30.0, 59]) func underThePointerItStaysTheSameToHim(_ end: CGFloat) {
        reaches(end, end)
        controller.show()
        for more in [4.0, 0, 4, 0, 0, 0] {
            reaches(end + more, end + more)
            controller.look()
            #expect(place.maxX == -end - 8)
        }
    }

    /// The smaller circle macOS gives a second activity, and an app's own thing in the menu bar further off.
    @Test func whatStandsALittleApartFromItIsItsOwn() {
        let camera = NSScreen.island("builtin")?.centreX ?? 0
        panel.windows = { let x = $0.x - camera; return abs(x) <= 59 || -100...(-67) ~= x || 95...130 ~= x ? 1 : 2 }
        controller.show()
        #expect(place.maxX == -108 && metrics.right == 67)
    }

    @Test func heDoesNotComeBackFromUnderThePointer() throws {
        reaches(66, 77)
        controller.show()
        let grown = place
        reaches(30, 30)
        let screen = try #require(NSScreen.island("builtin"))
        panel.place = screen.global(grown).center
        controller.apply(IslandSnapshot(), animated: true)   // finds the pointer on him
        for _ in 0..<5 { controller.look() }
        #expect(metrics.left == 74)
        panel.place = CGPoint(x: -10_000, y: -10_000)
        controller.apply(IslandSnapshot(), animated: true)
        for _ in 0..<3 { controller.look() }
        #expect(place == close)
    }

    /// macOS shows both in its island, and he knows before it does.
    @Test(arguments: ["hands-free", "chat-listening", "dictating", "work"]) func forHisOwnMicrophoneAndHandsHeMakesRoomAtOnce(_ name: String) throws {
        controller.show()
        #expect(place == close)
        controller.apply(try #require(IslandFixtures.named(name, .en)).snapshot, animated: true)
        #expect(metrics.left == 84 && metrics.right == 84)
        // It takes macOS a moment to put its sign away again, and he goes back once, not bit by bit.
        reaches(66, 77)
        controller.look()
        controller.apply(IslandSnapshot(), animated: true)
        reaches(30, 30)
        controller.look()
        controller.look()
        #expect(metrics.left == 84 && metrics.right == 85)
        controller.look()
        #expect(place == close)
    }

    /// A line or a card of his lies over the camera, and a press there would hit that.
    @Test(arguments: ["message", "tiles-4"]) func hisOwnCardIsNotTheSystemsIslandGrown(_ name: String) throws {
        controller.show()
        controller.apply(try #require(IslandFixtures.named(name, .en)).snapshot, animated: true)
        for _ in 0..<3 { controller.look() }
        #expect(metrics.left == 38 && metrics.right == 38)
        reaches(66, 77)
        controller.look()
        #expect(metrics.left == 74 && metrics.right == 85, "under it that still counts")
    }

    /// The menu bar's window, or a full-screen app's, for the camera and for the places beside it.
    @Test func whereNothingIsToldHeKeepsHisDistance() {
        panel.windows = { _ in 7 }
        controller.show()
        for _ in 0..<5 { controller.look() }
        #expect(place == off)
        reaches(59, 59)
        controller.look()
        #expect(place.maxX == -67)
        // Somebody has opened macOS' island: it covers all of him, and he waits.
        reaches(200, 200)
        for _ in 0..<5 { controller.look() }
        #expect(place.maxX == -67)
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

/// The panel at work: what it covers while the shape moves, what it makes of the pointer, whose the keyboard is.
@MainActor @Suite(.serialized, .enabled(if: !NSScreen.screens.isEmpty)) final class IslandPanelAtWorkTests {
    private var time = Date(timeIntervalSinceReferenceDate: 820_000_000)
    private lazy var island = Island(now: { [unowned self] in time })
    private let settings = SettingsStore(file: nil)
    private let panel = StandInPanel()
    private lazy var controller = IslandWindowController(island: island, settings: settings, panel: panel)

    init() { _ = NSApplication.shared }

    private func snapshot(_ name: String) throws -> IslandSnapshot { try #require(IslandFixtures.named(name, .en)).snapshot }

    /// The panel's frame once the shape for `snapshot` has landed.
    private func landed(_ snapshot: IslandSnapshot) throws -> CGRect {
        let screen = try #require(NSScreen.island("primary"))
        let metrics = screen.islandMetrics(aspect: settings.value.look.form.aspect)
        return screen.global(metrics.reach(IslandLayout.place(snapshot, ctx: IslandContext(metrics: metrics)).rect))
    }

    /// Waits for something that takes a moment. Only a test that fails waits long.
    private func eventually(_ condition: () throws -> Bool) async rethrows -> Bool {
        for _ in 0..<1000 {
            if try condition() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return false
    }

    @Test func aPointerAtRestOnTheIslandKeepsItOpen() async throws {
        controller.show()
        let closed = panel.frame
        #expect(!island.snapshot.revealed)
        panel.place = CGPoint(x: closed.maxX - 1, y: closed.midY)
        (panel.contentView as? HoverView)?.onHover?(true)
        #expect(island.snapshot.revealed)
        #expect(try await eventually { try panel.frame == landed(island.snapshot) })
        time += 60
        island.tick()
        #expect(island.snapshot.revealed)
        // Once it has gone the tiles fold, and the panel is cut back to the bar.
        panel.place = .zero
        (panel.contentView as? HoverView)?.onHover?(false)
        time += 60
        island.tick()
        #expect(!island.snapshot.revealed)
        #expect(await eventually { panel.frame == closed })
        #expect(!panel.isReallyVisible, "all of it without a window on the user's screen")
    }

    /// macOS' own island lies over the card round it: a pointer on it has left the panel, and not the card.
    @Test func aPointerOnTheSystemsIslandHasNotLeftTheCard() throws {
        controller.show()
        controller.model.ctx.metrics = IslandRenderer.metrics(.island)   // whatever display the test runs on
        controller.apply(island.snapshot, animated: false)
        let content = try #require(panel.contentView as? HoverView), screen = try #require(NSScreen.island("primary"))
        let camera = CGPoint(x: screen.centreX, y: screen.frame.maxY - 20), rest = panel.frame
        func pointer(_ on: Bool, at place: CGPoint) {
            panel.place = place
            content.onHover?(on)
            time += 60
            island.tick()
            controller.apply(island.snapshot, animated: false)
        }
        pointer(true, at: CGPoint(x: rest.midX, y: rest.midY))
        #expect(island.snapshot.revealed && panel.frame.contains(camera))
        pointer(false, at: camera)
        #expect(island.snapshot.revealed)
        pointer(false, at: .zero)
        #expect(!island.snapshot.revealed && panel.frame == rest)
        // At rest the camera is beside him, and whoever goes there has left him.
        content.onHover?(true)
        pointer(false, at: camera)
        #expect(!island.snapshot.revealed)
    }

    /// A card opens under a resting pointer: the pointer is on the island now, and that reveals the tiles while the card
    /// is still being drawn. What was changed then must be drawn too.
    @Test func aChangeMadeWhileDrawingIsDrawn() async throws {
        controller.show()
        panel.place = CGPoint(x: panel.frame.midX, y: panel.frame.minY - 30)
        island.post(IslandEvent(session: "a", mood: .needsYou, text: "Needs your OK: running swift test"))
        #expect(await eventually { island.snapshot.question != nil && island.snapshot.revealed })
        #expect(try await eventually { try panel.frame == landed(island.snapshot) }, "drawn: the card without the tiles")
    }

    /// The tiles fold; while they do, a working session reports its next tool, which moves nothing.
    @Test func aChangeThatMovesNothingDoesNotCutAShrinkShort() async throws {
        controller.show()
        controller.apply(try snapshot("tiles-8"), animated: false)
        let open = panel.frame
        var folded = try snapshot("tiles-8")
        folded.revealed = false
        let small = try landed(folded), began = ContinuousClock.now
        #expect(small.height < open.height)
        controller.apply(folded, animated: true)
        #expect(panel.frame == open)   // room for the shape on its way
        try await Task.sleep(nanoseconds: 100_000_000)
        folded.tiles[0].activity = "Bash: swift test"
        controller.apply(folded, animated: true)
        #expect(await eventually { panel.frame == small })
        // The shape takes half a second: whenever the panel is cut, it is not before that.
        let took = ContinuousClock.now - began
        #expect(took > .milliseconds(450), "cut after \(took)")
    }

    /// Beside a housing a long line makes the open shape wider than usual, and it stays so while the tiles show. The display
    /// here may have no housing, so the width is put there by hand.
    @Test func whileTheTilesShowHeGetsNoNarrower() throws {
        let tiles = try snapshot("tiles-8")
        controller.show()
        controller.apply(tiles, animated: false)
        let usual = controller.model.place.rect
        controller.model.place.rect = usual.insetBy(dx: -50, dy: 0)
        controller.apply(tiles, animated: true)
        #expect(controller.model.place.rect.width == usual.width + 100)
        // Another display or another form starts afresh.
        controller.apply(tiles, animated: false)
        #expect(controller.model.place.rect == usual)
    }

    /// In a window that is off the screen SwiftUI has nothing to pace it, and anything that moves takes a whole core.
    @Test func whileHiddenItsViewsAreOutOfTheWindow() async throws {
        controller.show()
        #expect(panel.contentView?.subviews.count == 1)
        controller.hide()
        #expect(panel.contentView?.subviews.isEmpty == true && !controller.isVisible)
        // What happens meanwhile is there when he comes back.
        island.post(IslandEvent(session: "a", mood: .needsYou, text: "Needs your OK: running swift test"))
        #expect(await eventually { controller.model.snapshot == island.snapshot })
        controller.show()
        #expect(panel.contentView?.subviews.count == 1 && island.snapshot.question != nil)
        #expect(panel.frame == (try landed(island.snapshot)))
    }

    @Test func theKeyboardIsTheChatFieldsAndGoesBackWhenAsked() throws {
        controller.show()
        controller.apply(try snapshot("chat-typing"), animated: false)
        #expect(panel.isKeyWindow)
        // Tishka's hands are about to press keys in the app in front.
        controller.releaseKeyboard()
        #expect(!panel.isKeyWindow && panel.log.suffix(4) == ["key", "out", "freed", "front"])
        #expect(panel.frame == (try landed(try snapshot("chat-typing"))), "the chat stays")
        #expect(panel.canBecomeKey)   // a click in the field takes the keyboard again
        // The reply does not take it back, and asking again does not make the panel blink.
        controller.apply(try snapshot("chat-thinking"), animated: false)
        controller.releaseKeyboard()
        #expect(!panel.isKeyWindow && panel.log.last == "front" && panel.log.filter { $0 == "out" }.count == 1)
        // With the field gone the panel cannot have it at all.
        controller.apply(try snapshot("rest"), animated: false)
        #expect(!panel.canBecomeKey)
    }

    /// His hands press what lies under the card.
    @Test func heLeavesTheScreenForAPressAndComesBackByHimself() async throws {
        controller.stepAside(for: 0.01)
        #expect(panel.log.isEmpty, "he is not on the screen yet")
        controller.show()
        controller.apply(try snapshot("chat-typing"), animated: false)
        controller.stepAside(for: 0.05)
        #expect(!panel.isVisible)
        #expect(await eventually { panel.isVisible })
        #expect(!panel.isKeyWindow, "the user's keys go where he has pressed")
        // Between a look and a press he stays away, whatever he has to say. A question brings him back at once, and so
        // does the user who wants to write to him.
        controller.apply(try snapshot("rest"), animated: false)
        for reason in ["confirm", "chat-typing"] {
            controller.stepAside(for: 0.05)
            controller.stepAside(for: 60)
            controller.apply(try snapshot("chat-replying"), animated: false)
            try await Task.sleep(for: .milliseconds(150))
            #expect(!panel.isVisible)
            controller.apply(try snapshot("rest"), animated: false)
            controller.apply(try snapshot(reason), animated: false)
            #expect(panel.isVisible && panel.isKeyWindow == (reason == "chat-typing"), "\(reason)")
        }
        controller.stepAside(for: 60)
        controller.takeKeyboard()
        #expect(panel.isVisible && panel.isKeyWindow, "the field was open all along")
        // Hidden meanwhile, he stays hidden.
        controller.stepAside(for: 0.05)
        controller.hide()
        try await Task.sleep(for: .milliseconds(150))
        #expect(!panel.isVisible)
    }

    @Test(arguments: ["stand-in", "real"]) func theChatComesAndGoes(_ kind: String) async throws {
        if ProcessInfo.processInfo.environment["PROBE_OFF"] != nil { UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicsEnabled": false]) }
        let panel = kind == "real" ? IslandPanel() : StandInPanel()
        let controller = IslandWindowController(island: Island(stateFile: nil), settings: SettingsStore(file: nil), panel: panel) { _, _ in IslandRenderer.metrics(.island) }
        for n in 0..<500 {
            controller.show()
            controller.apply(try snapshot("chat-typing"), animated: false)
            if n % 3 == 1 { await Task.yield() }
            if n % 3 == 2 { try await Task.sleep(for: .milliseconds(1)) }
            switch n % 5 {
            case 0: controller.hide()
            case 1: controller.releaseKeyboard()
            case 2: controller.apply(try snapshot("rest"), animated: false)
            case 3: controller.stepAside(for: 0.005)
            default: panel.orderOut(nil)
            }
            print("round \(kind) \(n)")
            fflush(stdout)
            try await Task.sleep(for: .milliseconds(n % 7 * 3))
            controller.apply(try snapshot("rest"), animated: false)
        }
    }

    /// "Type to Tishka" in the menu, with the chat open all along and the keyboard in another app.
    @Test func theOpenChatTakesTheKeyboardAgain() throws {
        controller.show()
        controller.takeKeyboard()
        #expect(!panel.isKeyWindow)   // no field, no keyboard
        controller.apply(try snapshot("chat-typing"), animated: false)
        controller.releaseKeyboard()
        controller.takeKeyboard()
        #expect(panel.isKeyWindow && panel.log == ["front", "key", "out", "freed", "front", "key"])
        controller.hide()
        controller.takeKeyboard()   // nobody sees it
        #expect(!panel.isKeyWindow && panel.log == ["front", "key", "out", "freed", "front", "key", "out", "freed"])
    }

    /// On macOS 27 a menu of another app gives the keyboard back to the panel as it closes, and from then on the panel cannot
    /// leave the screen without keeping it: every key was lost, the user's too. So it lets go at the click that opens the menu.
    @Test func aClickElsewhereFreesTheKeyboardAtOnce() throws {
        controller.show()
        panel.onClickElsewhere?()
        #expect(panel.log == ["front"], "it did not have it")
        controller.apply(try snapshot("chat-typing"), animated: false)
        panel.menuOpens()   // may be heard of before the click is
        panel.onClickElsewhere?()
        #expect(panel.log == ["front", "key", "out", "freed", "front"])
        panel.onClickElsewhere?()
        #expect(panel.log.count == 5, "once is enough")
        controller.takeKeyboard()
        panel.onClickElsewhere?()
        #expect(panel.log.suffix(4) == ["key", "out", "freed", "front"])
    }

    /// The menu was opened by a key, and the chat closes under it: then too the panel would get the keyboard back.
    @Test func whateverHasTheKeyboardForNowItIsFreedWithTheField() throws {
        controller.show()
        controller.apply(try snapshot("chat-typing"), animated: false)
        panel.menuOpens()
        controller.apply(try snapshot("rest"), animated: false)
        #expect(panel.log == ["front", "key", "out", "freed", "front"])
    }

    /// The call is AppKit's own and may go. Then this fails, and the keyboard needs another way back (docs/DESIGN.md, "Window").
    @Test func whatFreesTheKeysIsThere() {
        guard #available(macOS 26, *) else { return }   // nobody has looked on an older one
        #expect(NSApplication.shared.responds(to: NSApplication.release))
    }

    /// It loses its place in the field on the way, as in every window that leaves the screen with the keyboard. The first
    /// press of the hot key brought a chat one could not type into.
    @Test func whoeverGetsTheKeyboardBackCanTypeAtOnce() async throws {
        controller.show()
        controller.apply(try snapshot("chat-typing"), animated: false)
        #expect(await eventually { (panel.firstResponder as? NSTextView)?.isFieldEditor == true })
        controller.releaseKeyboard()
        panel.makeFirstResponder(nil)
        controller.takeKeyboard()
        #expect((panel.firstResponder as? NSTextView)?.isFieldEditor == true)
    }

    @Test func theFieldGivesTheKeyboardBackAsItLeaves() throws {
        controller.show()
        controller.apply(try snapshot("chat-typing"), animated: false)
        controller.apply(try snapshot("rest"), animated: false)
        #expect(!panel.isKeyWindow && panel.isVisible && panel.log == ["front", "key", "out", "freed", "front"])
    }

    /// At work, and something is in front of him: the display's beat is not even asked for.
    /// With Reduce Motion (GitHub's Macs have it on) he holds still in any case.
    @Test(.enabled(if: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) func whereNobodySeesHimHeIsNotDrawn() async throws {
        func light(_ view: NSView) -> LightNSView? { (view as? LightNSView) ?? view.subviews.lazy.compactMap(light).first }
        controller.show()
        var busy = IslandSnapshot()
        (busy.mood, busy.moodSince) = (.working, Date())
        controller.apply(busy, animated: false)
        let content = try #require(panel.contentView)
        #expect(await eventually { light(content)?.isResting == false })
        panel.covered = true
        #expect(await eventually { light(content)?.isResting == true })
        panel.covered = false
        #expect(await eventually { light(content)?.isResting == false })
    }

    @Test func escFoldsTheChatAndARightClickOpensTheMenu() throws {
        var menus = 0
        island.effects.showMenu = { menus += 1 }
        controller.show()
        island.openChat(typing: true)
        panel.cancelOperation(nil)
        #expect(island.snapshot.chat == nil)
        panel.sendEvent(try click(.rightMouseDown))
        panel.sendEvent(try click(.leftMouseDown, .control))
        #expect(menus == 2)
    }

    /// Another app has taken the keyboard while the chat was open: a click into its text field asks for it again, and the
    /// first counts. A click on "Allow" does not: the user is writing elsewhere, and his hands would have to give it back.
    @Test func onlyAClickIntoTheFieldTakesTheKeyboardBack() async throws {
        controller.show()
        controller.apply(try snapshot("chat-typing"), animated: false)
        #expect(await eventually { panel.initialFirstResponder?.window === panel })
        let field = try #require(panel.initialFirstResponder)
        controller.releaseKeyboard()
        let log = panel.log, there = field.convert(field.bounds, to: nil)
        for beside in [CGPoint(x: there.midX, y: there.maxY + 20), CGPoint(x: there.minX - 30, y: there.midY)] {
            panel.sendEvent(try click(.leftMouseDown, at: beside))
            #expect(panel.log == log)
        }
        panel.sendEvent(try click(.leftMouseDown, at: CGPoint(x: there.minX - 6, y: there.midY)))
        #expect(panel.log == log + ["key"], "on the capsule round it")
        let stage = StageHostingView(rootView: EmptyView())
        #expect(stage.acceptsFirstMouse(for: nil) && !stage.needsPanelToBecomeKey, "SwiftUI would take it wherever it is clicked")
    }

    private func click(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = [], at point: CGPoint = .zero) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    /// In a process of its own: every other suite here would hear that the Mac woke up, too.
    @Test func onAnotherSpaceAfterSleepAndOnAnotherDisplayHeIsInHisPlace() async {
        await #expect(processExitsWith: .success) { try await IslandPanelAtWorkTests().everythingMoves() }
    }

    private func everythingMoves() async throws {
        controller.show()
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification] {
            let before = panel.log.count
            NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
            #expect(await eventually { panel.log.count > before && panel.log.last == "front" }, "\(name.rawValue)")
        }
        let right = controller.model.ctx.metrics
        controller.model.ctx.metrics.bar += 11
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        #expect(await eventually { controller.model.ctx.metrics == right })
    }

    /// For those who hear the island instead of seeing it: a question at once, a reply when it is all there, and each only once.
    @Test func whatVoiceOverIsTold() {
        func with(_ change: (inout IslandSnapshot) -> Void) -> IslandSnapshot { var snapshot = IslandSnapshot(); change(&snapshot); return snapshot }
        func chat(_ reply: String, replying: Bool, notice: String? = nil) -> IslandSnapshot {
            with { $0.chat = ChatSnapshot(); $0.chat?.reply = reply; $0.chat?.replying = replying; $0.chat?.notice = notice }
        }
        let quiet = IslandSnapshot(), asked = with { $0.question = Question(session: "api", title: "api", text: "Needs your OK: git push", kind: .open) }
        #expect(IslandWindowController.news(in: asked, after: quiet) == "api. Needs your OK: git push")
        #expect(IslandWindowController.news(in: asked, after: asked) == nil)
        #expect(IslandWindowController.news(in: chat("At th", replying: true), after: chat("", replying: true)) == nil)
        #expect(IslandWindowController.news(in: chat("At three.", replying: false), after: chat("At three.", replying: true)) == "At three.")
        #expect(IslandWindowController.news(in: chat("At three.", replying: false), after: quiet) == nil)   // opened again
        #expect(IslandWindowController.news(in: chat("", replying: false, notice: "I didn't catch that."), after: quiet) == "I didn't catch that.")
        #expect(IslandWindowController.news(in: quiet, after: chat("At three.", replying: false)) == nil)
    }

    private func ask(_ id: String) {
        island.post(IslandEvent(session: SessionID.hands, mood: .needsYou, text: "Send the message to Anna?",
                                confirm: ConfirmRequest(id: id, deadline: time.addingTimeInterval(120))))
    }

    /// He is hidden, and his hands ask. That has to be seen: nobody can say yes to what they were not shown.
    @Test func aHiddenIslandComesUpForAsLongAsHisHandsWait() async throws {
        settings.update { $0.hidden = true }
        controller.hide()
        var seen: [Bool] = []
        controller.onVisible = { [panel] in seen.append(panel.isVisible) }
        ask("c1")
        #expect(await eventually { panel.isVisible })
        time += 2
        island.tick()
        island.handle(.answer(true))
        #expect(await eventually { !panel.isVisible })
        #expect(seen == [true, false])

        // Hidden by the user while he waits: gone at once, and nothing that happens to the same question brings him back.
        ask("c2")
        #expect(await eventually { panel.isVisible })
        controller.hide()
        island.post(IslandEvent(session: "api", mood: .working, text: "editing a.swift", project: "api"))
        #expect(await eventually { controller.model.snapshot.summary == island.snapshot.summary })
        #expect(!panel.isVisible)
        // The next question is a new one.
        time += 5
        ask("c3")
        #expect(await eventually { panel.isVisible })
        island.post(IslandEvent(session: SessionID.hands, mood: .failed, text: "Stopped", turnEnded: true))
        #expect(await eventually { !panel.isVisible })
    }

    /// Another agent's question is answered in its own window: it does not bring a hidden island up, and an island that is
    /// not hidden stays when his hands are done asking.
    @Test func onlyHisHandsBringHimUpAndOnlyAHiddenIslandGoesAgain() async throws {
        controller.show()
        ask("c1")
        #expect(await eventually { controller.model.snapshot.question != nil })
        island.post(IslandEvent(session: SessionID.hands, mood: .done, text: "Sent", turnEnded: true))
        #expect(await eventually { controller.model.snapshot.question == nil })
        #expect(panel.isVisible)

        settings.update { $0.hidden = true }
        controller.hide()
        island.post(IslandEvent(session: "api", mood: .needsYou, text: "needs your OK: git push"))
        #expect(await eventually { controller.model.snapshot.question != nil })
        #expect(!panel.isVisible)
    }

    @Test func aChangeInTheSettingsShowsAtOnce() async throws {
        controller.show()
        let ball = panel.frame
        settings.update { $0.form = "gaze"; $0.accent = "pink"; $0.motion = "lively" }
        #expect(await eventually { controller.model.ctx.settings == settings.value })
        // A pair of eyes is as wide again, and the capsule makes room.
        #expect(panel.frame == (try landed(island.snapshot)) && panel.frame.width > ball.width)
    }
}

/// The panel, built but never put on screen.
@MainActor @Suite(.serialized, .enabled(if: !NSScreen.screens.isEmpty)) struct IslandWindowTests {
    private func controller(panel: IslandPanel? = nil) -> IslandWindowController {
        _ = NSApplication.shared
        // In-memory settings and an island that keeps no state file: nothing of the user's is read.
        return IslandWindowController(island: Island(stateFile: nil), settings: SettingsStore(file: nil), panel: panel ?? IslandPanel())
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
        let panel = StandInPanel(), controller = controller(panel: panel)
        controller.show()
        let screen = try #require(NSScreen.island("primary"))
        let metrics = screen.islandMetrics(), rest = metrics.closed(trailing: 0)
        #expect(panel.frame == screen.global(metrics.reach(rest)))
        #expect(panel.frame.maxY == screen.frame.maxY + IslandMetrics.overhang && panel.frame.midX.rounded() == screen.centreX + rest.midX)

        for name in ["message", "question", "tiles-8", "chat-replying", "rest"] {
            let snapshot = try snapshot(name)
            controller.apply(snapshot, animated: false)
            let place = IslandLayout.place(snapshot, ctx: IslandContext(metrics: metrics))
            #expect(panel.frame == screen.global(metrics.reach(place.rect)), "\(name)")
            // The stage keeps its place on the display whatever the panel's frame is.
            let stage = try #require(panel.contentView?.subviews.first)
            let onScreen = panel.convertToScreen(stage.frame)
            #expect(onScreen.midX == screen.centreX && onScreen.maxY == screen.frame.maxY + IslandMetrics.overhang, "\(name)")
            #expect(stage.frame.size == CGSize(width: metrics.stage.width, height: metrics.stage.height + IslandMetrics.overhang))
        }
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
        let metrics = screen.islandMetrics(), settings = SettingsStore(file: nil)
        let controller = IslandWindowController(island: Island(stateFile: nil), settings: settings, panel: IslandPanel())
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

        controller.hide()
        try await wait(0.2)
        #expect(!controller.isVisible)
        await shoot("hidden", around: rest.rect)
        note("hidden: visible \(panel.isVisible); the whole run took \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
        #expect(Date().timeIntervalSince(started) < 15)
    }
}
