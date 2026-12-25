import AppKit
import ApplicationServices
import Metal
import ScreenCaptureKit

// The person at the Mac, for a live run on a machine that nobody sits at: keys and clicks as hardware sends them,
// without the tag that Tishka puts on his own (unless LIVE_TAG is set), and a look at what the apps really show afterwards.
//
//   user front | key cmd+a | type "text" [seconds a letter] | click x y [right] | down x y [right] | up x y [right] | move x y | glide x y [seconds]
//   user wiggle seconds | crawl points | drag x y x y | scroll x y lines | held
//   user windows [owner] | tree app [depth] | value app | focus app | keyboard | find app role name | press app role name | at x y [press]
//   user watch app | selected app | trusted | modes | mode width height | display | backdrop | cover x y width height | place app x y width height
//   user film file | frames folder

setvbuf(stdout, nil, _IONBF, 0)
let args = Array(CommandLine.arguments.dropFirst())
func arg(_ n: Int) -> String { args.count > n ? args[n] : "" }
func number(_ n: Int, _ usual: Double = 0) -> Double { Double(arg(n)) ?? usual }
func pause(_ s: Double) { usleep(UInt32(s * 1_000_000)) }
func fail(_ why: String) -> Never { FileHandle.standardError.write(Data((why + "\n").utf8)); exit(1) }
guard ProcessInfo.processInfo.environment["CI"] == "true" else { fail("only on a machine that nobody uses") }

// MARK: Keys

let codes: [String: CGKeyCode] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
    "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46, "return": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53,
    "left": 123, "right": 124, "down": 125, "up": 126, ",": 43,
]
let modifiers: [String: (code: CGKeyCode, flag: CGEventFlags)] = [
    "cmd": (55, .maskCommand), "shift": (56, .maskShift), "alt": (58, .maskAlternate), "ctrl": (59, .maskControl),
]
let source = CGEventSource(stateID: .hidSystemState)
/// What Tishka puts on his own events, for a look at which of them still carry it when they arrive.
let tag: Int64 = ProcessInfo.processInfo.environment["LIVE_TAG"] == nil ? 0 : 0x5453_484B

/// A modifier goes down as an event of its own, as it does on a keyboard.
func press(_ combo: String) {
    let parts = combo.lowercased().split(separator: "+").map(String.init)
    let held = parts.dropLast().compactMap { modifiers[$0] }
    guard let name = parts.last, let code = codes[name] else { fail("no key \(combo)") }
    var flags: CGEventFlags = []
    for m in held {
        flags.insert(m.flag)
        let e = CGEvent(keyboardEventSource: source, virtualKey: m.code, keyDown: true); e?.type = .flagsChanged; e?.flags = flags; e?.post(tap: .cghidEventTap)
        pause(0.02)
    }
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down); e?.flags = flags; e?.post(tap: .cghidEventTap)
        pause(0.03)
    }
    for m in held.reversed() {
        flags.remove(m.flag)
        let e = CGEvent(keyboardEventSource: source, virtualKey: m.code, keyDown: false); e?.type = .flagsChanged; e?.flags = flags; e?.post(tap: .cghidEventTap)
        pause(0.02)
    }
}

func type(_ text: String, _ each: Double) {
    for c in text {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
            let units = Array(String(c).utf16)
            e?.flags = []
            e?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            e?.post(tap: .cghidEventTap)
        }
        pause(each)
    }
}

var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }

/// With how far it went, as a mouse says it: an event made by hand has none.
func mouse(_ kind: CGEventType, _ at: CGPoint, _ button: CGMouseButton = .left) {
    let e = CGEvent(mouseEventSource: source, mouseType: kind, mouseCursorPosition: at, mouseButton: button), from = pointer
    e?.setIntegerValueField(.mouseEventDeltaX, value: Int64((at.x - from.x).rounded()))
    e?.setIntegerValueField(.mouseEventDeltaY, value: Int64((at.y - from.y).rounded()))
    if tag != 0 { e?.setIntegerValueField(.eventSourceUserData, value: tag) }
    e?.post(tap: .cghidEventTap)
}

