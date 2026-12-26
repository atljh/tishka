import AppKit
guard ProcessInfo.processInfo.environment["CI"] == "true" else { exit(1) }
let args = CommandLine.arguments
switch args.count > 1 ? args[1] : "" {
case "hide":   // every app's windows, by the public call
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular { print(app.localizedName ?? "?", app.hide()) }
    RunLoop.main.run(until: Date() + 0.5)
case "key":    // F11, as the keyboard sends it
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: 103, keyDown: down)!
        e.flags = .maskSecondaryFn
        e.post(tap: .cghidEventTap)
        usleep(30_000)
    }
case "expose":   // Mission Control itself, told what to show: 1 is the desktop, 2 the windows of one app
    let done = DispatchSemaphore(value: 0), how = NSWorkspace.OpenConfiguration()
    if args.count > 2 { how.arguments = [args[2]] }
    how.createsNewApplicationInstance = true
    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"), configuration: how) { app, error in print(app?.localizedName ?? "none", error.map { "\($0)" } ?? "fine"); done.signal() }
    _ = done.wait(timeout: .now() + 10)
case "title":
    let app = AXUIElementCreateApplication(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first?.processIdentifier ?? 0)
    var windows: CFTypeRef?
    AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows)
    print((windows as? [AXUIElement] ?? []).map { w -> String in var t: CFTypeRef?; AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &t); return t as? String ?? "?" }.joined(separator: " / "))
default: print("front:", NSWorkspace.shared.frontmostApplication?.localizedName ?? "none")
}
