import AppKit

// Three buttons for live/limits.swift. Gone after 40 seconds.
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
final class T: NSObject { var n = 0; @objc func hit(_ b: NSButton) { n += 1; b.title = "N\(n)"; print("hit", n, Date().timeIntervalSince1970); fflush(stdout) }
  @objc func slow(_ b: NSButton) { usleep(300_000); b.title = "S" + String(Int(b.title.dropFirst())! + 1) } }
let t = T(), w = NSWindow(contentRect: .init(x: 0, y: 0, width: 330, height: 50), styleMask: [.titled], backing: .buffered, defer: false)
for i in 0..<2 { let b = NSButton(title: "N0", target: t, action: #selector(T.hit)); b.frame = .init(x: 10+i*105, y: 10, width: 100, height: 30); w.contentView!.addSubview(b) }
let s = NSButton(title: "S0", target: t, action: #selector(T.slow)); s.frame = .init(x: 220, y: 10, width: 100, height: 30); w.contentView!.addSubview(s)
w.orderFrontRegardless()
DispatchQueue.main.asyncAfter(deadline: .now() + 200) { exit(0) }
app.run()
