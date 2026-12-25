import AppKit
import ApplicationServices

// What a Mac of GitHub's lets a program do. Nothing here is about anybody's own machine.
setvbuf(stdout, nil, _IONBF, 0)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
func copy(_ e: AXUIElement, _ a: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
func spin(_ s: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: s)) }
func front() -> String { NSWorkspace.shared.frontmostApplication?.localizedName ?? "none" }

print("accessibility \(AXIsProcessTrusted()) screen \(CGPreflightScreenCaptureAccess()) post \(CGPreflightPostEventAccess()) listen \(CGPreflightListenEventAccess())")
let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
print("session locked \(session["CGSSessionScreenIsLocked"] ?? "no") console \(session["kCGSSessionOnConsoleKey"] ?? "?") asleep \(CGDisplayIsAsleep(CGMainDisplayID())) bounds \(CGDisplayBounds(CGMainDisplayID())) screens \(NSScreen.screens.map(\.frame)) scale \(NSScreen.main?.backingScaleFactor ?? 0)")
print("front \(front())")
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
for w in windows { print("  window \(w["kCGWindowOwnerName"] ?? "?") layer \(w["kCGWindowLayer"] ?? "?") \(w["kCGWindowBounds"] ?? "")".replacingOccurrences(of: "\n", with: " ")) }

var seen: [String] = []
let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .flagsChanged, .mouseMoved]) { seen.append("\($0.type.rawValue)/\($0.keyCodeIfAny)/\($0.modifierFlags.rawValue)") }
extension NSEvent { var keyCodeIfAny: Int { type == .keyDown || type == .flagsChanged ? Int(keyCode) : -1 } }

CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: 300, y: 300), mouseButton: .left)?.post(tap: .cghidEventTap)
spin(0.3)
print("pointer after a posted move: \(CGEvent(source: nil)?.location ?? .zero)")

let file = FileManager.default.temporaryDirectory.appendingPathComponent("probe.txt")
try? "".write(to: file, atomically: true, encoding: .utf8)
var opened: NSRunningApplication?
NSWorkspace.shared.open([file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration()) { a, e in opened = a; if let e { print("open failed \(e)") } }
for _ in 0..<60 where front() != "TextEdit" { spin(0.25) }
spin(1)
print("front after opening TextEdit: \(front())")
for c in "hello" {
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
        var u = Array(String(c).utf16); e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: &u)
        e?.post(tap: .cghidEventTap)
    }
    spin(0.03)
}
spin(0.5)
for down in [true, false] {   // ⌘A as he sends it
    let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down); e?.flags = .maskCommand; e?.post(tap: .cghidEventTap)
}
spin(0.5)
if let opened {
    let ax = AXUIElementCreateApplication(opened.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 3)
    let focused = copy(ax, kAXFocusedUIElementAttribute)
    if let focused { let e = focused as! AXUIElement; print("focused \(copy(e, kAXRoleAttribute) ?? "?" as CFString) value \(copy(e, kAXValueAttribute) ?? "?" as CFString) selected \(copy(e, kAXSelectedTextAttribute) ?? "?" as CFString)") } else { print("no focused element") }
    print("windows \((copy(ax, kAXWindowsAttribute) as? [AXUIElement])?.count ?? -1)")
}
print("the global monitor saw \(seen.count): \(seen.suffix(30))")
exit(0)
