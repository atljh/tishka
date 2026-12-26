import AppKit
import TishkaCore

/// Where the drop and its bubble go. Points come in as events have them (pt, origin at the top
/// left of the main display); window frames go out as AppKit has them (origin at the bottom left).
enum DropGeometry {
    static let size = CGSize(width: 30, height: 30)
    /// The tip of the drop inside its window, from the bottom left.
    static let tip = CGPoint(x: 5, y: 23)
    static let glide: TimeInterval = 0.22
    static let textWidth: CGFloat = 300
    static let blue = NSColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 1)

    /// The drop window's origin when its tip is at `point`.
    /// - Parameter screenHeight: the main display's height, in pt.
    static func origin(tipAt point: CGPoint, screenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x - tip.x, y: screenHeight - point.y - tip.y)
    }

    /// The bubble around a text of this size: 12 pt of air left and right, 6 above and below.
    static func bubbleSize(text: CGSize) -> CGSize {
        CGSize(width: min(textWidth, text.width.rounded(.up)) + 24, height: max(26, text.height.rounded(.up) + 12))
    }

    /// Right of the drop, hanging from just under its top. Left of it, or above it, when that
    /// would leave the part of the screen windows may use.
    static func bubbleOrigin(drop: CGRect, size: CGSize, visible: CGRect) -> CGPoint {
        var origin = CGPoint(x: drop.maxX - 2, y: drop.minY + 26 - size.height)
        if origin.x + size.width > visible.maxX { origin.x = drop.minX - size.width + 2 }
        if origin.y < visible.minY { origin.y = drop.maxY }
        return origin
    }
}

/// A window of Tishka's that floats over everything and takes nothing: not the keyboard, not the
/// pointer, no place in screenshots or in the window cycle. Keys he types must never land in it.
final class OverlayPanel: NSPanel {
    init(size: CGSize, shadow: Bool) {
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = shadow
        ignoresMouseEvents = true
        hidesOnDeactivate = false   // a panel hides with its app by default, and Tishka is hardly ever the active app
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        sharingType = .none
        isReleasedWhenClosed = false
        animationBehavior = .none
        setAccessibilityElement(false)   // decoration: the island says the same in words
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// At once and for good. A frame that is set past the animator is written over by the last beat of a glide.
    func put(_ frame: CGRect) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            animator().setFrame(frame, display: true)
        }
    }

    /// It is there, and not on its way out.
    private(set) var isUp = false

    func appear() {
        isUp = true
        NSAnimationContext.runAnimationGroup { context in   // through the animator: it may still be on its way out
            context.duration = 0
            animator().alphaValue = 1
        }
        orderFrontRegardless()
    }

    func leave(over seconds: TimeInterval = 0.15) {
        guard isUp else { return }
        isUp = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = seconds
            animator().alphaValue = 0
        }
        Task { [weak self] in   // on a dark screen nothing moves, and an animation never says that it has ended
            try? await Task.sleep(for: .seconds(seconds))
            if let self, !isUp { orderOut(nil) }
        }
    }
}

/// Three quarters of a circle with a sharp tip pointing up and left: where Tishka is acting.
private final class DropView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let drop = NSBezierPath()
        drop.move(to: DropGeometry.tip)
        drop.line(to: CGPoint(x: 15, y: 23))
        drop.appendArc(withCenter: CGPoint(x: 15, y: 13), radius: 10, startAngle: 90, endAngle: 180, clockwise: true)
        drop.close()

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.4)
        shadow.shadowBlurRadius = 5
        shadow.shadowOffset = CGSize(width: 0, height: -1.5)
        shadow.set()
        DropGeometry.blue.setFill()
        drop.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSColor.white.setStroke()
        drop.lineWidth = 2
        drop.stroke()
    }
}