/// From where the pointer is, slow at both ends, as a hand moves it.
func glide(to: CGPoint, _ seconds: Double, _ kind: CGEventType = .mouseMoved) {
    let from = pointer, steps = max(1, Int(seconds / 0.016))
    for n in 1...steps {
        let t = Double(n) / Double(steps), part = t * t * (3 - 2 * t)
        mouse(kind, CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part))
        pause(0.016)
    }
}

// MARK: Looking

func copy(_ e: AXUIElement, _ a: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
func string(_ e: AXUIElement, _ a: String) -> String? { copy(e, a) as? String }
func frame(_ e: AXUIElement) -> CGRect? {
    guard let p = copy(e, kAXPositionAttribute), let s = copy(e, kAXSizeAttribute) else { return nil }
    var at = CGPoint.zero, size = CGSize.zero
    AXValueGetValue(p as! AXValue, .cgPoint, &at); AXValueGetValue(s as! AXValue, .cgSize, &size)
    return CGRect(origin: at, size: size)
}
func app(_ name: String) -> (AXUIElement, NSRunningApplication) {
    guard let found = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName?.lowercased() == name.lowercased() || $0.bundleIdentifier?.lowercased() == name.lowercased()
        || $0.executableURL?.lastPathComponent.lowercased() == name.lowercased() }) else { fail("\(name) is not running") }
    let e = AXUIElementCreateApplication(found.processIdentifier)
    AXUIElementSetMessagingTimeout(e, 3)
    return (e, found)
}
func line(_ e: AXUIElement) -> String {
    let f = frame(e) ?? .zero
    let value = copy(e, kAXValueAttribute).map { "\($0)".replacingOccurrences(of: "\n", with: "\\n").prefix(600) }
    var settable = DarwinBoolean(false)
    AXUIElementIsAttributeSettable(e, kAXValueAttribute as CFString, &settable)
    let url = (copy(e, kAXURLAttribute) as? URL).map { " url=\($0.scheme ?? "?")" } ?? ""
    return "\(string(e, kAXRoleAttribute) ?? "?")/\(string(e, kAXSubroleAttribute) ?? "-") title=\(string(e, kAXTitleAttribute) ?? "-") desc=\(string(e, kAXDescriptionAttribute) ?? "-") value=\(value.map(String.init) ?? "-")\(settable.boolValue ? " (settable)" : "")\(url) @\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))"
}
var walked = 0
func walk(_ e: AXUIElement, _ depth: Int, _ most: Int, _ each: (AXUIElement, Int) -> Bool) -> Bool {
    walked += 1
    guard walked < 6000 else { return true }
    if each(e, depth) { return true }
    guard depth < most else { return false }
    for child in copy(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] where walk(child, depth + 1, most, each) { return true }
    return false
}
func names(_ e: AXUIElement) -> [String] { [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXPlaceholderValueAttribute].compactMap { string(e, $0) } }
/// The one that is called exactly that, or else the first whose name has it in it: "Edit" is no "TextEdit".
func find(_ root: AXUIElement, _ role: String, _ name: String) -> AXUIElement? {
    var found: AXUIElement?, like: AXUIElement?
    _ = walk(root, 0, 40) { e, _ in
        guard role == "*" || string(e, kAXRoleAttribute) == role else { return false }
        let names = names(e)
        if name.isEmpty || names.contains(where: { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }) { found = e; return true }
        if like == nil, names.contains(where: { $0.localizedCaseInsensitiveContains(name) }) { like = e }
        return false
    }
    return found ?? like
}

// MARK: Filming

/// ScreenCaptureKit puts an item into the menu bar on the main queue, and that has to be the main thread's: after `dispatchMain` it is not.
func serve() {
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
}

