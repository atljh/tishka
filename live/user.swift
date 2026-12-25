import AppKit
import ApplicationServices

// The person at the Mac, for a live run on a machine that nobody sits at: keys and clicks as hardware sends them,
// without the tag that Tishka puts on his own, and a look at what the apps really show afterwards.
//
//   user front | key cmd+a | type "text" | click x y [right] | move x y | wiggle seconds | scroll x y lines
//   user windows [owner] | tree app [depth] | value app | find app role name | press app role name | trusted

setvbuf(stdout, nil, _IONBF, 0)
let args = Array(CommandLine.arguments.dropFirst())
func arg(_ n: Int) -> String { args.count > n ? args[n] : "" }
func pause(_ s: Double) { usleep(UInt32(s * 1_000_000)) }
func fail(_ why: String) -> Never { FileHandle.standardError.write(Data((why + "\n").utf8)); exit(1) }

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

func type(_ text: String) {
    for c in text {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
            let units = Array(String(c).utf16)
            e?.flags = []
            e?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            e?.post(tap: .cghidEventTap)
        }
        pause(0.02)
    }
}

func mouse(_ kind: CGEventType, _ at: CGPoint, _ button: CGMouseButton = .left) {
    CGEvent(mouseEventSource: source, mouseType: kind, mouseCursorPosition: at, mouseButton: button)?.post(tap: .cghidEventTap)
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
    let value = copy(e, kAXValueAttribute).map { "\($0)".replacingOccurrences(of: "\n", with: "\\n").prefix(300) }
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
func find(_ root: AXUIElement, _ role: String, _ name: String) -> AXUIElement? {
    var found: AXUIElement?
    _ = walk(root, 0, 40) { e, _ in
        guard role == "*" || string(e, kAXRoleAttribute) == role, name.isEmpty || names(e).contains(where: { $0.localizedCaseInsensitiveContains(name) }) else { return false }
        found = e
        return true
    }
    return found
}

switch arg(0) {
case "trusted": print(AXIsProcessTrusted(), CGPreflightScreenCaptureAccess())
case "modes":
    let all = CGDisplayCopyAllDisplayModes(CGMainDisplayID(), [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary) as? [CGDisplayMode] ?? []
    print(Set(all.map { "\($0.width)x\($0.height)@\($0.pixelWidth / max(1, $0.width))" }).sorted().joined(separator: " "))
    print("motion reduced:", NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
case "mode":
    let all = CGDisplayCopyAllDisplayModes(CGMainDisplayID(), [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary) as? [CGDisplayMode] ?? []
    guard let mode = all.filter({ $0.width == Int(arg(1)) && $0.height == Int(arg(2)) }).max(by: { $0.pixelWidth < $1.pixelWidth }) else { fail("no such mode") }
    var change: CGDisplayConfigRef?
    CGBeginDisplayConfiguration(&change)
    CGConfigureDisplayWithDisplayMode(change, CGMainDisplayID(), mode, nil)
    print(CGCompleteDisplayConfiguration(change, .permanently) == .success)
case "front": print(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none")
case "key": args.dropFirst().forEach { press($0); pause(0.05) }
case "type": type(arg(1))
case "move": mouse(.mouseMoved, CGPoint(x: Double(arg(1)) ?? 0, y: Double(arg(2)) ?? 0))
case "wiggle":
    let start = CGEvent(source: nil)?.location ?? .zero
    for n in 0..<Int((Double(arg(1)) ?? 1) / 0.03) { mouse(.mouseMoved, CGPoint(x: start.x + 30 * sin(Double(n) / 4), y: start.y + 10 * cos(Double(n) / 4))); pause(0.03) }
case "click":
    let at = CGPoint(x: Double(arg(1)) ?? 0, y: Double(arg(2)) ?? 0), right = arg(3) == "right"
    mouse(.mouseMoved, at); pause(0.15)
    mouse(right ? .rightMouseDown : .leftMouseDown, at, right ? .right : .left); pause(0.05)
    mouse(right ? .rightMouseUp : .leftMouseUp, at, right ? .right : .left)
case "scroll":
    mouse(.mouseMoved, CGPoint(x: Double(arg(1)) ?? 0, y: Double(arg(2)) ?? 0)); pause(0.05)
    CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 1, wheel1: Int32(arg(3)) ?? -3, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
case "windows":
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in all where arg(1).isEmpty || (w["kCGWindowOwnerName"] as? String)?.lowercased() == arg(1).lowercased() {
        let b = w["kCGWindowBounds"] as? [String: Double] ?? [:]
        print("\(w["kCGWindowOwnerName"] ?? "?")\t\(w["kCGWindowLayer"] ?? "?")\t\(Int(b["X"] ?? 0)),\(Int(b["Y"] ?? 0)) \(Int(b["Width"] ?? 0))x\(Int(b["Height"] ?? 0))\talpha \(w["kCGWindowAlpha"] ?? "?")\t\(w["kCGWindowName"] ?? "")")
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
case "find", "press":
    guard let e = find(app(arg(1)).0, arg(2), arg(3)) else { fail("no \(arg(2)) \(arg(3)) in \(arg(1))") }
    if arg(0) == "press" { print(AXUIElementPerformAction(e, kAXPressAction as CFString).rawValue) } else {
        let f = frame(e) ?? .zero
        print("\(Int(f.midX)) \(Int(f.midY))\t\(line(e))")
    }
default: fail("what?")
}
