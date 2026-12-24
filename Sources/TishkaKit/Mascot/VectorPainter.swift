import Accelerate
import CoreGraphics
import TishkaCore

/// Draws `VectorCanvas` pictures with Core Graphics, into bitmaps it keeps for the next one.
///
/// SwiftUI's `Canvas` could do this, but its first frame brings up a Metal renderer that holds 80 MB for as long
/// as the app lives. For a picture of 22 points the processor needs a fraction of a millisecond and no memory to speak of.
@MainActor final class VectorPainter {
    private var sheet: Sheet?            // the picture
    private var soft: Sheet?             // blurred shapes, before they are laid over it
    private var between: Sheet?          // what the first pass of the blur leaves for the second

    /// The picture of `canvas` on a clear ground.
    /// - Parameters:
    ///   - size: how much of the plane to show, in points.
    ///   - origin: where the canvas's own zero lies in it.
    func image(_ canvas: VectorCanvas, size: CGSize, origin: CGPoint = .zero, scale: CGFloat) -> CGImage? {
        let width = Int((size.width * scale).rounded(.up)), height = Int((size.height * scale).rounded(.up))
        guard width > 0, height > 0, width <= 8192, height <= 8192 else { return nil }
        if sheet?.width != width || sheet?.height != height {
            sheet = Sheet(width, height); soft = Sheet(width, height); between = Sheet(width, height)
        }
        guard let sheet, let soft else { return nil }
        // The canvas grows downwards, Core Graphics upwards.
        let plane = CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: origin.x * scale, ty: CGFloat(height) - origin.y * scale)
        sheet.context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        for sheet in [sheet, soft] { sheet.context.saveGState(); sheet.context.concatenate(plane) }
        defer { for sheet in [sheet, soft] { sheet.context.restoreGState() } }

