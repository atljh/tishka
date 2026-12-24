import AppKit
import SwiftUI
import TishkaCore

/// A picture that changes by itself.
struct MovingPicture {
    /// What it is at a moment, drawn `height` points high.
    var canvas: @MainActor (_ at: Date, _ height: Double) -> VectorCanvas
    /// For how long it stays the same from that moment on; infinity: for good.
    var stillFor: @MainActor (Date) -> TimeInterval = { _ in 0 }
}

/// A `MovingPicture` as a view. It fills the box it is given; light may reach past the box by `bleed` times its
/// height, without taking room.
struct LightView<Key: Equatable>: View {
    var picture: MovingPicture
    /// What the picture depends on besides the clock: when this changes it is looked at afresh.
    var key: Key
    var bleed = 0.3
    var framesPerSecond: Float = 60
    /// Off: the last picture stays and nothing is scheduled (the window is hidden or covered).
    var running = true
    /// A fixed moment (offscreen, where views of AppKit are not drawn); nil runs on the clock.
    var at: Date?
    @Environment(\.displayScale) private var scale

    var body: some View {
        if let at {
            GeometryReader { box in
                let room = (box.size.height * bleed).rounded(.up), size = CGSize(width: box.size.width + 2 * room, height: box.size.height + 2 * room)
                if let image = VectorPainter().image(picture.canvas(at, box.size.height), size: size, origin: CGPoint(x: room, y: room), scale: scale) {
                    Image(decorative: image, scale: scale).offset(x: -room, y: -room)
                }
            }
        } else {
            LightLayer(picture: picture, key: key, bleed: bleed, framesPerSecond: framesPerSecond, running: running)
        }
    }
}

private struct LightLayer<Key: Equatable>: NSViewRepresentable {
    var picture: MovingPicture
    var key: Key
    var bleed: Double
    var framesPerSecond: Float
    var running: Bool

    func makeCoordinator() -> Box { Box() }
    final class Box { var key: Key?, running = false }

    func makeNSView(context: Context) -> LightNSView { LightNSView(bleed: bleed, framesPerSecond: framesPerSecond) }

    func updateNSView(_ view: LightNSView, context: Context) {
        view.framesPerSecond = framesPerSecond
        let last = context.coordinator
        guard last.key != key || last.running != running else { return }
        last.key = key; last.running = running
        view.show(picture, running: running)
    }
}

/// One layer, redrawn on the display's own beat while the picture moves, and not touched at all while it is still:
/// then there is one timer, set to the moment it moves again, or none.
final class LightNSView: NSView {
    private let painter = VectorPainter()
    private let light = CALayer()
    private let bleed: Double
    /// The same view travels from the bar to a card, where there is more of him to see.
    var framesPerSecond: Float { didSet { if framesPerSecond != oldValue { pace() } } }
    private var picture: MovingPicture?
    private var running = false
    private var link: CADisplayLink?
    private var wake: Timer?
    /// How many pictures were drawn, and whether none is due on the next beat (for tests).
    private(set) var drawn = 0
    var isResting: Bool { link?.isPaused ?? true }

    init(bleed: Double, framesPerSecond: Float) {
        self.bleed = bleed; self.framesPerSecond = framesPerSecond
        super.init(frame: .zero)
        wantsLayer = true
        light.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "contentsScale": NSNull()]
        layer?.addSublayer(light)
        setAccessibilityHidden(true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not in a nib") }

    func show(_ picture: MovingPicture, running: Bool) {
        self.picture = picture; self.running = running
        step(Date())
    }

    /// A picture takes no clicks: they are for what it is drawn on.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()   // it holds on to its view
        link = nil
        guard window != nil else { wake?.invalidate(); wake = nil; return }
        let link = displayLink(target: self, selector: #selector(beat))
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.link = link
        pace()
        step(Date())
    }

    private func pace() {
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: framesPerSecond / 2, maximum: framesPerSecond, preferred: framesPerSecond)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        draw(at: Date())
    }

    override func setFrameSize(_ size: NSSize) {
        let changed = size != frame.size
        super.setFrameSize(size)
        if changed { draw(at: Date()) }
    }

    /// The moment the frame will be seen, not the moment it is drawn: that one jitters.
    @objc private func beat(_ link: CADisplayLink) { step(Date(timeIntervalSinceNow: link.targetTimestamp - CACurrentMediaTime())) }

    private func step(_ now: Date) {
        draw(at: now)
        wake?.invalidate()
        wake = nil
        guard let link, let picture else { return }
        let still = running ? picture.stillFor(now) : .infinity
        link.isPaused = still > 2 / Double(framesPerSecond)
        guard link.isPaused, still.isFinite else { return }
        let timer = Timer(fire: now.addingTimeInterval(still), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.step(Date()) }
        }
        RunLoop.main.add(timer, forMode: .common)
        wake = timer
    }

    private func draw(at now: Date) {
        guard let picture, let window, bounds.height > 0 else { return }
        let scale = window.backingScaleFactor
        // Whole points: the layer's edge must not fall between pixels while the box is on its way.
        let room = (bounds.height * bleed).rounded(.up), place = bounds.insetBy(dx: -room, dy: -room)
        light.contentsScale = scale
        light.frame = place
        light.contents = painter.image(picture.canvas(now, bounds.height), size: place.size, origin: CGPoint(x: room, y: room), scale: scale)
        drawn += 1
    }
}
