import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Paints the island for a shell that only has a window to put pixels in. What stays the same from one frame to the next is
/// painted once and kept.
@MainActor public final class IslandPainter {
    private let letters: any IslandLetters
    /// The island without his face, on black.
    private var still: (picture: IslandPicture, scale: Double, sheet: Raster)?

    public init(letters: any IslandLetters) { self.letters = letters }

    /// One frame.
    /// - Parameters:
    ///   - picture: what is on the island.
    ///   - size: how big the shape is by now, in points: on its way from another size it is not the picture's own.
    ///   - radius: of its lower corners. nil: the picture's own.
    ///   - shown: how much of what is on it has faded in, 0…1.
    ///   - mascot: his picture for a box as high as the one he is given, and where that is.
    /// - Returns: `width` × `height` pixels, blue first, premultiplied: what a Windows bitmap holds.
    public func frame(_ picture: IslandPicture, size: CGSize, radius: Double? = nil, shown: Double = 1, mascot: VectorCanvas, face: CGRect,
                      scale: Double) -> (width: Int, height: Int, pixels: [UInt32]) {
        let width = Int((Double(size.width) * scale).rounded(.up)), height = Int((Double(size.height) * scale).rounded(.up))
        guard width > 0, height > 0 else { return (0, 0, []) }
        let frame = Raster(width: width, height: height)
        // What arrives sits where it will end up, and is uncovered as the shape grows over it.
        let still = sheet(of: picture, scale), left = Int(((Double(size.width) - Double(picture.size.width)) / 2 * scale).rounded())
        let light = Float(min(max(shown, 0), 1)), black = SIMD4<Float>(0, 0, 0, 1)
        for y in 0..<height {
            for x in 0..<width {
                let column = x - left
                guard light > 0, y < still.height, column >= 0, column < still.width else { frame.pixels[y * width + x] = black; continue }
                let lit: SIMD4<Float> = still.pixels[y * still.width + column] - black
                frame.pixels[y * width + x] = black + lit * light
            }
        }
        frame.draw(mascot, origin: CGPoint(x: Double(left) / scale + Double(face.minX), y: Double(face.minY)), scale: scale)

        let outline = IslandPicture.outline(width: Double(width) / scale, height: Double(height) / scale, radius: radius ?? picture.radius)
        if picture.asking {
            // On the edge, so that its inner half shows. Not along the display's.
            var line = VectorCanvas()
            line.stroke(outline, MoodColor.needsYou.opacity(0.6 * Double(light)), width: 3)
            frame.draw(line, scale: scale)
        }
        frame.keep(frame.coverage(outline.applying(.scale(scale, scale))))
        return (width, height, frame.pixels.map(Self.packed))
    }

    private func sheet(of picture: IslandPicture, _ scale: Double) -> Raster {
        if let still, still.picture == picture, still.scale == scale { return still.sheet }
        let sheet = Raster(width: Int((Double(picture.size.width) * scale).rounded(.up)), height: Int((Double(picture.size.height) * scale).rounded(.up)))
        sheet.clear(.black)
        var canvas = VectorCanvas()
        for mark in picture.shapes {
            if let width = mark.stroke { canvas.stroke(mark.path, mark.color, width: width) } else { canvas.fill(mark.path, mark.color) }
        }
        sheet.draw(canvas, scale: scale)
        for words in picture.words {
            // Letters are sharpest on whole pixels.
            let x = Int((Double(words.box.minX) * scale).rounded()), y = Int((Double(words.box.minY) * scale).rounded())
            let width = Int((Double(words.box.width) * scale).rounded(.up)) + 1, height = Int((Double(words.box.height) * scale).rounded(.up))
            guard width > 1, height > 0, let mask = letters.mask(of: words.text, words.font, width: width, height: height, scale: scale, lines: words.lines),
                  mask.count == width * height else { continue }
            sheet.fill(Coverage(x: x, y: y, width: width, height: height, values: mask.map { Float($0) / 255 }), words.color)
        }
        still = (picture, scale, sheet)
        return sheet
    }

    private static func packed(_ light: SIMD4<Float>) -> UInt32 {
        let v = (light.clamped(lowerBound: .zero, upperBound: SIMD4(repeating: 1)) * 255).rounded(.toNearestOrAwayFromZero)
        return UInt32(v.w) << 24 | UInt32(v.x) << 16 | UInt32(v.y) << 8 | UInt32(v.z)
    }
}

/// The island on its way from one size to another, and what is on it coming up. Pure: ask it for any moment.
public struct IslandMove: Sendable, Equatable {
    public var from: CGSize, to: CGSize, fromRadius: Double, toRadius: Double, began: Date
    /// Seconds: the shape's way, and when what is on it has all faded in.
    public static let way = 0.5, fade = 0.36

    public init(from: CGSize, to: CGSize, fromRadius: Double, toRadius: Double, began: Date) {
        self.from = from; self.to = to; self.fromRadius = fromRadius; self.toRadius = toRadius; self.began = began
    }

    /// The Mac's `timingCurve(0.32, 0.72, 0, 1)`.
    static func eased(_ time: Double) -> Double {
        guard time > 0 else { return 0 }
        guard time < 1 else { return 1 }
        func bezier(_ a: Double, _ b: Double, _ t: Double) -> Double { 3 * a * (1 - t) * (1 - t) * t + 3 * b * (1 - t) * t * t + t * t * t }
        var low = 0.0, high = 1.0
        for _ in 0..<24 { let middle = (low + high) / 2; if bezier(0.32, 0, middle) < time { low = middle } else { high = middle } }
        return bezier(0.72, 1, (low + high) / 2)
    }

    public func at(_ now: Date) -> (size: CGSize, radius: Double, shown: Double, over: Bool) {
        let since = max(0, now.timeIntervalSince(began)), k = Self.eased(since / Self.way)
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * k }
        return (CGSize(width: mix(Double(from.width), Double(to.width)), height: mix(Double(from.height), Double(to.height))), mix(fromRadius, toRadius),
                min(1, max(0, (since - 0.16) / (Self.fade - 0.16))), since >= Self.way)
    }
}
