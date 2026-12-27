import AppKit
import Testing
@testable import TishkaCore
@testable import TishkaKit

/// The portable painter beside the Mac's own: he looks the same wherever he lives.
@MainActor struct RasterTests {
    /// What Core Graphics makes of a canvas on black, top row first.
    private static func measure(_ canvas: VectorCanvas, _ size: CGSize, _ origin: CGPoint, _ scale: Double) throws -> [SIMD4<Float>] {
        let image = try #require(VectorPainter().image(canvas, size: size, origin: origin, scale: scale))
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return stride(from: 0, to: bytes.count, by: 4).map { (at: Int) -> SIMD4<Float> in
            let pixel = SIMD4<UInt8>(bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3])
            return SIMD4<Float>(pixel) / 255
        }
    }

    @Test(arguments: MascotForm.allCases) func everyFormLooksAsOnTheMac(_ form: MascotForm) throws {
        for mood in Mood.allCases {
            let frame = MascotFrame(time: 1003.4, mood: mood, moodStart: 1000, stirred: 1002, look: MascotLook(form: form))
            let canvas = Mascot.draw(frame, size: 52), room = 13.0, scale = 1.5
            let size = CGSize(width: 52 * form.aspect + 2 * room, height: 52 + 2 * room), origin = CGPoint(x: room, y: room)
            let theirs = try Self.measure(canvas, size, origin, scale)
            let ours = Raster(width: Int((size.width * scale).rounded(.up)), height: Int((size.height * scale).rounded(.up)))
            ours.draw(canvas, origin: origin, scale: scale)
            try #require(theirs.count == ours.pixels.count)
            var sum: Float = 0, worst: Float = 0
            for (a, b) in zip(ours.pixels, theirs) {
                let gap: SIMD4<Float> = a - b, off: Float = max(abs(gap.x), abs(gap.y), abs(gap.z))
                sum += off
                worst = max(worst, off)
            }
            let mean = sum / Float(theirs.count)
            if ProcessInfo.processInfo.environment["TISHKA_RASTER"] != nil { print("raster \(form) \(mood) mean \(mean) worst \(worst)") }
            #expect(mean < 0.01, "\(form) \(mood): off by \(mean) on average, \(worst) at worst")
        }
    }
}
