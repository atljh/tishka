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

    /// An arrow from the middle of `from` to the middle of the ring, and the ring, all in a window that holds both.
    static func arrow(from: CGRect, to ring: CGRect, in window: CGRect) -> CGPath {
        func inside(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX - window.minX, y: rect.midY - window.minY) }
        let start = inside(from), tip = inside(ring), angle = atan2(tip.y - start.y, tip.x - start.x), path = CGMutablePath()
        path.move(to: start)
        path.addLine(to: tip)
        for (index, side) in [0.8, -0.8].enumerated() {
            let barb = CGPoint(x: tip.x - cos(angle + side) * head, y: tip.y - sin(angle + side) * head)
            if index == 0 { path.move(to: barb); path.addLine(to: tip) } else { path.addLine(to: barb) }
        }
        let around = ring.insetBy(dx: -margin, dy: -margin)
        path.addPath(Self.path(in: around.size), transform: CGAffineTransform(translationX: around.minX - window.minX, y: around.minY - window.minY))
        return path
    }
    /// How long the two short lines at an arrow's tip are.
    private static let head: CGFloat = 16

    private static func rounding(_ ring: CGRect) -> CGFloat { min(radius, ring.width / 2, ring.height / 2) }

    /// The drop's tip touches the lower right corner of the ring; at the display's edge the drop stays whole.
    /// - Parameter inMenu: the ring is round an item of a menu. To the right of it a menu of its own may open: the drop hangs
    ///   clear of that.
    static func tip(at ring: CGRect, on display: CGRect, inMenu: Bool = false) -> CGPoint {
        let cut = rounding(ring) * (1 - 0.5.squareRoot())
        return CGPoint(x: min(ring.maxX - (inMenu ? 30 : cut), display.maxX - 26), y: min(ring.maxY - cut, display.maxY - 26))
    }

    /// Where the bubble goes: beside the drop as always, or under the ring, over it, or to the left of it: wherever it lies over
    /// neither of the two, in the part of the screen windows may use. In a menu to the left first, and to the right last.
    /// All as AppKit has it.
    static func bubble(_ size: CGSize, ring: CGRect, drop: CGRect, visible: CGRect, inMenu: Bool = false) -> CGPoint {
        let places = [CGPoint(x: drop.maxX - 2, y: drop.minY + 26 - size.height), CGPoint(x: drop.minX - 4 - size.width, y: ring.minY - 6 - size.height),
                      CGPoint(x: ring.minX, y: ring.maxY + 6), CGPoint(x: ring.minX - 6 - size.width, y: ring.maxY - size.height)].map { place in
            CGPoint(x: max(visible.minX, min(place.x, visible.maxX - size.width)), y: max(visible.minY, min(place.y, visible.maxY - size.height)))
        }
        return (inMenu ? [places[3], places[1], places[2], places[0]] : places).first { place in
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

    /// - Parameters:
    ///   - ring: as AppKit has it.
    ///   - from: where an arrow to it begins.
    func show(_ ring: CGRect, from: CGRect? = nil) {
        lay(ring, from: from)
        panel.appear()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for layer in [edge, line] {
            for key in from == nil ? ["strokeStart", "strokeEnd"] : ["strokeEnd"] {   // an arrow draws itself from its beginning
                let draw = CABasicAnimation(keyPath: key)
                draw.fromValue = from == nil ? 0.5 : 0
                draw.duration = 0.5
                draw.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
                layer.add(draw, forKey: key)
            }
        }
    }

    /// The window and the line in it, finished.
    func lay(_ ring: CGRect, from: CGRect? = nil) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let window = (from.map(ring.union) ?? ring).insetBy(dx: -RingGeometry.margin, dy: -RingGeometry.margin)
        panel.setFrame(window, display: false)
        let path = from.map { RingGeometry.arrow(from: $0, to: ring, in: window) } ?? RingGeometry.path(in: window.size)
        for layer in [edge, line] { layer.path = path }
        line.strokeColor = DropGeometry.blue.cgColor
        CATransaction.commit()
    }

    /// - Parameter pressed: it turns green on its way out: the user did what it asked for.
    func hide(pressed: Bool = false) {
        guard panel.isUp else { return }
        if pressed { line.strokeColor = NSColor(srgbRed: 0.19, green: 0.82, blue: 0.35, alpha: 1).cgColor }
        panel.leave(over: pressed ? 0.4 : 0.15)
    }
}