        let shapes = canvas.shapes
        var index = 0
        while index < shapes.count {
            let shape = shapes[index]
            var end = index + 1
            if shape.blur * scale < 0.05 {
                draw(shape, in: sheet.context, blend: shape.blend, clip: shape.clip)
            } else {
                // Light adds up, so neighbours that are equally soft can be blurred in one go.
                if shape.blend == .plusLighter {
                    while end < shapes.count, shapes[end].blur == shape.blur, shapes[end].blend == .plusLighter, shapes[end].clip == shape.clip { end += 1 }
                }
                drawSoft(shapes[index..<end], plane: plane, sigma: shape.blur * scale)
            }
            index = end
        }
        return sheet.context.makeImage()
    }

    // MARK: One shape

    private func draw(_ shape: VectorShape, in context: CGContext, blend: BlendMode, clip: VectorPath?) {
        context.saveGState()
        defer { context.restoreGState() }
        if let clip { context.addPath(clip.cgPath); context.clip() }
        context.setBlendMode(blend == .normal ? .normal : blend == .screen ? .screen : .plusLighter)
        context.addPath(shape.path.cgPath)
        if let stroke = shape.stroke {
            context.setLineWidth(stroke.width)
            context.setLineCap(stroke.cap == .round ? .round : stroke.cap == .square ? .square : .butt)
            context.setLineJoin(stroke.join == .round ? .round : stroke.join == .bevel ? .bevel : .miter)
        }
        let rule: CGPathFillRule = shape.evenOdd ? .evenOdd : .winding
        if case .color(let c) = shape.paint {
            if shape.stroke == nil {
                context.setFillColor(red: c.r, green: c.g, blue: c.b, alpha: c.a)
                context.fillPath(using: rule)
            } else {
                context.setStrokeColor(red: c.r, green: c.g, blue: c.b, alpha: c.a)
                context.strokePath()
            }
            return
        }
        if shape.stroke == nil { context.clip(using: rule) } else { context.replacePathWithStrokedPath(); context.clip() }
        let everywhere: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        switch shape.paint {
        case .color: break
        case .linear(let stops, let from, let to):
            if let gradient = Self.gradient(stops) { context.drawLinearGradient(gradient, start: from, end: to, options: everywhere) }
        case .radial(let stops, let center, let inner, let outer):
            if let gradient = Self.gradient(stops) {
                context.drawRadialGradient(gradient, startCenter: center, startRadius: inner, endCenter: center, endRadius: outer, options: everywhere)
            }
        case .angular(let stops, let center, let angle):
            if let gradient = Self.gradient(stops) { CGContextDrawConicGradient(context, gradient, center, angle) }
        }
    }

    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    private static func gradient(_ stops: [GradientStop]) -> CGGradient? {
        CGGradient(colorSpace: space, colorComponents: stops.flatMap { [$0.color.r, $0.color.g, $0.color.b, $0.color.a] },
                   locations: stops.map { CGFloat($0.location) }, count: stops.count)
    }

    // MARK: Soft shapes

    /// Shapes of one softness: drawn aside, blurred together, laid over the picture. Only the rectangle they
    /// touch is worked on.
    private func drawSoft(_ shapes: ArraySlice<VectorShape>, plane: CGAffineTransform, sigma: Double) {
        guard let sheet, let soft, let first = shapes.first else { return }
        let kernel = Self.kernel(sigma: sigma), reach = CGFloat(kernel.count / 2 + 1)
        var touched = CGRect.null
        for shape in shapes {
            let half = (shape.stroke?.width ?? 0) * (shape.stroke?.join == .miter ? 5 : 0.5)
            touched = touched.union(shape.path.cgPath.boundingBoxOfPath.insetBy(dx: -half, dy: -half))
        }
        let whole = CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height)
        let box = touched.applying(plane).insetBy(dx: -reach, dy: -reach).integral.intersection(whole)
        guard !box.isNull, box.width >= 1, box.height >= 1 else { return }

        soft.context.saveGState()
        soft.context.concatenate(plane.inverted())
        soft.context.clear(box)
        soft.context.restoreGState()
        for shape in shapes { draw(shape, in: soft.context, blend: shapes.count > 1 ? .plusLighter : .normal, clip: nil) }
        blur(box, kernel)

        guard let picture = soft.image(of: box) else { return }
        let context = sheet.context
        context.saveGState()
        if let clip = first.clip { context.addPath(clip.cgPath); context.clip() }
        context.concatenate(plane.inverted())
        context.setBlendMode(first.blend == .normal ? .normal : first.blend == .screen ? .screen : .plusLighter)
        context.interpolationQuality = .none
        context.draw(picture, in: box)
        context.restoreGState()
    }

    /// `box` of the soft sheet through the kernel, once along the rows and once along the columns.
    private func blur(_ box: CGRect, _ kernel: [Int16]) {
        guard let soft, let between else { return }
        var from = soft.pixels(box), to = between.pixels(box), clear: [UInt8] = [0, 0, 0, 0]
        let length = UInt32(kernel.count), flags = vImage_Flags(kvImageBackgroundColorFill | kvImageDoNotTile)
        vImageConvolve_ARGB8888(&from, &to, nil, 0, 0, kernel, 1, length, Self.whole, &clear, flags)
        vImageConvolve_ARGB8888(&to, &from, nil, 0, 0, kernel, length, 1, Self.whole, &clear, flags)
    }

    /// What the weights of a kernel add up to.
    private static let whole: Int32 = 1 << 14

    /// A Gaussian, weighed by how much of it falls on each pixel: it changes smoothly with `sigma`, however small.
    static func kernel(sigma: Double) -> [Int16] {
        let reach = max(1, Int((sigma * 3).rounded(.up)))
        func below(_ x: Double) -> Double { 0.5 * erfc(-x / (sigma * 2.0.squareRoot())) }
        var weights = (-reach...reach).map { Int16(((below(Double($0) + 0.5) - below(Double($0) - 0.5)) * Double(whole)).rounded()) }
        weights[reach] += Int16(whole - weights.reduce(0) { $0 + Int32($1) })
        return weights
    }
}

/// A bitmap that can be drawn on, and read in parts.
@MainActor private final class Sheet {
    let context: CGContext, width: Int, height: Int

    init?(_ width: Int, _ height: Int) {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: Self.layout) else { return nil }
        self.context = context; self.width = width; self.height = height
    }

    private static let layout = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    /// The pixels in `box` (whole pixels, y up, as the context counts them).
    func pixels(_ box: CGRect) -> vImage_Buffer {
        let row = height - Int(box.maxY)   // in memory the top row comes first
        return vImage_Buffer(data: context.data! + row * context.bytesPerRow + Int(box.minX) * 4,
                             height: vImagePixelCount(box.height), width: vImagePixelCount(box.width), rowBytes: context.bytesPerRow)
    }

    /// Those pixels as an image that borrows them: to be drawn at once.
    func image(of box: CGRect) -> CGImage? {
        let part = pixels(box)
        guard let provider = CGDataProvider(dataInfo: nil, data: part.data, size: part.rowBytes * Int(part.height - 1) + Int(part.width) * 4, releaseData: { _, _, _ in }),
              let space = context.colorSpace else { return nil }
        return CGImage(width: Int(part.width), height: Int(part.height), bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: part.rowBytes, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: Self.layout), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

extension VectorPath {
    var cgPath: CGPath {
        let path = CGMutablePath()
        for element in elements {
            switch element {
            case .move(let p): path.move(to: p)
            case .line(let p): path.addLine(to: p)
            case .quad(let p, let c): path.addQuadCurve(to: p, control: c)
            case .cubic(let p, let a, let b): path.addCurve(to: p, control1: a, control2: b)
            case .close: path.closeSubpath()
            }
        }
        return path
    }
}
