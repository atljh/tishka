import AppKit
import CoreImage
import Foundation
import ImageIO
import Testing
@testable import TishkaCore
@testable import TishkaKit

@Suite struct ScreenCaptureTests {
    @Test func aPictureIsScaledSoItsLongEdgeIsTheOneAskedFor() {
        #expect(ScreenCapture.pixels(for: CGSize(width: 1512, height: 982), longEdge: 1000) == (1000, 649))
        #expect(ScreenCapture.pixels(for: CGSize(width: 2560, height: 1440), longEdge: 1000) == (1000, 563))
        #expect(ScreenCapture.pixels(for: CGSize(width: 982, height: 1512), longEdge: 1000) == (649, 1000), "a display on its side")
        #expect(ScreenCapture.pixels(for: CGSize(width: 400, height: 200), longEdge: 1000) == (1000, 500), "a zoomed part is enlarged")
        #expect(ScreenCapture.pixels(for: .zero, longEdge: 1000) == (1, 1))
    }

    /// Whoever names a place in thousandths of the picture and whoever counts pixels name the same one.
    @Test func thePictureIsASquareWithTheScreenAtItsTopLeft() throws {
        let screen = try #require(CGContext(data: nil, width: 8, height: 5, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        screen.setFillColor(CGColor(gray: 1, alpha: 1))
        screen.fill(CGRect(x: 0, y: 0, width: 8, height: 5))
        let white = try #require(screen.makeImage()), square = try #require(ScreenCapture.square(white, side: 8))
        let bytes = try #require(square.dataProvider?.data as Data?)
        let light = (0..<8).map { y in (0..<8).filter { x in bytes[y * square.bytesPerRow + x * 4] > 200 }.count }
        #expect(square.width == 8 && square.height == 8 && light == [8, 8, 8, 8, 8, 0, 0, 0])
    }

    @Test func aZoomedRegionStaysOnTheDisplay() {
        let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
        #expect(ScreenCapture.clamped(CGRect(x: 100.4, y: 50.6, width: 400, height: 300), to: display) == CGRect(x: 100, y: 50, width: 401, height: 301))
        #expect(ScreenCapture.clamped(CGRect(x: 1400, y: 900, width: 400, height: 300), to: display) == CGRect(x: 1400, y: 900, width: 112, height: 82))
        #expect(ScreenCapture.clamped(CGRect(x: 500, y: 400, width: -100, height: -100), to: display) == CGRect(x: 400, y: 300, width: 100, height: 100))
        #expect(ScreenCapture.clamped(CGRect(x: 5000, y: 5000, width: 10, height: 10), to: display) == display, "nothing of it is on the display: the whole display")
        #expect(ScreenCapture.clamped(CGRect(x: 10, y: 10, width: 0.2, height: 0.2), to: display) == display)
    }

    @Test func hisOwnWindowsAndPasswordManagersAreInNoPicture() {
        #expect(ScreenCapture.leavesOut(pid: getpid(), name: "Tishka", bundleID: "app.tishka"))
        #expect(ScreenCapture.leavesOut(pid: 1, name: "1Password", bundleID: "com.1password.1password"))
        #expect(ScreenCapture.leavesOut(pid: 1, name: "Пароли", bundleID: "com.apple.Passwords"))
        #expect(!ScreenCapture.leavesOut(pid: 1, name: "Safari", bundleID: "com.apple.Safari"))
    }

    /// One real capture: it stays in memory and is checked only for its size and encoding. Nothing
    /// is written, shown or sent anywhere. It shows whatever is on the screen of whoever runs the
    /// tests, so it runs only when asked: `TISHKA_TEST_SCREEN=1 swift test --filter ScreenCaptureTests`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TISHKA_TEST_SCREEN"] != nil && CGPreflightScreenCaptureAccess()))
    func aScreenshotIsASquareWithTheScreenAtItsTopLeft() async throws {
        let shot = try await ScreenCapture.jpeg(region: nil, side: 1000)
        #expect(Array(shot.jpeg.prefix(3)) == [0xFF, 0xD8, 0xFF])
        #expect(max(shot.size.width, shot.size.height) == 1000)
        let display = CGDisplayBounds(CGMainDisplayID()).size
        let expected = ScreenCapture.pixels(for: display, longEdge: 1000)
        #expect(shot.size == CGSize(width: expected.width, height: expected.height))
        let source = try #require(CGImageSourceCreateWithData(shot.jpeg as CFData, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        #expect(properties?[kCGImagePropertyPixelWidth] as? Int == 1000 && properties?[kCGImagePropertyPixelHeight] as? Int == 1000)
        #expect(shot.jpeg.count < 1_000_000, "small enough to send with every step")
    }
}

