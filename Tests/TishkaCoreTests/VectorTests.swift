import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import Testing
@testable import TishkaCore

@Suite struct VectorTests {
    private func points(_ path: VectorPath) -> [CGPoint] {
        path.elements.compactMap { e -> CGPoint? in
            switch e {
            case .move(let p), .line(let p): return p
            case .quad(let p, _): return p
            case .cubic(let p, _, _): return p
            case .close: return nil
            }
        }
    }
    private func close(_ a: Double, _ b: Double, _ eps: Double = 1e-9) -> Bool { abs(a - b) < eps }

    @Test func affineComposesInOrder() {
        // Scale first, then move: (1, 1) -> (2, 3) -> (12, 23).
        let t = Affine.scale(2, 3).then(.translation(10, 20))
        let p = t.apply(CGPoint(x: 1, y: 1))
        #expect(close(Double(p.x), 12) && close(Double(p.y), 23))
        // A quarter turn about (1, 0) takes the origin to (1, -1).
        let q = Affine.rotation(.pi / 2, around: CGPoint(x: 1, y: 0)).apply(.zero)
        #expect(close(Double(q.x), 1) && close(Double(q.y), -1))
        #expect(close(Affine.scale(2, 8).meanScale, 4))
    }

    @Test func arcStartsAndEndsOnTheCircle() {
        var path = VectorPath()
        path.addArc(center: CGPoint(x: 10, y: 10), radius: 5, startAngle: 0, endAngle: .pi * 1.5)
        let pts = points(path)
        #expect(close(Double(pts.first!.x), 15) && close(Double(pts.first!.y), 10))
        #expect(close(Double(pts.last!.x), 10) && close(Double(pts.last!.y), 5))
        #expect(path.elements.count == 4)   // a move and three quarter-turn curves
        for p in pts { #expect(close(hypot(Double(p.x) - 10, Double(p.y) - 10), 5, 1e-9)) }
    }

    @Test func roundedRectClampsItsRadius() {
        var path = VectorPath()
        path.addRoundedRect(in: CGRect(x: 0, y: 0, width: 10, height: 4), cornerRadius: 100)
        for p in points(path) { #expect((0...10).contains(Double(p.x)) && (0...4).contains(Double(p.y))) }
    }

    @Test func canvasBakesTransformOpacityAndClipIntoShapes() {
        var canvas = VectorCanvas()
        var dot = VectorPath()
        dot.addRect(CGRect(x: 0, y: 0, width: 1, height: 1))
        canvas.with(transform: .translation(5, 5), opacity: 0.5) { c in
            c.with(transform: .scale(2, 2), opacity: 0.5, clip: dot) { inner in
                inner.fill(dot, RGBA.white)
                inner.stroke(dot, RGBA.white, width: 1)
            }
            c.fill(dot, RGBA.white)
        }
        canvas.fill(dot, RGBA.white)
        #expect(canvas.shapes.count == 4)
        // Inner: scaled by two, then moved by five.
        #expect(points(canvas.shapes[0].path).map { Double($0.x) } == [5, 7, 7, 5])
        #expect(canvas.shapes[0].paint == .color(RGBA(1, 1, 1, 0.25)))
        #expect(canvas.shapes[0].clip == dot.applying(Affine.scale(2, 2).then(.translation(5, 5))))
        #expect(canvas.shapes[1].stroke?.width == 2)
        // Back out one level: no scale, no clip, half opacity.
        #expect(points(canvas.shapes[2].path).map { Double($0.x) } == [5, 6, 6, 5])
        #expect(canvas.shapes[2].clip == nil)
        #expect(canvas.shapes[2].paint == .color(RGBA(1, 1, 1, 0.5)))
        // Fully restored.
        #expect(canvas.shapes[3].paint == .color(.white))
        #expect(canvas.transform == .identity && canvas.opacity == 1 && canvas.clip == nil)
    }

    @Test func invisibleAndEmptyShapesAreNotRecorded() {
        var canvas = VectorCanvas()
        canvas.fill(VectorPath(), RGBA.white)
        canvas.with(opacity: 0) { c in
            var p = VectorPath(); p.addRect(CGRect(x: 0, y: 0, width: 1, height: 1))
            c.fill(p, RGBA.white)
        }
        #expect(canvas.shapes.isEmpty)
    }

    @Test func svgIsWellFormed() throws {
        var canvas = VectorCanvas()
        var p = VectorPath()
        p.addEllipse(in: CGRect(x: 2, y: 2, width: 20, height: 20))
        canvas.fill(p, .radial([GradientStop(RGBA(hex: 0xFF9F0A), at: 0), GradientStop(.black, at: 1)], center: CGPoint(x: 12, y: 12), startRadius: 2, endRadius: 10))
        canvas.with(clip: p) { c in c.stroke(p, RGBA(hex: 0x5A9EFF, alpha: 0.5), width: 1.5) }
        let svg = canvas.svg(width: 24, height: 24)
        #expect(svg.hasPrefix("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\" viewBox=\"0 0 24 24\">"))
        #expect(svg.contains("<radialGradient id=\"g1\"") && svg.contains("stop-color=\"#ff9f0a\""))
        #expect(svg.contains("stroke=\"#5a9eff\"") && svg.contains("stroke-opacity=\"0.50\"") && svg.contains("clip-path=\"url(#c2)\""))
        #if canImport(FoundationXML) || os(macOS)
        #expect(throws: Never.self) { try XMLDocument(xmlString: svg) }
        #endif
    }

    @Test func hexColours() {
        #expect(RGBA(hex: 0xFF8000) == RGBA(1, 128.0 / 255, 0))
        #expect(RGBA.mix(.black, .white, 0.25) == RGBA(0.25, 0.25, 0.25))
    }
}
