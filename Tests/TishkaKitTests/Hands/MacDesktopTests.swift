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
        _ = StandInPanel()   // like the app, it has AppKit look for no logins before there is a field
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
        let list = NSTextView(frame: CGRect(x: 220, y: 10, width: 90, height: 200))
        list.string = "eggs\nmilk"
        [send, to, password, remember, note, list].forEach(content.addSubview)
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

/// A page as a browser describes it: what it shows, and what it finds when it is asked for a word.
@MainActor private final class Page: NSView {
    var finds: [NSView] = [], sought: [String] = []
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { NSAccessibility.Role(rawValue: "AXWebArea") }
    override func accessibilityParameterizedAttributeNames() -> [NSAccessibility.ParameterizedAttribute] { [.init(rawValue: "AXUIElementsForSearchPredicate")] }
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.ParameterizedAttribute, forParameter parameter: Any?) -> Any? {
        sought.append((parameter as? [String: Any])?["AXSearchText"] as? String ?? "-")
        return finds.map { NSAccessibility.unignoredDescendant(of: $0) ?? $0 }
    }
}

/// The time of a reminder on macOS 27: it calls itself a field, and there is no text in it to ask for.
@MainActor private final class Chip: NSView {
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .textField }
    override func accessibilityLabel() -> String? { "Time" }
    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        selector != #selector(accessibilityValue) && super.isAccessibilitySelectorAllowed(selector)
    }
}

@MainActor @Suite(.serialized) struct MacDesktopTests {
    let sink = EventSink()

    /// The off-screen window as the reader lists it. This process answers for itself on its main thread, which the other
    /// tests may keep for longer than the reader waits: it is asked again until all four of its controls are there.
    private func listed(by reader: AccessibilityReader, display: CGRect) async throws -> HandsScreen {
        for _ in 0..<20 {
            let screen = await reader.elements(of: HandsApp(name: "Test", pid: getpid()), .windows, display: display)
            if screen.elements.count >= 4 { return screen }
        }
        throw HandsError("the test process never answered for itself")
    }

    /// What `reader` finds in that window, asked again for the same reason.
    private func found(_ look: HandsLook, by reader: AccessibilityReader) async -> HandsScreen {
        for _ in 0..<20 {
            let screen = await reader.elements(of: HandsApp(name: "Test", pid: getpid()), look, display: Offscreen.region)
            if !screen.silent { return screen }
        }
        return HandsScreen()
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
        let real = await reader.elements(of: me, .windows, display: CGDisplayBounds(CGMainDisplayID()))
        #expect(!real.elements.contains { $0.name == "Send" })
        await #expect(throws: HandsError("no element #999 on screen now")) { try await reader.press(999) }
    }

    /// What somebody has named is looked for by that name, and whether it can be pressed is asked just before.
    @Test(.enabled(if: AXIsProcessTrusted() && screenIsUp))
    func whatIsNamedIsFoundByItsName() async throws {
        let button = try #require(Offscreen.window.contentView?.subviews.first as? NSButton), reader = AccessibilityReader()
        _ = try await listed(by: reader, display: Offscreen.region)
        for (said, found) in [("the send button", "AXButton Send"), ("inbox 3", "AXStaticText Inbox (3)"), ("remember", "AXCheckBox Remember"), ("eggs", ""), ("password", "")] {
            let screen = await self.found(.called(SpokenName(said)), by: reader)
            #expect(screen.elements.map { "\($0.role) \($0.caption ?? "-")" }.joined() == found, "\(said)")
        }
        #expect(await found(.button("AXCloseButton"), by: reader).elements.isEmpty, "this one has none")
        #expect(await found(.called(SpokenName("send")), by: reader).elements.count == 1)
        #expect(await !reader.isOff(1))
        #expect(await !reader.isOff(2), "there is no such one")
        button.isEnabled = false
        defer { button.isEnabled = true }
        #expect(await reader.isOff(1))
        // Only to compare, he looks without giving the numbers to others.
        _ = await found(.called(SpokenName("remember")), by: reader)
        #expect(await found(.again, by: reader).elements.count >= 4)
        #expect(await reader.inspect(1)?.name == "Remember")
    }