/// The main display as a film, until SIGINT.
final class Film: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    private var stream: SCStream?

    func begin(_ path: String) async throws {
        let (filter, configuration) = try await Film.view()
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        configuration.queueDepth = 8
        let file = SCRecordingOutputConfiguration()
        file.outputURL = URL(fileURLWithPath: path)
        file.outputFileType = .mp4
        file.videoCodecType = .h264
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addRecordingOutput(SCRecordingOutput(configuration: file, delegate: self))
        try await stream.startCapture()
        self.stream = stream
    }

    static func view() async throws -> (SCContentFilter, SCStreamConfiguration) {
        let displays = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true).displays
        guard let display = displays.first(where: { $0.displayID == CGMainDisplayID() }) else { fail("no display") }
        let configuration = SCStreamConfiguration()
        (configuration.width, configuration.height, configuration.showsCursor) = (display.width, display.height, true)
        return (SCContentFilter(display: display, excludingWindows: []), configuration)
    }

    func end() { Task { do { try await stream?.stopCapture() } catch { fail("it would not stop: \(error)") } } }
    func recordingOutputDidStartRecording(_ output: SCRecordingOutput) { print("filming") }
    func recordingOutputDidFinishRecording(_ output: SCRecordingOutput) {
        print("filmed \(output.recordedDuration.seconds) s, \(output.recordedFileSize) bytes")
        exit(0)
    }
    func recordingOutput(_ output: SCRecordingOutput, didFailWithError error: any Error) { fail("no film: \(error)") }
    func stream(_ stream: SCStream, didStopWithError error: any Error) { fail("the stream stopped: \(error)") }
}