@Suite struct ScreenReaderTests {
    /// Text drawn into a bitmap in memory: no window, nothing on screen.
    private func picture(of lines: [String], size: CGSize = CGSize(width: 900, height: 260)) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let font = CTFontCreateWithName("Helvetica" as CFString, 44, nil)
        for (index, line) in lines.enumerated() {
            let text = NSAttributedString(string: line, attributes: [.font: font, .foregroundColor: CGColor(gray: 0, alpha: 1)])
            context.textPosition = CGPoint(x: 30, y: size.height - 70 - CGFloat(index) * 80)
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
        return try #require(context.makeImage())
    }

    @Test func textIsReadLineByLineOnThisMac() async throws {
        let lines = try await ScreenReader.text(in: picture(of: ["Invoice 4521 is ready", "Total due: 310 EUR"]), preferred: ["en-US"])
        // Loosely: what Vision makes of punctuation is its own business and changes between systems.
        #expect(lines.count == 2 && lines.first?.contains("Invoice 4521") == true && lines.last?.contains("310 EUR") == true)
        #expect(try await ScreenReader.text(in: picture(of: [])).isEmpty)
    }

    @Test func textInTheUsersLanguageIsRead() async throws {
        let lines = try await ScreenReader.text(in: picture(of: ["Привет, Тишка"]), preferred: ["ru-RU", "en-US"])
        #expect(lines.joined().lowercased().contains("привет"), "the reference read everything as English")
    }

    @Test func aCodeIsReadOnceHoweverManyTimesItShows() async throws {
        let generator = try #require(CIFilter(name: "CIQRCodeGenerator"))
        generator.setValue(Data("https://example.com/t?x=1".utf8), forKey: "inputMessage")
        let code = try #require(generator.outputImage).transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let twice = code.composited(over: code.transformed(by: CGAffineTransform(translationX: code.extent.width + 40, y: 0)))
            .composited(over: CIImage(color: .white).cropped(to: CGRect(x: -20, y: -20, width: code.extent.width * 2 + 80, height: code.extent.height + 40)))
        let image = try #require(CIContext().createCGImage(twice, from: twice.extent))
        #expect(try await ScreenReader.codes(in: image) == ["https://example.com/t?x=1"])
        #expect(try await ScreenReader.codes(in: picture(of: ["no code here"])).isEmpty)
    }

    @Test func readingLanguagesAreTheUsersOwnThenEnglish() {
        let supported = ["en-US", "fr-FR", "ru-RU", "en-GB", "zh-Hans", "uk-UA"]
        #expect(ScreenReader.languages(preferred: ["ru-KZ", "en-GB"], supported: supported) == ["ru-RU", "en-GB", "en-US"])
        #expect(ScreenReader.languages(preferred: ["zh-Hans-CN", "xx-YY"], supported: supported) == ["zh-Hans", "en-US"])
        #expect(ScreenReader.languages(preferred: ["en-US", "en"], supported: supported) == ["en-US"])
        #expect(ScreenReader.languages(preferred: ["ru-RU"], supported: []).isEmpty, "then Vision uses its own default")
    }
}

@MainActor @Suite struct DropCursorTests {
    @Test func theDropsTipIsWhereHeActs() {
        let origin = DropGeometry.origin(tipAt: CGPoint(x: 100, y: 50), screenHeight: 900)
        #expect(origin == CGPoint(x: 95, y: 827))
        // The tip inside the window, counted from the bottom left, lands on the point (y counted from the top).
        #expect(origin.x + DropGeometry.tip.x == 100 && 900 - (origin.y + DropGeometry.tip.y) == 50)
    }

