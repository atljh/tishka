import AppKit
import TishkaCore

/// Where the ring goes, and the drop and its bubble beside it. Points come in as events have them, like those of
/// `DropGeometry`, and window frames go out as AppKit has them.
enum RingGeometry {
    /// Between what is shown and the line.
    static let gap: CGFloat = 5
    static let width: CGFloat = 3
    static let radius: CGFloat = 12
    /// Room in the window for the line and its shadow.
    static let margin: CGFloat = 14

    /// The line round `frame`: a little outside it, and never off the display.
    static func ring(around frame: CGRect, on display: CGRect) -> CGRect {
        frame.insetBy(dx: -gap, dy: -gap).intersection(display.insetBy(dx: 2, dy: 2))
    }

    /// The line inside a window of this size, from its upper left corner round and back: half-way it is at the lower right
    /// one, where the drop stands and where it begins to draw itself.
    static func path(in window: CGSize) -> CGPath {
        let ring = CGRect(origin: .zero, size: window).insetBy(dx: margin, dy: margin), r = rounding(ring)
        let inner = ring.insetBy(dx: r, dy: r), path = CGMutablePath()
        path.addArc(center: CGPoint(x: inner.minX, y: inner.maxY), radius: r, startAngle: .pi * 0.75, endAngle: .pi, clockwise: false)
        path.addArc(center: CGPoint(x: inner.minX, y: inner.minY), radius: r, startAngle: .pi, endAngle: .pi * 1.5, clockwise: false)
        path.addArc(center: CGPoint(x: inner.maxX, y: inner.minY), radius: r, startAngle: .pi * 1.5, endAngle: .pi * 2, clockwise: false)
        path.addArc(center: CGPoint(x: inner.maxX, y: inner.maxY), radius: r, startAngle: 0, endAngle: .pi * 0.5, clockwise: false)
        path.addArc(center: CGPoint(x: inner.minX, y: inner.maxY), radius: r, startAngle: .pi * 0.5, endAngle: .pi * 0.75, clockwise: false)
        path.closeSubpath()
        return path
    }

    private static func rounding(_ ring: CGRect) -> CGFloat { min(radius, ring.width / 2, ring.height / 2) }

    /// The drop's tip touches the lower right corner of the ring; at the display's edge the drop stays whole.
    static func tip(at ring: CGRect, on display: CGRect) -> CGPoint {
        let cut = rounding(ring) * (1 - 0.5.squareRoot())
        return CGPoint(x: min(ring.maxX - cut, display.maxX - 26), y: min(ring.maxY - cut, display.maxY - 26))
    }

    /// Where the bubble goes: beside the drop as always, or under the ring, over it, or to the left of it: wherever it lies over
    /// neither of the two, in the part of the screen windows may use. All as AppKit has it.
    static func bubble(_ size: CGSize, ring: CGRect, drop: CGRect, visible: CGRect) -> CGPoint {
        let places = [CGPoint(x: drop.maxX - 2, y: drop.minY + 26 - size.height), CGPoint(x: drop.minX - 4 - size.width, y: ring.minY - 6 - size.height),
                      CGPoint(x: ring.minX, y: ring.maxY + 6), CGPoint(x: ring.minX - 6 - size.width, y: ring.maxY - size.height)].map { place in
            CGPoint(x: max(visible.minX, min(place.x, visible.maxX - size.width)), y: max(visible.minY, min(place.y, visible.maxY - size.height)))
        }
        return places.first { place in
            let bubble = CGRect(origin: place, size: size)
            return !bubble.intersects(ring) && !bubble.intersects(drop.insetBy(dx: 2, dy: 2))
        } ?? places[0]
    }

    /// From points of events to windows of AppKit, and back.
    static func flip(_ rect: CGRect, screenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: screenHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// The ring round what the user is to press. It draws itself once and then rests.
@MainActor final class Ring {
    let panel = OverlayPanel(size: CGSize(width: 40, height: 40), shadow: false)
    private let edge = CAShapeLayer(), line = CAShapeLayer()
    private(set) var isUp = false

    init() {
        let view = NSView()
        view.wantsLayer = true
        for (layer, width, color) in [(edge, RingGeometry.width + 2, NSColor.white), (line, RingGeometry.width, DropGeometry.blue)] {
            layer.fillColor = nil
            layer.lineWidth = width
            layer.strokeColor = color.cgColor
            layer.lineCap = .round
            view.layer?.addSublayer(layer)
        }
        edge.shadowOpacity = 0.4
        edge.shadowRadius = 4
        edge.shadowOffset = CGSize(width: 0, height: -1)
        panel.contentView = view
    }

    /// - Parameter ring: as AppKit has it.
    func show(_ ring: CGRect) {
        isUp = true
        lay(ring)
        NSAnimationContext.runAnimationGroup { context in   // through the animator: the last one may still be on its way out
            context.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.orderFrontRegardless()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for layer in [edge, line] {
            for key in ["strokeStart", "strokeEnd"] {
                let draw = CABasicAnimation(keyPath: key)
                draw.fromValue = 0.5
                draw.duration = 0.5
                draw.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
                layer.add(draw, forKey: key)
            }
        }
    }

    /// The window and the line in it, finished.
    func lay(_ ring: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let window = ring.insetBy(dx: -RingGeometry.margin, dy: -RingGeometry.margin)
        panel.setFrame(window, display: false)
        let path = RingGeometry.path(in: window.size)
        for layer in [edge, line] { layer.path = path }
        line.strokeColor = DropGeometry.blue.cgColor
        CATransaction.commit()
    }

    /// - Parameter pressed: it turns green on its way out: the user did what it asked for.
    func hide(pressed: Bool = false) {
        guard isUp else { return }
        isUp = false
        if pressed { line.strokeColor = NSColor(srgbRed: 0.19, green: 0.82, blue: 0.35, alpha: 1).cgColor }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = pressed ? 0.4 : 0.15
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { if let self, !self.isUp { self.panel.orderOut(nil) } }
        }
    }
}
