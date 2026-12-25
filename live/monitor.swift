import AppKit

// What an event monitor is told of somebody else's clicks, keys and moves: whether the CGEvent is there, and where each of
// them says it was. An accessory app like Tishka, so it is told what he is told. A line on its input becomes a heading, and
// the end of its input ends it.

setvbuf(stdout, nil, _IONBF, 0)
guard ProcessInfo.processInfo.environment["CI"] == "true" else { print("only on a machine that nobody uses"); exit(1) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let began = Date()
let kinds: [NSEvent.EventType: String] = [
    .leftMouseDown: "left down", .leftMouseUp: "left up", .rightMouseDown: "right down", .rightMouseUp: "right up", .mouseMoved: "moved",
    .leftMouseDragged: "dragged", .scrollWheel: "scroll", .keyDown: "key down", .keyUp: "key up", .flagsChanged: "flags",
]
let pointing: Set<NSEvent.EventType> = [.mouseMoved, .leftMouseDragged, .scrollWheel]

func say(_ words: String) { print(String(format: "%8.3f  ", Date().timeIntervalSince(began)) + words) }
func at(_ p: CGPoint?) -> String { p.map { "\(Int($0.x.rounded())),\(Int($0.y.rounded()))" } ?? "nil" }
/// AppKit counts from the bottom, events from the top.
func turned(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: CGDisplayBounds(CGMainDisplayID()).height - p.y) }

let watching = NSEvent.addGlobalMonitorForEvents(matching: kinds.keys.reduce(into: []) { $0.insert(NSEvent.EventTypeMask(type: $1)) }) { e in
    let cg = e.cgEvent
    var words = "\(kinds[e.type] ?? "?")  cgEvent \(cg == nil ? "NIL" : at(cg?.location))  tag \(cg.map { String($0.getIntegerValueField(.eventSourceUserData), radix: 16) } ?? "-")"
    words += "  inWindow \(at(turned(e.locationInWindow)))  mouseLocation \(at(turned(NSEvent.mouseLocation)))  pointer \(at(CGEvent(source: nil)?.location))  window \(e.windowNumber)"
    if pointing.contains(e.type) {
        words += "  delta \(e.deltaX),\(e.deltaY)  cgDelta \(cg.map { "\($0.getIntegerValueField(.mouseEventDeltaX)),\($0.getIntegerValueField(.mouseEventDeltaY))" } ?? "-")"
    }
    if [.keyDown, .keyUp, .flagsChanged].contains(e.type) { words += "  key \(e.keyCode)  modifiers \(String(e.modifierFlags.rawValue, radix: 16))" }
    say(words)
}
DispatchQueue.global().async {
    while let line = readLine() { DispatchQueue.main.async { say("## " + line) } }
    DispatchQueue.main.async { exit(0) }
}
say("watching: \(watching != nil), trusted: \(AXIsProcessTrusted())")
app.run()