switch arg(0) {
case "trusted": print(AXIsProcessTrusted(), CGPreflightScreenCaptureAccess())
case "modes":
    let all = CGDisplayCopyAllDisplayModes(CGMainDisplayID(), [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary) as? [CGDisplayMode] ?? []
    print(Set(all.map { "\($0.width)x\($0.height)@\($0.pixelWidth / max(1, $0.width))" }).sorted().joined(separator: " "))
    print("motion reduced:", NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "GPU:", MTLCreateSystemDefaultDevice()?.name ?? "none")
case "display": print(Int(CGDisplayBounds(CGMainDisplayID()).width))
case "mode":
    let all = CGDisplayCopyAllDisplayModes(CGMainDisplayID(), [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary) as? [CGDisplayMode] ?? []
    guard let mode = all.filter({ $0.width == Int(arg(1)) && $0.height == Int(arg(2)) }).max(by: { $0.pixelWidth < $1.pixelWidth }) else { fail("no such mode") }
    var change: CGDisplayConfigRef?
    CGBeginDisplayConfiguration(&change)
    CGConfigureDisplayWithDisplayMode(change, CGMainDisplayID(), mode, nil)
    print(CGCompleteDisplayConfiguration(change, .permanently) == .success)
case "front": print(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none")
case "key":
    var at = 0.0
    args.dropFirst().forEach { at = Date().timeIntervalSince1970; press($0); pause(0.05) }
    print(at)   // when the last of them went down
case "type": type(arg(1), number(2, 0.02))
case "move": mouse(.mouseMoved, CGPoint(x: number(1), y: number(2)))
case "glide": glide(to: CGPoint(x: number(1), y: number(2)), number(3, 0.6))
case "crawl":   // one point at a time
    for _ in 0..<Int(number(1)) { let at = pointer; mouse(.mouseMoved, CGPoint(x: at.x + 1, y: at.y)); pause(0.04) }
case "wiggle":
    let start = pointer
    for n in 0..<Int(number(1, 1) / 0.03) { mouse(.mouseMoved, CGPoint(x: start.x + 30 * sin(Double(n) / 4), y: start.y + 10 * cos(Double(n) / 4))); pause(0.03) }
case "drag":
    let from = CGPoint(x: number(1), y: number(2)), to = CGPoint(x: number(3), y: number(4))
    mouse(.mouseMoved, from); pause(0.15); mouse(.leftMouseDown, from); pause(0.05)
    glide(to: to, 0.5, .leftMouseDragged); mouse(.leftMouseUp, to)
case "held":   // what the system takes for pressed
    let keys = (0..<128).filter { CGEventSource.keyState(.combinedSessionState, key: CGKeyCode($0)) }
    let buttons = [CGMouseButton.left, .right, .center].filter { CGEventSource.buttonState(.combinedSessionState, button: $0) }.map(\.rawValue)
    print("keys \(keys) buttons \(buttons) modifiers \(NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue)")
case "backdrop":   // the desktop is black on those machines: something quiet behind the windows of a film, until it is killed
    let me = NSApplication.shared, view = NSView(), colours = CAGradientLayer()
    me.setActivationPolicy(.accessory)
    let window = NSWindow(contentRect: NSScreen.screens[0].frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) + 1)
    window.ignoresMouseEvents = true
    window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    colours.colors = [NSColor(srgbRed: 0.66, green: 0.76, blue: 0.87, alpha: 1).cgColor, NSColor(srgbRed: 0.36, green: 0.46, blue: 0.66, alpha: 1).cgColor]
    (colours.startPoint, colours.endPoint) = (CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 0))
    view.layer = colours
    view.wantsLayer = true
    window.contentView = view
    window.orderFrontRegardless()
    me.run()
case "cover":   // something of another app's that lies over the others, until it is killed
    let me = NSApplication.shared, height = NSScreen.screens[0].frame.height
    me.setActivationPolicy(.accessory)
    let window = NSPanel(contentRect: NSRect(x: number(1), y: height - number(2) - number(4), width: number(3), height: number(4)), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.level = .floating
    window.backgroundColor = .systemOrange
    window.orderFrontRegardless()
    me.run()
case "selected":   // what is selected in the front window of an app, each by its name; in a sidebar too
    guard let window = copy(app(arg(1)).0, kAXMainWindowAttribute) else { fail("\(arg(1)) has no window") }
    var chosen: [String] = []
    func add(_ e: AXUIElement) {
        var name = string(e, kAXTitleAttribute).flatMap { $0.isEmpty ? nil : $0 }
        if name == nil {   // a row has none: the first text in it
            _ = walk(e, 0, 6) { inner, _ in
                if ["AXTextField", "AXStaticText"].contains(string(inner, kAXRoleAttribute)) { name = string(inner, kAXValueAttribute) }
                return name != nil
            }
        }
        if let name, !chosen.contains(name) { chosen.append(name) }
    }
    _ = walk(window as! AXUIElement, 0, 14) { e, _ in
        for a in [kAXSelectedRowsAttribute, kAXSelectedChildrenAttribute] { (copy(e, a) as? [AXUIElement] ?? []).forEach(add) }
        return false
    }
    chosen.forEach { print($0) }
case "place":
    guard let window = copy(app(arg(1)).0, kAXMainWindowAttribute) else { fail("\(arg(1)) has no window") }
    var at = CGPoint(x: number(2), y: number(3)), size = CGSize(width: number(4), height: number(5))
    for _ in 0..<2 {   // the first size is cut to the display from where the window was
        AXUIElementSetAttributeValue(window as! AXUIElement, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &at)!)
        AXUIElementSetAttributeValue(window as! AXUIElement, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
    }
    print(line(window as! AXUIElement))
case "film":
    let film = Film()
    signal(SIGINT, SIG_IGN)
    let stop = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
    stop.setEventHandler { film.end() }
    stop.resume()
    Task { do { try await film.begin(arg(1)) } catch { fail("no film: \(error)") } }
    withExtendedLifetime((film, stop), serve)
case "frames":   // should the film not work: pictures, each named after its moment in milliseconds, until it is killed
    Task {
        do {
            let (filter, configuration) = try await Film.view()
            while true {
                let began = Date(), image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
                let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
                try jpeg?.write(to: URL(fileURLWithPath: arg(1)).appendingPathComponent("\(Int(began.timeIntervalSince1970 * 1000)).jpg"))
                try await Task.sleep(for: .seconds(max(0, 0.1 + began.timeIntervalSinceNow)))
            }
        } catch { fail("no pictures: \(error)") }
    }
    serve()
case "at":
    var hit: AXUIElement?
    AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(number(1)), Float(number(2)), &hit)
    guard let hit else { fail("nothing there") }
    print(line(hit))
    if arg(3) == "press" { print(AXUIElementPerformAction(hit, kAXPressAction as CFString).rawValue) }
case "click":
    let at = CGPoint(x: number(1), y: number(2)), right = arg(3) == "right"
    mouse(.mouseMoved, at); pause(0.15)
    mouse(right ? .rightMouseDown : .leftMouseDown, at, right ? .right : .left); pause(0.05)
    mouse(right ? .rightMouseUp : .leftMouseUp, at, right ? .right : .left)
case "down", "up":   // one half of a click, so that something can happen in between
    let at = CGPoint(x: number(1), y: number(2)), right = arg(3) == "right", down = args[0] == "down"
    if down { mouse(.mouseMoved, at); pause(0.15) }
    mouse(down ? (right ? .rightMouseDown : .leftMouseDown) : (right ? .rightMouseUp : .leftMouseUp), at, right ? .right : .left)
case "scroll":
    mouse(.mouseMoved, CGPoint(x: number(1), y: number(2))); pause(0.05)
    CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 1, wheel1: Int32(arg(3)) ?? -3, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
case "windows":
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in all where arg(1).isEmpty || (w["kCGWindowOwnerName"] as? String)?.lowercased() == arg(1).lowercased() {
        let b = w["kCGWindowBounds"] as? [String: Double] ?? [:]
        print("\(w["kCGWindowOwnerName"] ?? "?")\t\(w["kCGWindowLayer"] ?? "?")\t\(Int(b["X"] ?? 0)),\(Int(b["Y"] ?? 0)) \(Int(b["Width"] ?? 0))x\(Int(b["Height"] ?? 0))\talpha \(w["kCGWindowAlpha"] ?? "?")\t\(w["kCGWindowName"] ?? "")")
    }
case "watch":   // his questions as they come and go, with their moments: only his windows are read, and seldom, so that it costs him nothing
    let (e, running) = app(arg(1))
    var last: String?
    while kill(running.processIdentifier, 0) == 0 {
        var asks: String?, words: [String] = [], buttons = false
        walked = 0
        guard let windows = copy(e, kAXWindowsAttribute) as? [AXUIElement] else { pause(0.25); continue }   // too busy to say
        for window in windows {
            _ = walk(window, 0, 20) { e, _ in
                switch string(e, kAXRoleAttribute) {
                case "AXButton": buttons = buttons || names(e).contains("Allow")
                case "AXStaticText": if let text = string(e, kAXValueAttribute), text.contains("?") { words.append(text) }
                default: break
                }
                return false
            }
        }
        if buttons { asks = words.joined(separator: " | ").replacingOccurrences(of: "\n", with: " ") }
        if (asks == nil) != (last == nil) { print(Date().timeIntervalSince1970, asks.map { "asks \($0)" } ?? "quiet") }
        last = asks
        pause(0.25)
    }
case "tree":
    _ = walk(app(arg(1)).0, 0, Int(arg(2)) ?? 12) { e, depth in print(String(repeating: "  ", count: depth) + line(e)); return false }
case "value":
    let (e, _) = app(arg(1))
    guard let focused = copy(e, kAXFocusedUIElementAttribute) else { fail("nothing has the keyboard in \(arg(1))") }
    print(string(focused as! AXUIElement, kAXValueAttribute) ?? "")
case "focus":
    let (e, _) = app(arg(1))
    guard let focused = copy(e, kAXFocusedUIElementAttribute) else { fail("nothing has the keyboard in \(arg(1))") }
    print(line(focused as! AXUIElement))
case "keyboard":   // what has it by the system's own account, in whichever app
    guard let focused = copy(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute) else { fail("nothing has the keyboard") }
    var pid: pid_t = 0
    AXUIElementGetPid(focused as! AXUIElement, &pid)
    print("\(NSRunningApplication(processIdentifier: pid)?.localizedName ?? "?")\t\(line(focused as! AXUIElement))")
case "find", "press":
    guard let e = find(app(arg(1)).0, arg(2), arg(3)) else { fail("no \(arg(2)) \(arg(3)) in \(arg(1))") }
    if arg(0) == "press" { print(AXUIElementPerformAction(e, kAXPressAction as CFString).rawValue) } else {
        let f = frame(e) ?? .zero
        print("\(Int(f.midX)) \(Int(f.midY))\t\(line(e))")
    }
default: fail("what?")
}
