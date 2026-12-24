#if os(macOS)
import AppKit
import Testing
import TishkaCore
@testable import TishkaKit

/// The painter: what a `VectorCanvas` looks like, pixel by pixel.
@MainActor @Suite struct VectorPainterTests {
    /// Red, green, blue, alpha of a pixel, counted from the top left corner.
    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
        let color = NSBitmapImageRep(cgImage: image).colorAt(x: x, y: y)!
        return [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent].map { Int(($0 * 255).rounded()) }
    }

    private func picture(_ size: Double = 40, scale: CGFloat = 1, _ draw: (inout VectorCanvas) -> Void) throws -> CGImage {
        var canvas = VectorCanvas()
        draw(&canvas)
        return try #require(VectorPainter().image(canvas, size: CGSize(width: size, height: size), scale: scale))
    }

    private func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> VectorPath { VectorPath { $0.addRect(CGRect(x: x, y: y, width: w, height: h)) } }

    @Test func itGrowsDownwardsAndKnowsTheScale() throws {
        let image = try picture(20, scale: 2) { $0.fill(rect(0, 0, 10, 5), RGBA(1, 0, 0)) }
        #expect(image.width == 40 && image.height == 40)
        #expect(pixel(image, 4, 4) == [255, 0, 0, 255] && pixel(image, 18, 9) == [255, 0, 0, 255])
        #expect(pixel(image, 4, 14)[3] == 0 && pixel(image, 24, 4)[3] == 0)
    }

    @Test func lightAddsUp() throws {
        let image = try picture { canvas in
            canvas.with(blend: .plusLighter) { $0.fill(rect(0, 0, 40, 40), RGBA(0.4, 0, 0)); $0.fill(rect(0, 0, 40, 40), RGBA(0.4, 0.2, 0)) }
        }
        #expect(pixel(image, 20, 20) == [204, 51, 0, 255])
    }

    @Test func aSweepRunsClockwiseFromTheRight() throws {
        let stops = [GradientStop(RGBA(1, 0, 0), at: 0), GradientStop(RGBA(0, 0, 1), at: 1)], middle = CGPoint(x: 20, y: 20)
        let image = try picture { $0.fill(rect(0, 0, 40, 40), .angular(stops, center: middle, angle: 0)) }
        let below = pixel(image, 20, 36), above = pixel(image, 20, 4)   // a quarter of the way round, and three quarters
        #expect(abs(below[0] - 191) < 8 && abs(above[0] - 64) < 8)
    }

    /// Blurring spreads light and loses none, for one shape as for neighbours blurred together.
    @Test(arguments: [0.4, 1, 2.5]) func aBlurKeepsTheLight(sigma: Double) throws {
        func light(_ image: CGImage) -> Double {
            var sum = 0.0
            for y in 0..<image.height { for x in 0..<image.width { sum += Double(pixel(image, x, y)[3]) } }
            return sum
        }
        func dots(_ canvas: inout VectorCanvas) { canvas.fill(rect(10, 16, 6, 8), RGBA(1, 1, 1, 0.5)); canvas.fill(rect(24, 16, 6, 8), RGBA(1, 1, 1, 0.5)) }
        let sharp = try picture { $0.with(blend: .plusLighter, dots) }, soft = try picture { $0.with(blur: sigma, blend: .plusLighter, dots) }
        #expect(abs(light(soft) / light(sharp) - 1) < 0.02)
        #expect(pixel(sharp, 9, 20)[3] == 0 && pixel(soft, 9, 20)[3] > 0)
    }

    @Test func softnessChangesWithoutAJump() {
        var last = VectorPainter.kernel(sigma: 0.05)
        for step in 6...400 {
            let sigma = Double(step) / 100, kernel = VectorPainter.kernel(sigma: sigma)
            #expect(kernel.count % 2 == 1 && kernel.reduce(0) { $0 + Int($1) } == 1 << 14)
            #expect(abs(Int(kernel[kernel.count / 2]) - Int(last[last.count / 2])) < 400)
            last = kernel
        }
    }

    @Test func aBlurredShapeStaysInItsClip() throws {
        let image = try picture { canvas in
            canvas.with(clip: rect(0, 0, 20, 40), blur: 3) { $0.fill(rect(10, 10, 20, 20), RGBA(1, 1, 1)) }
        }
        #expect(pixel(image, 18, 20)[3] > 200 && pixel(image, 21, 20)[3] == 0)
    }
}

/// The layer that shows a moving picture: busy while it moves, and otherwise not at all.
@MainActor @Suite(.serialized, .enabled(if: !NSScreen.screens.isEmpty)) struct LightNSViewTests {
    /// In a window that is on screen and fully transparent: the display's beat reaches only those.
    /// Other tests may hold the main thread for as long as they like, so nothing here counts on when things happen, only on what does.
    private func view(_ stillFor: @escaping (TimeInterval) -> TimeInterval, running: Bool = true, _ check: (LightNSView) async throws -> Void) async throws {
        _ = NSApplication.shared
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 22, height: 22), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let view = LightNSView(bleed: 0.25, framesPerSecond: 30)
        panel.alphaValue = 0
        panel.contentView = view
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        let start = Date()
        view.show(MovingPicture { _, height in
            var canvas = VectorCanvas()
            canvas.fill(VectorPath { $0.addRect(CGRect(x: 0, y: 0, width: height, height: height)) }, .white)
            return canvas
        } stillFor: { stillFor($0.timeIntervalSince(start)) }, running: running)
        try await check(view)
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        try #require(condition())
    }

    @Test func itMovesThenRests() async throws {
        try await view { $0 < 0.4 ? 0 : .infinity } _: { view in
            #expect(!view.isResting)
            try await wait { view.isResting }
            let moved = view.drawn
            try await Task.sleep(for: .seconds(0.3))
            #expect(view.isResting && view.drawn == moved, "at rest nothing is drawn")
        }
    }

    @Test func itWakesForTheNextChange() async throws {
        try await view { $0 < 0.3 ? 0.31 - $0 : .infinity } _: { view in
            let first = view.drawn
            #expect(view.isResting)
            try await wait { view.drawn > first }
        }
    }

    @Test func aHiddenOneIsDrawnOnce() async throws {
        try await view({ _ in 0 }, running: false) { #expect($0.isResting && $0.drawn > 0) }
    }

    @Test func itTakesNoClicks() async throws {
        try await view { _ in .infinity } _: { #expect($0.hitTest(CGPoint(x: 11, y: 11)) == nil) }
    }
}
#endif