    /// A page may be far too big to walk through for one button, and the browser knows where it is.
    @Test(.enabled(if: AXIsProcessTrusted() && screenIsUp))
    func onAPageTheBrowserSearches() async throws {
        let content = try #require(Offscreen.window.contentView), reader = AccessibilityReader(), page = Page(frame: CGRect(x: 100, y: 130, width: 110, height: 80))
        for (row, title) in ["Sign in", "Sign out", "Reply"].enumerated() {
            let button = NSButton(title: title, target: nil, action: nil)
            button.frame = CGRect(x: 0, y: 26 * row, width: 100, height: 24)
            page.addSubview(button)
        }
        content.addSubview(page)
        defer { page.removeFromSuperview() }
        page.finds = Array(page.subviews.prefix(2))
        #expect(await found(.called(SpokenName("the sign in button")), by: reader).elements.map(\.name) == ["Sign in"])
        #expect(page.sought.last == "sign")
        #expect(await found(.called(SpokenName("войти")), by: reader).elements.map(\.name) == ["Sign in"] && page.sought.suffix(3) == ["вой", "sign", "log"])
        // It has found nothing that is called that: he walks through the page himself.
        #expect(await found(.called(SpokenName("reply")), by: reader).elements.map(\.name) == ["Reply"])
        page.subviews.forEach { $0.removeFromSuperview() }
        page.finds = []
        #expect(await found(.windows, by: AccessibilityReader()).woken, "a page that says nothing yet is about to")
    }

