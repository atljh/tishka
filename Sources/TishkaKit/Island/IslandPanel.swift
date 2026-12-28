import AppKit
import SwiftUI

/// The island's window: a borderless panel above the menu bar, on every Space and over full-screen
/// apps, that never brings Tishka to the front and takes the keyboard only for the chat's text field.
///
/// `ignoresMouseEvents` is deliberately never assigned: left alone, a click on a transparent pixel
/// goes to whatever is under the panel, and assigning it (either way) switches that off for good.
class IslandPanel: NSPanel {
    /// The chat's text field is in use: only then may the panel become key.
    var wantsKeyboard = false
    /// A right click, or a click with Control, anywhere on the island.
    var onSecondaryClick: (() -> Void)?
    /// Esc while the panel has the keyboard but the text field does not.
    var onCancel: (() -> Void)?
    /// ⌘D while the panel has the keyboard.
    var onSwitchVoice: (() -> Void)?
    /// A click outside Tishka's windows while the panel holds the keyboard.
    var onClickElsewhere: (() -> Void)?
    /// It was given the keyboard and has not let go of it since. Meanwhile something else may have it, a menu of another app
    /// for one: once that has closed the panel is key again, by itself.
    private(set) var holdsKeyboard = false
    private var clicks: Any?
    /// Where the pointer is on the display. Asked, never followed.
    var pointer: CGPoint { NSEvent.mouseLocation }
    /// The window a press at a point of the display would hit if his own were not there, whoever's it is.
    func window(at point: CGPoint) -> Int {
        let first = window(at: point, below: 0)
        return first == windowNumber ? window(at: point, below: first) : first
    }
    func window(at point: CGPoint, below window: Int) -> Int { NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: window) }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true   // first: it resets the level
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)   // above the menu bar and its status items
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
        // Round a field that has got the keyboard AppKit looks for a login, a moment later, and on macOS 26 that has ended the
        // app: by then the field was in no window on the screen. It reads this once, at the first field of the process.
        UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicsEnabled": false])
    }

    override var canBecomeKey: Bool { wantsKeyboard }
    override var canBecomeMain: Bool { false }

    /// AppKit would push a window off the menu bar; that is exactly where this one lives.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .rightMouseDown:
            onSecondaryClick?()
            return
        case .leftMouseDown where event.modifierFlags.contains(.control):
            onSecondaryClick?()
            return
        case .leftMouseDown where wantsKeyboard && !isKeyWindow && isOnField(event.locationInWindow):
            makeKey()
        default:
            break
        }
        super.sendEvent(event)
    }

    /// On the chat's text field, or on the capsule round it. Anywhere else a click presses a button, "Allow" for one: the
    /// keyboard stays in the app the user writes in, and where his hands are at work.
    private func isOnField(_ point: CGPoint) -> Bool {
        guard let field = initialFirstResponder, field.window === self else { return false }
        return field.convert(field.bounds, to: nil).insetBy(dx: -12, dy: -8).contains(point)
    }

    /// It is key for the text field alone. Leaving the screen, the only way for a key window to hand the keyboard back, takes
    /// the cursor out of the field, and nothing puts it there again by itself.
    override func becomeKey() {
        super.becomeKey()
        if !(firstResponder is NSText), let field = initialFirstResponder, field.window === self { makeFirstResponder(field) }
        guard !holdsKeyboard else { return }
        holdsKeyboard = true
        clicks = clicksElsewhere()
    }

    /// Not as long as it is key, but until it lets go: a menu can take the keyboard before the click that opens it is heard.
    func clicksElsewhere() -> Any? {
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in self?.onClickElsewhere?() }
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        guard holdsKeyboard else { return }
        holdsKeyboard = false
        if let clicks { NSEvent.removeMonitor(clicks) }
        clicks = nil
        freeKeys()
    }

    func freeKeys() { NSApplication.shared.freeKeys() }

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    /// Tishka has no Edit menu, and the standard editing shortcuts are that menu's key equivalents.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isKeyWindow, Self.switchesVoice(event) {
            if !event.isARepeat { onSwitchVoice?() }
            return true
        }
        guard let action = Self.editAction(for: event), firstResponder?.tryToPerform(action, with: self) == true else {
            return super.performKeyEquivalent(with: event)
        }
        // Of an undo AppKit does not say that it has changed the text: the words taken back would still be sent.
        NotificationCenter.default.post(name: NSText.didChangeNotification, object: firstResponder)
        return true
    }

    /// ⌘D, as in Skydive. In other apps it is theirs.
    nonisolated static func switchesVoice(_ event: NSEvent) -> Bool {
        event.type == .keyDown && event.characters?.lowercased() == "d" && event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
    }

    /// By what the key says with Command held, as a menu reads it: on a Russian or a Greek layout that is a Latin letter.
    nonisolated static func editAction(for event: NSEvent) -> Selector? {
        guard event.type == .keyDown else { return nil }
        let held = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch (event.characters?.lowercased(), held) {
        case ("x", .command): return #selector(NSText.cut(_:))
        case ("c", .command): return #selector(NSText.copy(_:))
        case ("v", .command): return #selector(NSText.paste(_:))
        case ("a", .command): return #selector(NSText.selectAll(_:))
        case ("z", .command): return Selector(("undo:"))
        case ("z", [.command, .shift]): return Selector(("redo:"))
        default: return nil
        }
    }
}

extension NSApplication {
    static let release = Selector(("_releaseKeyFocus"))

    /// A key window that leaves the screen does not hand the keyboard back once something else has had it in between, be it a
    /// menu, Spotlight or another app's panel (macOS 15, 26 and 27). AppKit says that it has, but the window server goes on sending
    /// every key to this process, and there is no window for it: the user's keys are lost, and his. Of all that was tried only
    /// this frees them without a trace on the screen. It is private, so it is looked up by name; without it things are as they were.
    /// It takes one for each of those that came in between: it answers 0 for as long as there was something to free.
    func freeKeys() {
        guard responds(to: Self.release) else { return }
        typealias Release = @convention(c) (AnyObject, Selector) -> Int32
        let release = unsafeBitCast(method(for: Self.release), to: Release.self)
        var most = 100
        while release(self, Self.release) == 0, most > 0 { most -= 1 }
    }
}

/// The panel's content view: says when the pointer comes onto the panel and leaves it. A tracking
/// area, so nothing watches the mouse anywhere else.
final class HoverView: NSView {
    var onHover: ((Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizesSubviews = false   // the stage is placed by hand: it stays put on screen while the panel resizes around it
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not in a nib") }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

/// Hosts the island's SwiftUI. A click reaches a button even though the panel is not key and the app not in front, and
/// does not make it key: SwiftUI asks for the keyboard wherever it is clicked.
final class StageHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }
}