    @Test func theBubbleKeepsToTheScreenByFlipping() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let size = CGSize(width: 200, height: 28)
        let drop = CGRect(x: 500, y: 400, width: 30, height: 30)
        #expect(DropGeometry.bubbleOrigin(drop: drop, size: size, visible: visible) == CGPoint(x: 528, y: 398))
        #expect(DropGeometry.bubbleOrigin(drop: drop.offsetBy(dx: 800, dy: 0), size: size, visible: visible).x == 1102, "to the left at the right edge")
        #expect(DropGeometry.bubbleOrigin(drop: CGRect(x: 500, y: 0, width: 30, height: 30), size: CGSize(width: 200, height: 80), visible: visible).y == 30, "above at the bottom")
        #expect(DropGeometry.bubbleSize(text: CGSize(width: 99.2, height: 15.5)) == CGSize(width: 124, height: 28))
        #expect(DropGeometry.bubbleSize(text: CGSize(width: 800, height: 4)) == CGSize(width: 324, height: 26))
    }

    @Test func theRingStaysOnTheDisplayAndNothingLiesOverIt() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900), visible = CGRect(x: 0, y: 70, width: 1440, height: 806)   // the Dock, the menu bar
        #expect(RingGeometry.ring(around: CGRect(x: 100, y: 100, width: 60, height: 20), on: display) == CGRect(x: 95, y: 95, width: 70, height: 30))
        #expect(RingGeometry.ring(around: CGRect(x: 0, y: 0, width: 60, height: 24), on: display) == CGRect(x: 2, y: 2, width: 63, height: 27))
        for size in [CGSize(width: 60, height: 26), CGSize(width: 324, height: 80), CGSize(width: 324, height: 292)] {
            for x in stride(from: 0.0, to: 1440, by: 45) {
                for y in stride(from: 0.0, to: 900, by: 30) {
                    let frame = CGRect(x: x, y: y, width: 60, height: 24).intersection(display)
                    let ring = RingGeometry.ring(around: frame, on: display), tip = RingGeometry.tip(at: ring, on: display)
                    let drop = CGRect(origin: DropGeometry.origin(tipAt: tip, screenHeight: 900), size: DropGeometry.size)
                    let line = RingGeometry.flip(ring, screenHeight: 900)
                    let bubble = CGRect(origin: RingGeometry.bubble(size, ring: line, drop: drop, visible: visible), size: size)
                    #expect(display.contains(drop.insetBy(dx: 4, dy: 4)) && visible.contains(bubble) && !bubble.intersects(line), "\(frame) \(size)")
                }
            }
        }
    }

    /// A menu of its own opens to the right of an item as soon as the pointer is there, which is no act: nothing of his is over it.
    @Test func besideAnItemOfAMenuNothingLiesOverTheNextOne() {
        let display = CGRect(x: 0, y: 0, width: 1512, height: 982), visible = CGRect(x: 0, y: 70, width: 1512, height: 875)
        for x in [0.0, 126, 700] {
            let item = CGRect(x: x, y: 260, width: 260, height: 22), next = CGRect(x: item.maxX, y: item.minY, width: 180, height: 110)
            let ring = RingGeometry.ring(around: item, on: display), line = RingGeometry.flip(ring, screenHeight: 982)
            let drop = CGRect(origin: DropGeometry.origin(tipAt: RingGeometry.tip(at: ring, on: display, inMenu: true), screenHeight: 982), size: DropGeometry.size)
            for size in [CGSize(width: 151, height: 28), CGSize(width: 250, height: 44)] {
                let bubble = CGRect(origin: RingGeometry.bubble(size, ring: line, drop: drop, visible: visible, inMenu: true), size: size)
                for window in [drop.insetBy(dx: 4, dy: 4), bubble] {
                    #expect(!RingGeometry.flip(window, screenHeight: 982).intersects(next) && visible.contains(window), "\(x) \(size) \(window)")
                }
                #expect(x < 300 || bubble.maxX <= item.minX, "with room beside the menu it lies over none of its items either")
            }
        }
    }

    /// Round something as large as the screen there is no room beside it: then the line stands where it always does.
    @Test func aRingRoundEverythingStillHasItsLine() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900), ring = RingGeometry.ring(around: display, on: display)
        #expect(display.contains(ring))
        let drop = CGRect(origin: DropGeometry.origin(tipAt: RingGeometry.tip(at: ring, on: display), screenHeight: 900), size: DropGeometry.size)
        #expect(display.contains(CGRect(origin: RingGeometry.bubble(CGSize(width: 200, height: 28), ring: ring, drop: drop, visible: display), size: CGSize(width: 200, height: 28))))
    }

    /// It begins at the drop, half-way round, and ends at the opposite corner. Small things get a round one.
    @Test func theRingIsOneClosedLineThatGoesRoundOnce() {
        for size in [CGSize(width: 60, height: 40), CGSize(width: 700, height: 500), CGSize(width: 36, height: 36)] {
            let path = RingGeometry.path(in: size)
            #expect(path.boundingBoxOfPath.insetBy(dx: -0.01, dy: -0.01).contains(CGRect(origin: .zero, size: size).insetBy(dx: 14, dy: 14)))
            #expect(CGRect(origin: .zero, size: size).insetBy(dx: 13.99, dy: 13.99).contains(path.boundingBoxOfPath))
            #expect(path.currentPoint.x < size.width / 2 && path.currentPoint.y > size.height / 2, "it closes at the upper left")
        }
    }

    /// Whichever way it points, the window holds all of it, the shaft first: it draws itself from where the move begins.
    @Test func anArrowLeadsIntoItsRing() {
        let from = CGRect(x: 400, y: 400, width: 50, height: 50), ring = Ring()
        for (x, y) in [(0, 0), (800, 0), (0, 800), (800, 800), (400, 460), (460, 400)] {
            let to = CGRect(x: x, y: y, width: 60, height: 60)
            ring.lay(to, from: from)
            let window = ring.panel.frame, path = RingGeometry.arrow(from: from, to: to, in: window)
            #expect(window == to.union(from).insetBy(dx: -RingGeometry.margin, dy: -RingGeometry.margin))
            #expect(CGRect(origin: .zero, size: window.size).insetBy(dx: 5, dy: 5).contains(path.boundingBoxOfPath), "\(x), \(y)")
            var first: CGPoint?
            path.applyWithBlock { if first == nil { first = $0.pointee.points[0] } }
            #expect(first == CGPoint(x: from.midX - window.minX, y: from.midY - window.minY))
        }
    }

    /// The program inside the Mac's own Chess. No other test runs it.
    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: ChessEngine.path)), .timeLimit(.minutes(5)))
    func theMacsOwnChessEngineFindsTheMove() async throws {
        func answer(_ fen: String) async throws -> String {
            try await ChessEngine.answer("xboard\nnew\nforce\neasy\nlevel 0 1 0\ntime 6000\nsetboard \(fen)\ngo\n")
        }
        #expect(try await answer("6k1/5ppp/8/8/8/8/8/R6K w - - 0 1") == "move a1a8")
        #expect(try await answer("8/8/8/8/8/k7/2p5/K7 b - - 0 1") == "move c2c1q", "for the side whose move it is")
        #expect(try await answer("7k/5Q2/6K1/8/8/8/8/8 b - - 0 1").hasPrefix("1/2-1/2"))
        // Asked for nothing it never answers: only a stop that does not wait for it ends this before the limit. No clock is
        // looked at, as on a busy Mac all the tests share one thread.
        let long = Task { try await ChessEngine.answer("xboard\n", patience: 3600) }
        try await Task.sleep(for: .seconds(0.3))
        long.cancel()
        await #expect(throws: CancellationError.self) { try await long.value }
    }

    /// The panels are made but never put on screen here.
    @Test func hisPanelsTakeNeitherTheKeyboardNorThePointerNorAPlaceInScreenshots() {
        let cursor = DropCursor(), ring = Ring()
        ring.lay(CGRect(x: 100, y: 100, width: 70, height: 30))
        #expect(ring.panel.frame == CGRect(x: 86, y: 86, width: 98, height: 58) && !ring.panel.isUp)
        ring.hide(pressed: true)
        for panel in [cursor.drop, cursor.bubble, ring.panel] {
            #expect(!panel.canBecomeKey && !panel.canBecomeMain, "keys he types must never land in his own window")
            #expect(panel.styleMask.contains(.nonactivatingPanel) && panel.styleMask.contains(.borderless))
            #expect(panel.ignoresMouseEvents && panel.sharingType == .none && !panel.hidesOnDeactivate)
            #expect(panel.level == .screenSaver && panel.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]))
            #expect(!panel.isOpaque && !panel.isVisible)
        }
        #expect(cursor.drop.frame.size == DropGeometry.size && !cursor.drop.hasShadow && cursor.bubble.hasShadow)
    }

    @Test func whileTheDropIsHiddenNothingShowsAndNothingWaits() async {
        let cursor = DropCursor()
        cursor.say("Opening Safari")
        let started = Date()
        await cursor.glide(to: CGPoint(x: 300, y: 300))
        #expect(!cursor.isShown && !cursor.drop.isVisible && !cursor.bubble.isVisible)
        #expect(Date().timeIntervalSince(started) < 0.1)
        cursor.hide()
    }

    @Test func theBubbleFitsItsText() {
        let cursor = DropCursor()
        let short = cursor.layOut("Opening Safari")
        #expect(short.height == 28 && short.width > 60 && short.width < 200)
        let long = cursor.layOut(String(repeating: "word ", count: 400))
        #expect(long.width > 250 && long.width <= 324 && long.height > 60 && long.height <= 292, "wrapped at 300 pt, fourteen lines at most")
    }
}

