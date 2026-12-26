import AppKit
import SwiftUI

// How long after a field has got the keyboard does AppKit's password autofill ask for its neighbours, and where does it throw?
// One condition a process: the exception ends it. usage: probe <how> <times>
nonisolated(unsafe) var began = ContinuousClock.now
nonisolated(unsafe) var asked: [Double] = []
nonisolated(unsafe) var out = 0
final class Field: NSTextField {
    private func note() { let d = began.duration(to: .now); asked.append(Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15); if window?.isVisible != true { out += 1 } }
    override var nextValidKeyView: NSView? { note(); return super.nextValidKeyView }
    override var previousValidKeyView: NSView? { note(); return super.previousValidKeyView }
}
struct Row: NSViewRepresentable {
    let field: Field
    func makeNSView(context: Context) -> Field { field }
    func updateNSView(_ view: Field, context: Context) {}
}
if CommandLine.arguments.contains("--off") { UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicsEnabled": false]) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()
let how = CommandLine.arguments.dropFirst().first ?? "plain", times = Int(CommandLine.arguments.dropFirst(2).first ?? "1") ?? 1
let shows = CommandLine.arguments.contains("--on-screen")   // on a machine where nobody looks
func turn(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
var kept: [NSWindow] = []
for n in 0..<times {
    if n == times / 2, CommandLine.arguments.contains("--off-late") { print("| off now, asked so far \(asked.count) |", terminator: " "); UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicsEnabled": false]) }
    let window = NSPanel(contentRect: NSRect(x: shows ? 100 : -4000, y: shows ? 100 : -4000, width: 300, height: 200), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: n % 2 == 0)
    window.isReleasedWhenClosed = false
    let field = Field(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
    if how.contains("swiftui") {
        window.contentView = NSHostingView(rootView: VStack { Button("One") {}; Row(field: field).frame(width: 200, height: 24); Button("Two") {} })
    } else {
        window.contentView!.addSubview(field)
        if how.contains("others") {
            for y in [50, 80] { window.contentView!.addSubview(NSTextField(frame: NSRect(x: 10, y: y, width: 200, height: 24))) }
            window.contentView!.addSubview(NSSecureTextField(frame: NSRect(x: 10, y: 110, width: 200, height: 24)))
            window.contentView!.addSubview(NSButton(title: "Press", target: nil, action: nil))
        }
    }
    window.contentView!.layoutSubtreeIfNeeded()
    if shows, !how.contains("never") { window.orderFrontRegardless(); turn(0.02) }
    began = .now
    window.makeFirstResponder(field)
    if how.contains("out") { window.orderOut(nil) }
    if how.contains("close") { window.close() }
    if how.contains("gone") { field.removeFromSuperview() }
    if how.contains("empty") { window.contentView = nil }
    turn(how.contains("slow") ? 0.5 : 0.03)
    if how.contains("later") { window.orderOut(nil); turn(0.03) }
    window.orderOut(nil)
    if how.contains("kept") { kept.append(window) }
    print("\(n)", terminator: " ")
    fflush(stdout)
}
turn(1)
print("\n\(how): alive after \(times); asked \(asked.count) times, off the screen \(out); ms after the focus: \(asked.prefix(6).map { Int($0) }) … \(asked.suffix(4).map { Int($0) })")
