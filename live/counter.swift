import AppKit

// An app with things to press, low on the screen, where his card never lies. It writes down when each was pressed, by its own clock: for how fast he is, and whether what
// he presses by its name is what was meant. The file is the first argument, or /tmp/live/counter.log.

@MainActor final class Counter: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    static let colours = ["Red", "Green", "Blue", "White", "Black", "Grey", "Pink", "Gold", "Brown", "Violet", "Orange", "Silver"]
    let window = NSWindow(contentRect: NSRect(x: 80, y: 60, width: 640, height: 230), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    let file: UnsafeMutablePointer<FILE>
    /// Whether "Shy" can be chosen. The menu learns of it only when it opens.
    var shy = false

    override init() {
        file = fopen(CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/live/counter.log", "a")
        super.init()
    }

    func tell(_ what: String) { fputs("\(Date().timeIntervalSince1970) \(what)\n", file); fflush(file) }

    func button(_ name: String, _ x: Int, _ y: Int, _ action: Selector? = nil) -> NSButton {
        let button = NSButton(title: name, target: self, action: action ?? #selector(pressed))
        button.frame = NSRect(x: x, y: y, width: 100, height: 32)
        window.contentView!.addSubview(button)
        return button
    }

    func applicationDidFinishLaunching(_: Notification) {
        window.title = "Counter"
        for (n, name) in Self.colours.enumerated() { _ = button(name, 16 + n % 6 * 102, 190 - n / 6 * 40) }
        _ = button("Later", 16, 104, #selector(later))
        _ = button("Slow", 118, 104, #selector(slow))
        _ = button("Send", 220, 104)
        _ = button("Shuffle", 322, 104, #selector(shuffle))
        let box = NSButton(checkboxWithTitle: "Remember me", target: self, action: #selector(pressed))
        box.frame = NSRect(x: 440, y: 108, width: 180, height: 24)
        let size = NSPopUpButton(frame: NSRect(x: 16, y: 62, width: 140, height: 28))
        size.addItems(withTitles: ["Small", "Large"])
        size.setAccessibilityLabel("Size")
        (size.target, size.action) = (self, #selector(chosen))
        let label = NSTextField(labelWithString: "City"), city = NSTextField(frame: NSRect(x: 240, y: 64, width: 200, height: 24))
        label.frame = NSRect(x: 200, y: 66, width: 40, height: 20)
        city.setAccessibilityLabel("City")
        for view in [box, size, label, city] { window.contentView!.addSubview(view) }

        let bar = NSMenu()
        for (title, items) in [("Counter", [("Quit Counter", #selector(NSApplication.terminate), "q")]),
                               ("Lab", [("Stamp", #selector(stamp), ""), ("Shy", #selector(shyly), ""), ("Never", #selector(never), "")])] as [(String, [(String, Selector, String)])] {
            let menu = NSMenu(title: title), item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            item.submenu = menu
            bar.addItem(item)
        }
        NSApp.mainMenu = bar
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        tell("ready")
    }

    @objc func pressed(_ sender: NSButton) { tell(sender.title) }
    @objc func chosen(_ sender: NSPopUpButton) { tell("Size \(sender.titleOfSelectedItem ?? "")") }
    @objc func stamp() { tell("Stamp") }
    @objc func shyly() { tell("Shy") }
    @objc func never() { tell("Never") }
    /// What it brings comes a while after it, and "Shy" can be chosen from now on.
    @objc func later() {
        tell("Later")
        shy = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [self] in _ = button("Fresh", 16, 16) }
    }
    /// It cannot be pressed again for a moment.
    @objc func slow(_ sender: NSButton) {
        tell("Slow")
        sender.isEnabled = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { sender.isEnabled = true }
    }
    /// From now on there are two of one name.
    @objc func shuffle() { tell("Shuffle"); _ = button("Red", 118, 16) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(shyly): shy
        case #selector(never): false
        default: true
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { false }
}

MainActor.assumeIsolated {
    let counter = Counter()
    NSApplication.shared.delegate = counter
    NSApplication.shared.setActivationPolicy(.regular)
    withExtendedLifetime(counter) { NSApplication.shared.run() }
}