/// The events are handed to it, never posted, and it listens to nothing here. A new event has the modifiers that are held on
/// this Mac's keyboard at the moment, so they are taken off.
@MainActor @Suite struct UserMonitorTests {
    private let monitor = UserMonitor()

    private func event(_ type: CGEventType, x: Double = 0, his: Bool = false) throws -> NSEvent {
        let event = try #require(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: x, y: 0), mouseButton: .left))
        event.flags = []
        if his { event.setIntegerValueField(.eventSourceUserData, value: NativeInput.tag) }
        return try #require(NSEvent(cgEvent: event))
    }

    private func key(_ code: CGKeyCode, his: Bool = false) throws -> NSEvent {
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true))
        event.flags = []
        if his { event.setIntegerValueField(.eventSourceUserData, value: NativeInput.tag) }
        return try #require(NSEvent(cgEvent: event))
    }

    @Test func whatTheUserDoesIsToldFromWhatHeDoesHimself() throws {
        for event in [try event(.mouseMoved), try event(.leftMouseDown, his: true), try event(.mouseMoved, x: 90, his: true)] { monitor.saw(event, elsewhere: true) }
        #expect(monitor.user == HandsUser())
        for x in [91.0, 89, 92, 90, 88, 90] { monitor.saw(try event(.mouseMoved, x: x), elsewhere: true) }
        #expect(monitor.user.last == nil, "a mouse that only trembles, where he has left the pointer")

        for x in [89.0, 88, 87, 86] { monitor.saw(try event(.mouseMoved, x: x), elsewhere: true) }
        #expect(abs(monitor.user.last?.timeIntervalSinceNow ?? 9) < 5, "a careful hand, a point at a time")
        monitor.saw(try event(.leftMouseDragged, x: 200), elsewhere: true)
        #expect(monitor.user.acts == 0, "a pointer on its way changes nothing on the screen")
        monitor.saw(try key(0, his: true), elsewhere: true)
        #expect(monitor.user.acts == 0)
        for event in [try event(.leftMouseDown), try event(.rightMouseDown), try key(0)] { monitor.saw(event, elsewhere: true) }
        #expect(monitor.user.acts == 3)
        monitor.saw(try event(.leftMouseDown), elsewhere: false)
        #expect(monitor.user.acts == 3, "a click on the island is an answer to him")
    }

    @Test func theKeysOfAYesAreToldFromTheRest() throws {
        func press(_ code: CGKeyCode, _ flags: CGEventFlags, _ type: CGEventType = .keyDown) throws -> NSEvent {
            let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true))
            (event.type, event.flags) = (type, flags)
            return try #require(NSEvent(cgEvent: event))
        }
        monitor.saw(try press(55, .maskCommand, .flagsChanged), elsewhere: true)
        monitor.saw(try press(36, .maskCommand), elsewhere: true)
        #expect(monitor.user.acts == 2 && monitor.user.signs == 2)
        monitor.saw(try press(55, [], .flagsChanged), elsewhere: true)
        #expect(monitor.user.acts == 2, "let go of")
        for flags: CGEventFlags in [[], [.maskCommand, .maskShift]] { monitor.saw(try press(36, flags), elsewhere: true) }
        monitor.saw(try press(9, .maskCommand), elsewhere: true)
        #expect(monitor.user.acts == 5 && monitor.user.signs == 2, "a Return, ⇧⌘↩ and ⌘V do something")
    }

    /// The system can hand his keys to himself, though none of his windows has the keyboard.
    @Test func whereHisOwnKeysGotToIsSeen() throws {
        monitor.saw(try key(0), elsewhere: false)
        monitor.saw(try event(.leftMouseDown, his: true), elsewhere: false)
        #expect(monitor.keys == UserMonitor.Keys(), "the user's own, and a click")
        monitor.saw(try key(0, his: true), elsewhere: true)
        monitor.saw(try key(0, his: true), elsewhere: false)
        monitor.saw(try key(0, his: true), elsewhere: false)
        #expect(monitor.keys == UserMonitor.Keys(arrived: 1, lost: 2) && monitor.user.acts == 0)
    }

    /// Whoever writes is still at it. Return, Tab, Esc and a shortcut end that or go elsewhere.
    @Test func whatIsWrittenIsToldFromOtherKeys() throws {
        for code: CGKeyCode in [0, 49, 51, 123] { monitor.saw(try key(code), elsewhere: true) }   // a, a space, one letter back, an arrow
        #expect(monitor.user.letters == 4 && monitor.user.acts == 4)
        for code: CGKeyCode in [36, 76, 48, 53] { monitor.saw(try key(code), elsewhere: true) }
        #expect(monitor.user.letters == 4 && monitor.user.acts == 8)
        #expect(!UserMonitor.writes(keyCode: 9, modifiers: .command) && !UserMonitor.writes(keyCode: 0, modifiers: .control))
        #expect(UserMonitor.writes(keyCode: 0, modifiers: [.shift, .option, .capsLock]), "on many keyboards an @ needs ⌥")
        monitor.saw(try event(.leftMouseDown), elsewhere: true)
        #expect(monitor.user.letters == 4 && monitor.user.clicks == 1)
    }

    /// AppKit tells of fingers laid down on the trackpad and lifted again, and nothing has scrolled.
    @Test func fingersThatOnlyRestScrollNothing() throws {
        func scroll(_ distance: Int32) throws -> NSEvent {
            let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: distance, wheel2: 0, wheel3: 0))
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            return try #require(NSEvent(cgEvent: event))
        }
        monitor.saw(try scroll(0), elsewhere: true)
        #expect(monitor.user == HandsUser())
        monitor.saw(try scroll(-3), elsewhere: true)
        #expect(monitor.user.acts == 1 && monitor.user.scrolls == 1 && monitor.user.last != nil)
    }

    @Test func aRightClickIsToldFromALeftOne() throws {
        let control = try event(.leftMouseDown)
        control.cgEvent?.flags = .maskControl
        let held = try #require(control.cgEvent.flatMap(NSEvent.init(cgEvent:)))
        for (click, right) in [(try event(.leftMouseDown), false), (try event(.rightMouseDown), true), (try event(.leftMouseDown), false), (held, true)] {
            monitor.saw(click, elsewhere: true)
            #expect(monitor.user.right == right)
        }
        #expect(monitor.user.clicks == 4 && monitor.user.scrolls == 0)
    }

    /// The system keeps ⌘Tab to itself, and all that anyone else sees of it is the ⌘.
    @Test func goingToAnotherAppByKeyIsSeenByTheKeyThatIsHeld() throws {
        func modifiers(_ flags: CGEventFlags) throws -> NSEvent {
            let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 55, keyDown: true))
            (event.type, event.flags) = (.flagsChanged, flags)
            return try #require(NSEvent(cgEvent: event))
        }
        monitor.saw(try modifiers(.maskShift), elsewhere: true)
        #expect(monitor.user.acts == 0, "a capital letter")
        monitor.saw(try modifiers(.maskCommand), elsewhere: true)
        #expect(monitor.user.acts == 1 && monitor.user.clicks == 0)
        monitor.saw(try modifiers([]), elsewhere: true)
        #expect(monitor.user.acts == 1, "letting go of it is nothing more")
        monitor.saw(try modifiers(.maskCommand), elsewhere: true)
        #expect(monitor.user.acts == 2 && monitor.user.letters == 0)
        monitor.saw(try modifiers([.maskCommand, .maskAlternate]), elsewhere: true)
        #expect(monitor.user.acts == 3 && monitor.user.letters == 1, "⌥ alone may be on its way to an @")
    }

    @Test func onlyAPlainEscCounts() {
        func counts(_ keyCode: UInt16 = 53, _ modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false) -> Bool {
            UserMonitor.counts(keyCode: keyCode, modifiers: modifiers, isRepeat: isRepeat)
        }
        #expect(counts())
        #expect(counts(53, [.capsLock, .function, .numericPad]), "Caps Lock being on changes nothing")
        #expect(!counts(53, .command), "⌘⎋ answers a question; it does not stop the task")
        #expect(!counts(53, .shift) && !counts(53, .option) && !counts(53, .control))
        #expect(!counts(isRepeat: true), "a held key is one press")
        #expect(!counts(36) && !counts(49))
    }
}