    @Test(.enabled(if: AXIsProcessTrusted() && screenIsUp))
    func whatHasNoTextIsNoField() async throws {
        let content = try #require(Offscreen.window.contentView), chip = Chip(frame: CGRect(x: 100, y: 130, width: 60, height: 20)), empty = NSTextField(string: "")
        empty.frame = CGRect(x: 100, y: 155, width: 60, height: 20)
        empty.setAccessibilityLabel("Place")
        [chip, empty].forEach(content.addSubview)
        defer { [chip, empty].forEach { $0.removeFromSuperview() } }
        let reader = AccessibilityReader()
        #expect(await found(.called(SpokenName("time")), by: reader).elements.map(\.role) == ["AXButton"])
        #expect(await found(.called(SpokenName("place")), by: reader).elements.map(\.role) == ["AXTextField"])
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

    @Test(.enabled(if: AXIsProcessTrusted() && screenIsUp))
    func theCursorGoesWhereTheTextBelongs() async throws {
        let views = try #require(Offscreen.window.contentView?.subviews)
        let to = try #require(views.compactMap { $0 as? NSTextField }.first), list = try #require(views.compactMap { $0 as? NSTextView }.first)
        let reader = AccessibilityReader()
        let screen = try await listed(by: reader, display: Offscreen.region)
        for (role, length, cursor) in [("AXTextField", 15, { to.currentEditor()?.selectedRange }), ("AXTextArea", 9, { list.selectedRange() })] as [(String, Int, () -> NSRange?)] {
            let id = try #require(screen.elements.first { $0.role == role }?.id)
            for (place, range) in [(TextPlace.start, NSRange(location: 0, length: 0)), (.end, NSRange(location: length, length: 0)), (.replace, NSRange(location: 0, length: length))] {
                try await reader.focus(id, at: place)
                #expect(cursor() == range, "\(role), \(place)")
                for asked in TextPlace.allCases { #expect(await reader.isPlaced(id, at: asked) == (asked == place), "\(role), \(place): \(asked)") }
            }
        }
        // An empty field has one place only. And one that takes none, as a page's field of several paragraphs, is found out.
        list.string = ""
        let area = try #require(screen.elements.first { $0.role == "AXTextArea" }?.id)
        for place in TextPlace.allCases { #expect(await reader.isPlaced(area, at: place) == true) }
        list.string = "eggs\nmilk"
        list.setSelectedRange(NSRange(location: 4, length: 0))
        for place in TextPlace.allCases { #expect(await reader.isPlaced(area, at: place) == false) }
        #expect(await !reader.isInPage(area), "his keys for a place are for pages only")
        #expect(await reader.isPlaced(999, at: .end) == nil)
        #expect(await !reader.isInPage(999))
        Offscreen.window.makeFirstResponder(nil)
    }

    /// TextEdit makes "Hello" of "hello" when the cursor leaves the word, and until that is done the cursor stays behind it.
    @Test(.enabled(if: AXIsProcessTrusted() && screenIsUp))
    func aCorrectionDoesNotKeepTheCursor() async throws {
        final class Correcting: NSObject, NSTextViewDelegate {
            var pending = true
            func textView(_ view: NSTextView, willChangeSelectionFromCharacterRange old: NSRange, toCharacterRange new: NSRange) -> NSRange {
                guard pending, new != old else { return new }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [self] in
                    pending = false
                    view.string = "Hello"
                    view.setSelectedRange(NSRange(location: 5, length: 0))
                }
                return old
            }
        }
        let list = try #require(Offscreen.window.contentView?.subviews.compactMap { $0 as? NSTextView }.first), reader = AccessibilityReader()
        let id = try #require(try await listed(by: reader, display: Offscreen.region).elements.first { $0.role == "AXTextArea" }?.id)
        defer { (list.delegate, list.string) = (nil, "eggs\nmilk") }
        for (place, range) in [(TextPlace.start, NSRange(location: 0, length: 0)), (.replace, NSRange(location: 0, length: 5))] {
            list.delegate = nil
            list.string = "hello"
            list.setSelectedRange(NSRange(location: 5, length: 0))
            let correcting = Correcting()
            list.delegate = correcting
            try await reader.focus(id, at: place)
            #expect(list.string == "Hello" && list.selectedRange() == range, "\(place)")
        }
        Offscreen.window.makeFirstResponder(nil)
    }

    @Test func aPlaceThatIsNotTakenIsReachedByKeys() throws {
        for (place, keys) in [(TextPlace.end, "cmd+down"), (.start, "cmd+up"), (.replace, "cmd+a")] {
            let way = try KeyCombo.parse(keys)
            #expect(MacDesktop.way(to: place) == way)
        }
    }

    /// Where the window is nobody can click, so of what knows no press he says that it cannot be reached.
    @Test(.enabled(if: AXIsProcessTrusted() && screenIsUp))
    func whatKnowsNoPressIsToldFromAButton() async throws {
        _ = Offscreen.window
        let reader = AccessibilityReader()
        let screen = try await listed(by: reader, display: Offscreen.region), own = HandsApp(.current)
        for role in ["AXButton", "AXCheckBox"] { #expect(try await reader.clickSpot(of: #require(screen.elements.first { $0.role == role }?.id), owner: own) == nil, "\(role)") }
        let label = try #require(screen.elements.first { $0.role == "AXStaticText" })
        do {
            #expect(try await reader.clickSpot(of: label.id, owner: own) == label.center)
        } catch let error as HandsError {
            #expect(error.message.hasPrefix("it takes a click"))
        }
    }

    /// An app that does not answer is still an app, and the rules go by whose place it is.
    @Test func aPlaceThatDoesNotAnswerIsKnownByItsOwner() async {
        let owner = HandsApp(name: "AirDrop", bundleID: "com.apple.Sharing.AirDropUI")
        #expect(await AccessibilityReader().inspect(at: CGPoint(x: -90_000, y: -90_000), owner: owner) == HandsTarget(app: "AirDrop", appID: "com.apple.Sharing.AirDropUI"))
    }

    @Test func aStaleElementIsNeverPressed() async {
        let reader = AccessibilityReader()
        await #expect(throws: HandsError("no element #1 on screen now")) { try await reader.press(1) }
        await #expect(throws: HandsError("no element #0 on screen now")) { try await reader.focus(0, at: .end) }
    }

    @Test func tishkaNeverReadsOrQuitsHimself() async {
        let desktop = MacDesktop(input: sink.input())
        let me = HandsApp(name: "Tishka", pid: getpid())
        #expect(await desktop.elements(of: me, .windows) == HandsScreen())
        #expect(!desktop.quit(me))
        #expect(!desktop.runningApps().contains { $0.pid == getpid() })
        #expect(desktop.frontApp()?.pid != getpid())
    }

    /// The real panels, so only where nobody is looking at them.
    @Test(.enabled(if: !screenIsUp || ProcessInfo.processInfo.environment["CI"] != nil), .timeLimit(.minutes(1)))
    func theLastRingStandsUntilItIsFollowedOrInTheWay() async throws {
        var pointing: [Bool] = []
        let desktop = MacDesktop(input: sink.input(), onPointing: { pointing.append($0) })
        func show(last: Bool) async {
            await desktop.circle(HandsRing(round: nil, at: CGRect(x: 300, y: 300, width: 80, height: 24), before: desktop.user), "Here it is", stays: last)
        }
        func task(last: Bool) async {
            desktop.begin(onStop: {}, onAct: {})
            await show(last: last)
            if last { desktop.end() }
        }
        await task(last: true)
        try await Task.sleep(for: .seconds(HandsLimits.showPoll * 2))
        #expect(desktop.ring.panel.isUp && desktop.drop.isShown && pointing == [true], "nobody has done anything")
        let click = try #require(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: CGPoint(x: 340, y: 312), mouseButton: .left))
        desktop.monitor.saw(try #require(NSEvent(cgEvent: click)), elsewhere: true)
        await sink.eventually { !desktop.ring.panel.isUp }
        #expect(!desktop.drop.isShown && pointing == [true, false])

        // A quick command scrolls what it is round; the next task has rings of its own.
        await task(last: true)
        desktop.end()
        #expect(!desktop.ring.panel.isUp && !desktop.drop.isShown && pointing.last == false)
        await task(last: true)
        await task(last: false)
        try await Task.sleep(for: .seconds(HandsLimits.showPoll * 2))
        #expect(desktop.ring.panel.isUp && pointing.last == true, "nothing of the last task reaches into this one")
        desktop.uncircle(pressed: true)
        #expect(!desktop.ring.panel.isUp && !desktop.drop.isShown, "there may be a menu under it now")
        await show(last: false)
        #expect(desktop.ring.panel.isUp && desktop.drop.isShown)
        desktop.end()
        #expect(!desktop.ring.panel.isUp && pointing.last == false)
    }

    @Test func whatLiesUnderHisOwnWindowsIsKnown() {
        let window = Offscreen.window
        let inside = CGPoint(x: Offscreen.region.midX, y: Offscreen.region.midY), outside = CGPoint(x: 200, y: 200)
        func own(_ points: CGPoint...) -> [NSWindow] { MacDesktop.own([window], at: points, screenHeight: Offscreen.screenHeight) }
        #expect(own(inside) == [window] && own(outside, inside) == [window] && own(outside).isEmpty && own().isEmpty)
        // A window that lets clicks through (the drop, its bubble) covers nothing.
        window.ignoresMouseEvents = true
        defer { window.ignoresMouseEvents = false }
        #expect(own(inside).isEmpty)
    }

    @Test func theIslandMakesWayForWhatLiesUnderIt() async throws {
        let panel = IslandPanel()
        panel.setFrame(Offscreen.frame.offsetBy(dx: 1000, dy: 0), display: false)
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        var away: [Double] = [], seen: [Bool] = []
        let desktop = MacDesktop(input: sink.input(), stepAside: { away.append($0); panel.orderOut(nil) })
        sink.after = { _ in seen.append(panel.isVisible) }
        let at = CGPoint(x: panel.frame.midX, y: Offscreen.screenHeight - panel.frame.midY)
        // For the look already, and again for the press: it may be about to come back.
        #expect(desktop.hover(at: at))
        try await desktop.perform(.click(at: at, button: .left, count: 1, modifiers: []), in: nil)
        #expect(sink.types == [.mouseMoved, .mouseMoved, .leftMouseDown, .leftMouseUp] && away == [MacDesktop.aside, MacDesktop.aside])
        try await desktop.perform(.drag(from: at, to: CGPoint(x: at.x + 2000, y: at.y), modifiers: []), in: nil)
        try await desktop.perform(.scroll(at: at, direction: .down, amount: 500, modifiers: []), in: nil)
        #expect(!seen.contains(true) && away.count == 4 && away[2] > MacDesktop.aside && away[3] >= MacDesktop.aside + 0.5, "\(away)")
        // Nobody has to make way for what is elsewhere, or for what needs no pointer.
        let elsewhere = CGPoint(x: at.x, y: at.y + 2000)
        #expect(desktop.hover(at: elsewhere))
        try await desktop.perform(.click(at: elsewhere, button: .left, count: 1, modifiers: []), in: nil)
        try await desktop.perform(.key(KeyCombo(modifiers: .command, key: "t"), repeats: 1), in: nil)
        #expect(away.count == 4)
    }

    @Test func aRefusedClickPostsNothingAndAnAllowedKeyGoesOut() async throws {
        _ = Offscreen.window
        let desktop = MacDesktop(input: sink.input())
        let inside = CGPoint(x: Offscreen.region.midX, y: Offscreen.region.midY)
        await #expect(throws: HandsError.self) { try await desktop.perform(.click(at: inside, button: .left, count: 1, modifiers: []), in: nil) }
        #expect(sink.events.isEmpty)
        // The test process never has the keyboard, so keys pass: into the sink, not into the system.
        try await desktop.perform(.key(KeyCombo(modifiers: .command, key: "t"), repeats: 1), in: nil)
        #expect(sink.types == [.keyDown, .keyUp])
        await #expect(throws: HandsError("no element #3 on screen now")) { try await desktop.perform(.pressElement(3), in: nil) }
        // Meant for an app that is not in front: not one key goes out.
        let behind = try #require(NSWorkspace.shared.runningApplications.first { !$0.isActive && $0.processIdentifier != getpid() })
        for keys in [HandsAction.type("hello"), .key(KeyCombo(key: "return"), repeats: 1), .holdKey(KeyCombo(key: "down"), seconds: 300)] {
            await #expect(throws: HandsError.self) { try await desktop.perform(keys, in: HandsApp(behind)) }
        }
        #expect(sink.events.count == 2)
    }

    @Test(.timeLimit(.minutes(1))) func theRestOfTheKeysStaysUnsentOnceSomethingElseHasTheKeyboard() async {
        let input = sink.input(pace: NativeInput.Pace(key: 0.02, chunk: 0.02)), center = NotificationCenter(), name = Notification.Name("came forward")
        let long: [@MainActor () async throws -> Void] = [
            { try await input.type(String(repeating: "abcdefgh", count: 400)) }, { try await input.key(KeyCombo(key: "down"), repeats: 100) }, { try await input.hold(KeyCombo(key: "down"), seconds: 300) },
        ]
        for keys in long {
            sink.events = []
            var elsewhere = false
            let sending = Task { try await MacDesktop.send(keys, unless: [(center, name)]) { elsewhere } }
            await sink.eventually { !sink.events.isEmpty }
            center.post(name: name, object: nil)   // it was in front already: nothing has changed
            elsewhere = true
            center.post(name: name, object: nil)
            await #expect(throws: HandsError("something else has the keyboard now, so the keys, or the rest of them, were not sent; look again first", partly: true)) {
                try await sending.value
            }
            #expect(sink.events.count < 200 && sink.types.last == .keyUp, "and nothing is left held down")
        }
    }

    /// On macOS 27, once the user had opened a menu and closed it, every key went to Tishka himself, and "Written." he said.
    @Test func aKeyThatComesBackToHimIsNotSaidToBePressed() async throws {
        let desktop = MacDesktop(input: sink.input()), monitor = desktop.monitor
        func seen(elsewhere: Bool, late: Bool = false) {
            sink.after = { [sink] number in
                guard let event = NSEvent(cgEvent: sink.events[number - 1]) else { return }
                if late { Task { monitor.saw(event, elsewhere: elsewhere) } } else { monitor.saw(event, elsewhere: elsewhere) }
            }
        }
        let long = String(repeating: "abcdefgh", count: 50), lost = HandsError("the keys did not get to the app: the system gave them to Tishka instead")
        monitor.start {}
        defer { monitor.stop() }

        seen(elsewhere: true, late: true)
        try await desktop.perform(.key(KeyCombo(modifiers: .command, key: "s"), repeats: 1), in: nil)
        #expect(sink.types == [.keyDown, .keyUp])
        for late in [false, true] {
            seen(elsewhere: false, late: late)
            await #expect(throws: lost) { try await desktop.perform(.key(KeyCombo(modifiers: .command, key: "s"), repeats: 1), in: nil) }
            sink.events = []
            await #expect(throws: lost) { try await desktop.perform(.type(long), in: nil) }
            #expect(sink.events.count < 20 && sink.types.last == .keyUp, "the rest stays unsent")
        }
    }

    @Test func stoppingTheTaskIsNotAnotherAppsDoing() async {
        let desktop = MacDesktop(input: sink.input())
        let holding = Task { try await desktop.perform(.holdKey(KeyCombo(key: "down"), seconds: 300), in: nil) }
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
        #expect(desktop.permissions() == Permissions.setup())
        #expect(desktop.runningApps().contains { $0.bundleID == "com.apple.finder" })
        #expect(await desktop.locateApp("Finder") == "/System/Library/CoreServices/Finder.app")
        #expect(await desktop.locateApp("settings")?.hasSuffix("/System Settings.app") == true)
        #expect(await desktop.locateApp("Safari.app")?.hasSuffix("/Safari.app") == true)
        #expect(await desktop.locateApp("xyzzy no such app") == nil)
        #expect(await desktop.locateApp("браузер")?.hasSuffix(".app") == true, "whichever opens pages here")
        #expect(await desktop.locateApp("../../etc") == nil)
        #expect(await desktop.opener(of: "/nowhere/x.pdf") == nil)
        #expect(await desktop.opener(of: NSTemporaryDirectory()) == HandsOpener(name: "Finder", usual: true, folder: true))
        // The end of a task that never began shows and removes nothing.
        desktop.end()
        desktop.say("nothing to see")
    }

    /// What Finder's "Always Open With" writes into a file, and a zip carries along.
    @Test func aFileThatBringsItsOwnOpenerIsToldApart() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hands-\(UUID().uuidString)"), desktop = MacDesktop(input: sink.input())
        let notes = folder.appendingPathComponent("notes.txt"), alias = folder.appendingPathComponent("alias.txt"), package = folder.appendingPathComponent("page.rtfd")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data("echo hi\n".utf8).write(to: notes)
        try URL.writeBookmarkData(notes.bookmarkData(options: .suitableForBookmarkFile), to: alias)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(await desktop.opener(of: notes.path)?.usual == true)
        #expect(await desktop.opener(of: alias.path)?.usual == false, "it opens whatever it points at")
        #expect(await desktop.opener(of: folder.path).map { $0.usual && $0.folder } == true)
        #expect(await desktop.opener(of: package.path)?.folder == false, "a document that is a folder only on disk")
        let mark = try PropertyListSerialization.data(fromPropertyList: ["version": 0, "bundleidentifier": "com.apple.Terminal", "path": "/System/Applications/Utilities/Terminal.app"], format: .binary, options: 0)
        try #require(mark.withUnsafeBytes { setxattr(notes.path, "com.apple.LaunchServices.OpenWith", $0.baseAddress, mark.count, 0, 0) } == 0)
        #expect(await desktop.opener(of: notes.path) == HandsOpener(name: "Terminal", usual: false))
    }

    @Test func aCopiedFileOrPictureIsNoText() async {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        #expect(await MacDesktop.clipboard(board, reading: true) == HandsClipboard(change: board.changeCount), "there is nothing on it")
        board.clearContents()
        board.setString("hunter2", forType: .string)
        #expect(await MacDesktop.clipboard(board, reading: false) == HandsClipboard(change: board.changeCount, isText: true), "it is told what it is without being read")
        #expect(await MacDesktop.clipboard(board, reading: true).text == "hunter2")
        for kind in [NSPasteboard.PasteboardType.fileURL, .png, .tiff] {
            board.clearContents()
            board.setString("file:///tmp/x", forType: kind)
            board.setString("x", forType: .string)   // a copied file brings its name along
            #expect(await MacDesktop.clipboard(board, reading: true) == HandsClipboard(change: board.changeCount), "\(kind.rawValue)")
        }
    }
}

@MainActor @Suite struct MacCommandsTests {
    /// Finder can be stuck, or the system's own question stand unanswered: "stop" ends the waiting, whenever it comes.
    @Test func aToolIsNotWaitedForOnceHeIsStopped() async throws {
        #expect(try await MacCommands.run("/bin/echo", ["hello"]) == "hello\n")
        // From before the tool is started until it runs: a stop just between the two finds nothing to end yet.
        for wait in stride(from: UInt32(0), through: 5000, by: 100) {
            let long = Task.detached { try await MacCommands.run("/bin/sleep", ["20"]) }
            usleep(wait)
            long.cancel()
            await #expect(throws: (any Error).self, "stopped after \(wait) µs") { try await long.value }
        }
    }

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
        // Not alone, always: a process that another test is starting has copies of all our descriptors until its exec, close-on-exec or not.
        let found = try await mac.listeners(on: port), mine = found.first { $0.pid == getpid() }
        #expect(mine?.user == mac.userName && mine?.name.isEmpty == false, "found \(found)")
        #expect(mac.ownPID == getpid())
        try handle.close()
        let left = try await mac.listeners(on: port)
        #expect(!left.contains { $0.pid == getpid() }, "found \(left)")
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
        hands.musicControl = { command, _ in command == "pause" ? "Midnight City" : nil }
        #expect(await hands.instant("pause the music")?.text == "Paused Midnight City.")
        #expect(await hands.run(task: "  ", asked: "  ").error == "Tell me what to do on your Mac.")
        // A task with a model that cannot see ends before anything on the Mac is asked for or touched.
        let outcome = await hands.run(task: "tidy up my desktop files", asked: "tidy up my desktop files")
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
            #expect(island.snapshot.question?.text == "Open “/nowhere/x.command”? I can't tell which app would open it.")
            ending.end(hands)
            #expect(await reply?.text == ending.word)
            #expect(island.snapshot.question == nil && !hands.isBusy)
        }
    }
}
