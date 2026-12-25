import AppKit
import SwiftUI

// Who takes the cursor out of a text field when its panel leaves the screen and comes back. Tells of every change of the
// first responder, with the way there when nobody or the window gets it.
//
//   focus [swiftui] [onscreen] [initial]

setvbuf(stdout, nil, _IONBF, 0)
guard ProcessInfo.processInfo.environment["CI"] == "true" else { print("only on a machine that nobody uses"); exit(1) }

var tells = false   // of whoever puts it back, too

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let done = super.makeFirstResponder(responder)
        print("   makeFirstResponder(\(responder.map { String(describing: type(of: $0)) } ?? "nil")) -> \(done)")
        if responder == nil || responder === self || tells { print(Thread.callStackSymbols.dropFirst(1).prefix(14).map { "      " + $0.split(separator: " ", maxSplits: 3).dropFirst(3).joined() }.joined(separator: "\n")) }
        return done
    }
}
final class Field: NSTextField {
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); print("   viewDidMoveToWindow \(window != nil)"); window?.makeFirstResponder(self); if CommandLine.arguments.contains("initial") { window?.initialFirstResponder = self } }
}
struct FieldView: NSViewRepresentable {
    func makeNSView(context: Context) -> Field { let f = Field(); f.isBordered = false; return f }
    func updateNSView(_ f: Field, context: Context) {}
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let swiftUI = CommandLine.arguments.contains("swiftui")
let panel = Panel(contentRect: CGRect(origin: CommandLine.arguments.contains("onscreen") ? CGPoint(x: 300, y: 300) : CGPoint(x: -5000, y: -5000), size: CGSize(width: 200, height: 40)), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
panel.becomesKeyOnlyIfNeeded = true
panel.hidesOnDeactivate = false
if swiftUI { panel.contentView = NSHostingView(rootView: FieldView().frame(width: 180, height: 24)) } else {
    let field = Field(); field.frame = CGRect(x: 0, y: 0, width: 200, height: 24); panel.contentView?.addSubview(field)
}
func say(_ what: String) {
    let first = panel.firstResponder
    print("\(what): key=\(panel.isKeyWindow) visible=\(panel.isVisible) first=\(first.map { String(describing: type(of: $0)) } ?? "nil") editor=\((first as? NSTextView)?.isFieldEditor == true)")
}
func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
after(0.1) { panel.orderFrontRegardless(); panel.makeKey(); say("shown") }
after(0.5) { say("shown, later"); panel.orderOut(nil); say("out"); tells = true; panel.orderFrontRegardless(); say("front") }
after(0.9) { say("front, later"); panel.makeKey(); say("key again") }
after(1.3) { say("key again, later"); panel.orderOut(nil); exit(0) }
app.run()