/// The drop that shows where Tishka acts while a task runs, and the bubble beside it with what he
/// is doing. It stays where he last acted and glides to each new place; nothing moves between actions.
@MainActor final class DropCursor {
    let drop = OverlayPanel(size: DropGeometry.size, shadow: false)
    let bubble = OverlayPanel(size: CGSize(width: 60, height: 26), shadow: true)
    private let label = NSTextField(wrappingLabelWithString: "")
    private var fading: Task<Void, Never>?
    /// Where the drop is, or is about to be: its window says so only once it has glided there.
    private var place = CGRect.zero
    var isShown: Bool { drop.isUp }

    init() {
        drop.contentView = DropView(frame: CGRect(origin: .zero, size: DropGeometry.size))
        let back = NSView()
        back.wantsLayer = true
        back.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.88).cgColor
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.isSelectable = false
        label.maximumNumberOfLines = 14
        label.cell?.truncatesLastVisibleLine = true
        back.addSubview(label)
        bubble.contentView = back
    }

    /// Shows the drop with its tip at `point` (pt, origin top left), or where it was last.
    func show(at point: CGPoint? = nil) {
        if let point {
            place = CGRect(origin: origin(for: point), size: DropGeometry.size)
            drop.put(place)
        }
        drop.appear()
    }

    func hide() {
        fading?.cancel()
        bubble.leave()
        drop.leave()
    }

    /// Moves the tip to `point` and returns once it is there. While the drop is hidden nothing happens.
    func glide(to point: CGPoint) async {
        guard isShown else { return }
        go(to: point)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { try? await Task.sleep(for: .seconds(DropGeometry.glide)) }   // not its own word for the end: see `leave`
    }

    /// The same without waiting for it. On the way somewhere else it turns to the new place.
    func go(to point: CGPoint) {
        guard isShown else { return }
        let target = CGRect(origin: origin(for: point), size: DropGeometry.size)
        place = target
        let beside = CGRect(origin: DropGeometry.bubbleOrigin(drop: target, size: bubble.frame.size, visible: visible), size: bubble.frame.size)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            drop.put(target)
            return bubble.put(beside)
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = DropGeometry.glide
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
            drop.animator().setFrame(target, display: true)
            bubble.animator().setFrame(beside, display: true)
        }, completionHandler: nil)
    }

    /// A line beside the drop for a few seconds. Text from a model is shown as it is, never as markup.
    /// - Parameters:
    ///   - ring: what the line is about, as AppKit has it: it keeps clear of that, and stays until the next one.
    ///   - inMenu: that is an item of a menu.
    func say(_ text: String, ring: CGRect? = nil, inMenu: Bool = false) {
        fading?.cancel()
        guard isShown, !text.isEmpty else { return bubble.leave() }
        let size = layOut(text)
        let origin = ring.map { RingGeometry.bubble(size, ring: $0, drop: place, visible: visible, inMenu: inMenu) }
            ?? DropGeometry.bubbleOrigin(drop: place, size: size, visible: visible)
        bubble.put(CGRect(origin: origin, size: size))
        bubble.appear()
        guard ring == nil else { return }
        fading = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.bubble.leave() }
        }
    }

    /// Sets the bubble's text and returns the size the bubble needs for it.
    func layOut(_ text: String) -> CGSize {
        label.stringValue = TypingRules.bubble(text)
        let fitted = label.sizeThatFits(CGSize(width: DropGeometry.textWidth, height: .greatestFiniteMagnitude))
        let size = DropGeometry.bubbleSize(text: fitted)
        label.frame = CGRect(x: 12, y: 6, width: size.width - 24, height: size.height - 12)
        bubble.contentView?.layer?.cornerRadius = size.height > 30 ? 14 : 13
        return size
    }

    private var screenHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }
    private var visible: CGRect { NSScreen.screens.first?.visibleFrame ?? .zero }
    private func origin(for point: CGPoint) -> CGPoint { DropGeometry.origin(tipAt: point, screenHeight: screenHeight) }
}
