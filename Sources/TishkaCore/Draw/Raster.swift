import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Draws `VectorCanvas` pictures into memory with nothing but arithmetic, for the shells whose system has no Core Graphics.
/// The Mac's `VectorPainter` is the measure: a test holds the two side by side.
///
/// ponytail: how much of a pixel a path covers is summed up from its edges, so where two edges of one path cross inside a
/// pixel that pixel is a little off, and a path cannot punch a hole in another part of itself unless it runs the other way.
/// Count the crossings on a finer grid if a look ever needs more.
public final class Raster {
    public let width: Int, height: Int
    /// Red, green, blue and alpha, premultiplied. The top row comes first.
    public var pixels: [SIMD4<Float>]

    public init(width: Int, height: Int) {
        self.width = max(0, width); self.height = max(0, height)
        pixels = Array(repeating: .zero, count: self.width * self.height)
    }

    public func clear(_ color: RGBA = .clear) {
        let value = color.light
        pixels.withUnsafeMutableBufferPointer { $0.update(repeating: value) }
    }

    /// Blue first, a byte for each part, premultiplied: what a Windows bitmap holds.
    public func packed() -> [UInt32] {
        pixels.map { light in
            let v = (light.clamped(lowerBound: .zero, upperBound: SIMD4(repeating: 1)) * 255).rounded(.toNearestOrAwayFromZero)
            return UInt32(v.w) << 24 | UInt32(v.x) << 16 | UInt32(v.y) << 8 | UInt32(v.z)
        }
    }

    // MARK: Pictures

    /// Draws `canvas` over what is there.
    /// - Parameters:
    ///   - origin: where the canvas's own zero lies, in its units.
    ///   - scale: pixels for one of its units.
    public func draw(_ canvas: VectorCanvas, origin: CGPoint = .zero, scale: Double) {
        let place = Affine.translation(Double(origin.x), Double(origin.y)).then(.scale(scale, scale))
        let shapes = canvas.shapes
        var index = 0
        while index < shapes.count {
            let shape = shapes[index]
            var end = index + 1
            if shape.blur * scale < 0.05 {
                paint(shape, place, blend: shape.blend, clip: shape.clip.map { coverage($0.applying(place)) })
            } else {
                // Light adds up, so neighbours that are equally soft can be blurred in one go.
                if shape.blend == .plusLighter {
                    while end < shapes.count, shapes[end].blur == shape.blur, shapes[end].blend == .plusLighter, shapes[end].clip == shape.clip { end += 1 }
                }
                soften(shapes[index..<end], place, sigma: shape.blur * scale)
            }
            index = end
        }
    }

    /// One colour, as thick as `mask` says.
    func fill(_ mask: Coverage, _ color: RGBA, blend: BlendMode = .normal) { lay(mask, .flat(color.light), blend) }

    /// Only what `mask` covers stays.
    func keep(_ mask: Coverage) {
        pixels.withUnsafeMutableBufferPointer { pixels in
            for y in 0..<height {
                let row = y * width
                guard y >= mask.y, y < mask.y + mask.height else {
                    for x in 0..<width { pixels[row + x] = .zero }
                    continue
                }
                let from = (y - mask.y) * mask.width - mask.x
                for x in 0..<width {
                    let inside = x >= mask.x && x < mask.x + mask.width ? mask.values[from + x] : 0
                    if inside < 1 { pixels[row + x] *= inside }
                }
            }
        }
    }

    // MARK: One shape

    private func paint(_ shape: VectorShape, _ place: Affine, blend: BlendMode, clip: Coverage?) {
        var mask = shape.stroke.map { coverage(stroke: shape.path.applying(place), width: $0.width * place.meanScale, cap: $0.cap) }
            ?? coverage(shape.path.applying(place))
        if let clip { mask.clip(to: clip) }
        lay(mask, Ink(shape.paint, place), blend)
    }

    private func lay(_ mask: Coverage, _ ink: Ink, _ blend: BlendMode) {
        let left = max(0, mask.x), right = min(width, mask.x + mask.width), top = max(0, mask.y), bottom = min(height, mask.y + mask.height)
        guard left < right, top < bottom else { return }
        let one = SIMD4<Float>(repeating: 1)
        pixels.withUnsafeMutableBufferPointer { pixels in
            mask.values.withUnsafeBufferPointer { values in
                for y in top..<bottom {
                    let row = y * width, from = (y - mask.y) * mask.width - mask.x
                    for x in left..<right {
                        let covered = values[from + x]
                        guard covered > 0.001 else { continue }
                        let new = ink.at(Float(x) + 0.5, Float(y) + 0.5) * covered, old = pixels[row + x]
                        pixels[row + x] = switch blend {
                        case .normal: new + old * (1 - new.w)
                        case .plusLighter: pointwiseMin(new + old, one)
                        case .screen: new + old - new * old
                        }
                    }
                }
            }
        }
    }

    // MARK: Soft shapes

    private func soften(_ shapes: ArraySlice<VectorShape>, _ place: Affine, sigma: Double) {
        guard let first = shapes.first else { return }
        let reach = max(1, Int((sigma * 3).rounded(.up)))
        var box: Bounds?
        for shape in shapes {
            var touched = Bounds(shape.path.applying(place).polylines().flatMap(\.points))
            touched?.grow(by: (shape.stroke?.width ?? 0) * place.meanScale / 2)
            if let touched { box = box?.joined(touched) ?? touched }
        }
        // What lies outside the picture still shines into it.
        guard let box, let area = box.pixels(within: Bounds(-Double(reach), -Double(reach), Double(width + reach), Double(height + reach))) else { return }
        let x = area.x - reach, y = area.y - reach
        let sheet = Raster(width: area.width + 2 * reach, height: area.height + 2 * reach)
        let moved = place.then(.translation(-Double(x), -Double(y)))
        for shape in shapes { sheet.paint(shape, moved, blend: shapes.count > 1 ? .plusLighter : .normal, clip: nil) }
        sheet.blur(Self.kernel(sigma: sigma, reach: reach))

        let clip = first.clip.map { coverage($0.applying(place)) }
        let left = max(0, x), right = min(width, x + sheet.width), top = max(0, y), bottom = min(height, y + sheet.height)
        guard left < right, top < bottom else { return }
        let one = SIMD4<Float>(repeating: 1)
        for row in top..<bottom {
            for column in left..<right {
                let new = sheet.pixels[(row - y) * sheet.width + column - x] * (clip?.at(column, row) ?? 1), old = pixels[row * width + column]
                pixels[row * width + column] = switch first.blend {
                case .normal: new + old * (1 - new.w)
                case .plusLighter: pointwiseMin(new + old, one)
                case .screen: new + old - new * old
                }
            }
        }
    }

    /// Once along the rows and once along the columns.
    private func blur(_ kernel: [Float]) {
        let reach = kernel.count / 2, width = width, height = height
        var between = [SIMD4<Float>](repeating: .zero, count: pixels.count)
        pixels.withUnsafeMutableBufferPointer { pixels in
            between.withUnsafeMutableBufferPointer { between in
                kernel.withUnsafeBufferPointer { kernel in
                    for y in 0..<height {
                        for x in 0..<width {
                            var sum = SIMD4<Float>.zero
                            for k in max(0, reach - x)..<min(kernel.count, width - x + reach) { sum += pixels[y * width + x + k - reach] * kernel[k] }
                            between[y * width + x] = sum
                        }
                    }
                    for y in 0..<height {
                        for x in 0..<width {
                            var sum = SIMD4<Float>.zero
                            for k in max(0, reach - y)..<min(kernel.count, height - y + reach) { sum += between[(y + k - reach) * width + x] * kernel[k] }
                            pixels[y * width + x] = sum
                        }
                    }
                }
            }
        }
    }

    /// A Gaussian, weighed by how much of it falls on each pixel: it changes smoothly with `sigma`, however small.
    private static func kernel(sigma: Double, reach: Int) -> [Float] {
        func below(_ x: Double) -> Double { 0.5 * erfc(-x / (sigma * 2.0.squareRoot())) }
        let weights = (-reach...reach).map { below(Double($0) + 0.5) - below(Double($0) - 0.5) }, whole = weights.reduce(0, +)
        return weights.map { Float($0 / whole) }
    }

    // MARK: Coverage

    /// How much of each pixel a path covers, in this picture's pixels. A path that is not closed counts as closed.
    func coverage(_ path: VectorPath) -> Coverage { coverage(path.polylines().map(\.points)) }

    private func coverage(stroke path: VectorPath, width stroke: Double, cap: LineCap) -> Coverage {
        coverage(path.polylines().flatMap { $0.outline(half: stroke / 2, cap: cap) })
    }

    private func coverage(_ outlines: [[CGPoint]]) -> Coverage {
        guard let area = Bounds(outlines.joined())?.pixels(within: Bounds(0, 0, Double(width), Double(height))) else { return Coverage() }
        var edges = Edges(area)
        for outline in outlines {
            guard var last = outline.last else { continue }
            for point in outline { edges.add(last, point); last = point }
        }
        return edges.coverage()
    }
}

/// How much of each pixel in a rectangle is covered, 0…1.
struct Coverage {
    var x = 0, y = 0, width = 0, height = 0
    var values: [Float] = []

    func at(_ column: Int, _ row: Int) -> Float {
        column >= x && column < x + width && row >= y && row < y + height ? values[(row - y) * width + column - x] : 0
    }

    mutating func clip(to other: Coverage) {
        for row in 0..<height { for column in 0..<width { values[row * width + column] *= other.at(x + column, y + row) } }
    }
}

// MARK: - Edges

/// Sums up how much every edge changes the cover of the pixels to its right. Running over a row then gives the cover itself.
private struct Edges {
    let area: (x: Int, y: Int, width: Int, height: Int)
    let stride: Int
    var sums: [Float]

    init(_ area: (x: Int, y: Int, width: Int, height: Int)) {
        self.area = area
        stride = area.width + 2
        sums = Array(repeating: 0, count: stride * area.height)
    }

    /// What lies left of the area still covers it; what lies right of it does not.
    mutating func add(_ from: CGPoint, _ to: CGPoint) {
        let a = (x: Double(from.x) - Double(area.x), y: Double(from.y) - Double(area.y)), b = (x: Double(to.x) - Double(area.x), y: Double(to.y) - Double(area.y))
        guard a.y != b.y, a.x.isFinite, a.y.isFinite, b.x.isFinite, b.y.isFinite else { return }
        let wide = Double(area.width)
        var cuts = [0.0, 1.0]
        for edge in [0, wide] where (a.x - edge) * (b.x - edge) < 0 { cuts.append((edge - a.x) / (b.x - a.x)) }
        cuts.sort()
        for (start, end) in zip(cuts, cuts.dropFirst()) {
            func point(_ k: Double) -> (x: Double, y: Double) { (min(max(a.x + (b.x - a.x) * k, 0), wide), a.y + (b.y - a.y) * k) }
            line(point(start), point(end))
        }
    }

    private mutating func line(_ from: (x: Double, y: Double), _ to: (x: Double, y: Double)) {
        guard from.y != to.y else { return }
        let way = from.y < to.y ? 1.0 : -1.0, (top, bottom) = from.y < to.y ? (from, to) : (to, from)
        let slope = (bottom.x - top.x) / (bottom.y - top.y)
        let first = max(0, Int(top.y.rounded(.down))), last = min(area.height, Int(bottom.y.rounded(.up)))
        guard first < last else { return }
        var x = top.y < 0 ? top.x - top.y * slope : top.x
        for y in first..<last {
            let high = min(Double(y + 1), bottom.y) - max(Double(y), top.y)
            guard high > 0 else { continue }
            let next = min(max(x + slope * high, 0), Double(area.width)), d = high * way
            let (x0, x1) = x < next ? (x, next) : (next, x)
            let left = Int(x0), right = Int(x1.rounded(.up)), row = y * stride
            if right <= left + 1 {
                let middle = (x + next) / 2 - Double(left)
                sums[row + left] += Float(d - d * middle)
                sums[row + left + 1] += Float(d * middle)
            } else {
                // The edge crosses several pixels of this row: each gets the area right of it.
                let s = 1 / (x1 - x0), f0 = x0 - Double(left), f1 = x1 - Double(right - 1)
                let begin = 0.5 * s * (1 - f0) * (1 - f0), end = 0.5 * s * f1 * f1
                sums[row + left] += Float(d * begin)
                if right == left + 2 {
                    sums[row + left + 1] += Float(d * (1 - begin - end))
                } else {
                    let second = s * (1.5 - f0)
                    sums[row + left + 1] += Float(d * (second - begin))
                    for column in (left + 2)..<(right - 1) { sums[row + column] += Float(d * s) }
                    sums[row + right - 1] += Float(d * (1 - second - Double(right - left - 3) * s - end))
                }
                sums[row + right] += Float(d * end)
            }
            x = next
        }
    }

    func coverage() -> Coverage {
        var out = Coverage(x: area.x, y: area.y, width: area.width, height: area.height, values: Array(repeating: 0, count: area.width * area.height))
        for y in 0..<area.height {
            var sum: Float = 0
            for x in 0..<area.width {
                sum += sums[y * stride + x]
                out.values[y * area.width + x] = min(abs(sum), 1)
            }
        }
        return out
    }
}

private struct Bounds {
    var x0, y0, x1, y1: Double
    init(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) { self.x0 = x0; self.y0 = y0; self.x1 = x1; self.y1 = y1 }

    init?(_ points: some Sequence<CGPoint>) {
        self.init(.infinity, .infinity, -.infinity, -.infinity)
        for p in points { x0 = min(x0, Double(p.x)); y0 = min(y0, Double(p.y)); x1 = max(x1, Double(p.x)); y1 = max(y1, Double(p.y)) }
        guard x0 <= x1, x0.isFinite, y0.isFinite, x1.isFinite, y1.isFinite else { return nil }
    }

    mutating func grow(by d: Double) { x0 -= d; y0 -= d; x1 += d; y1 += d }
    func joined(_ o: Bounds) -> Bounds { Bounds(min(x0, o.x0), min(y0, o.y0), max(x1, o.x1), max(y1, o.y1)) }

    /// The whole pixels touched inside `limits`. nil: none.
    func pixels(within limits: Bounds) -> (x: Int, y: Int, width: Int, height: Int)? {
        let left = max(x0, limits.x0).rounded(.down), top = max(y0, limits.y0).rounded(.down)
        let right = min(x1, limits.x1).rounded(.up), bottom = min(y1, limits.y1).rounded(.up)
        return left < right && top < bottom ? (Int(left), Int(top), Int(right - left), Int(bottom - top)) : nil
    }
}

// MARK: - Lines

/// One stretch of a path as straight lines.
struct Polyline {
    var points: [CGPoint] = []
    var closed = false

    /// What a pen `half` wide to either side covers, as outlines to fill.
    func outline(half: Double, cap: LineCap) -> [[CGPoint]] {
        var line: [(x: Double, y: Double)] = []
        for p in points where line.last.map({ hypot($0.x - Double(p.x), $0.y - Double(p.y)) > 1e-6 }) ?? true { line.append((Double(p.x), Double(p.y))) }
        if closed, line.count > 1, let a = line.first, let b = line.last, hypot(a.x - b.x, a.y - b.y) <= 1e-6 { line.removeLast() }
        guard let first = line.first, half > 0 else { return [] }
        func at(_ p: (x: Double, y: Double), _ angle: Double) -> CGPoint { CGPoint(x: p.x + half * cos(angle), y: p.y + half * sin(angle)) }
        /// Both ends included.
        func arc(_ p: (x: Double, y: Double), from: Double, by turn: Double) -> [CGPoint] {
            let steps = max(1, Int((abs(turn) / 0.35 * max(1, half.squareRoot() / 2)).rounded(.up)))
            return (0...steps).map { at(p, from + turn * Double($0) / Double(steps)) }
        }
        guard line.count > 1 else { return cap == .round ? [arc(first, from: 0, by: 2 * .pi)] : [] }

        /// The line's right-hand side as it is walked, with a round join on the outside of every bend.
        func side(_ line: [(x: Double, y: Double)]) -> [CGPoint] {
            var out: [CGPoint] = []
            let count = line.count, bends = closed ? count : count - 1
            func normal(_ i: Int) -> Double { let a = line[i % count], b = line[(i + 1) % count]; return atan2(b.y - a.y, b.x - a.x) + .pi / 2 }
            if !closed { out.append(at(line[0], normal(0))) }
            for i in (closed ? 0 : 1)..<bends {
                let before = normal((i + count - 1) % count), after = normal(i)
                let turn = remainder(after - before, 2 * .pi)
                if abs(turn) < 0.3 {
                    let middle = before + turn / 2, reach = half / cos(turn / 2)
                    out.append(CGPoint(x: line[i].x + reach * cos(middle), y: line[i].y + reach * sin(middle)))
                } else if turn < 0 {
                    out += arc(line[i], from: before, by: turn)
                } else {
                    out += [at(line[i], before), CGPoint(x: line[i].x, y: line[i].y), at(line[i], after)]
                }
            }
            if !closed { out.append(at(line[count - 1], normal(count - 2))) }
            return out
        }
        let there = side(line), back = side(line.reversed())
        if closed { return [there, back] }
        guard cap == .round else { return [there + back] }
        func heading(_ a: (x: Double, y: Double), _ b: (x: Double, y: Double)) -> Double { atan2(b.y - a.y, b.x - a.x) }
        let end = line[line.count - 1], start = line[0]
        return [there + arc(end, from: heading(line[line.count - 2], end) + .pi / 2, by: -.pi)
                + back + arc(start, from: heading(line[1], start) + .pi / 2, by: -.pi)]
    }
}

extension VectorPath {
    /// Curves as lines that stay within a tenth of a unit of them.
    func polylines() -> [Polyline] {
        var out: [Polyline] = [], now = Polyline()
        func finish() { if !now.points.isEmpty { out.append(now) }; now = Polyline() }
        func steps(_ bend: Double) -> Int { min(64, max(1, Int((bend * 7.5).squareRoot().rounded(.up)))) }
        for element in elements {
            let from = now.points.last ?? out.last?.points.first ?? .zero
            switch element {
            case .move(let p):
                finish()
                now.points = [p]
                continue
            case .close:
                now.closed = true
                finish()
                continue
            default: if now.points.isEmpty { now.points = [from] }
            }
            let a = (x: Double(from.x), y: Double(from.y))
            switch element {
            case .move, .close: break
            case .line(let p): now.points.append(p)
            case .quad(let p, let control):
                let c = (x: Double(control.x), y: Double(control.y)), b = (x: Double(p.x), y: Double(p.y))
                let count = steps(hypot(a.x - 2 * c.x + b.x, a.y - 2 * c.y + b.y) / 3)
                for n in 1...count {
                    let t = Double(n) / Double(count), u = 1 - t
                    now.points.append(CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x, y: u * u * a.y + 2 * u * t * c.y + t * t * b.y))
                }
            case .cubic(let p, let control1, let control2):
                let c = (x: Double(control1.x), y: Double(control1.y)), d = (x: Double(control2.x), y: Double(control2.y)), b = (x: Double(p.x), y: Double(p.y))
                let count = steps(max(hypot(a.x - 2 * c.x + d.x, a.y - 2 * c.y + d.y), hypot(c.x - 2 * d.x + b.x, c.y - 2 * d.y + b.y)))
                for n in 1...count {
                    let t = Double(n) / Double(count), u = 1 - t, k0 = u * u * u, k1 = 3 * u * u * t, k2 = 3 * u * t * t, k3 = t * t * t
                    now.points.append(CGPoint(x: k0 * a.x + k1 * c.x + k2 * d.x + k3 * b.x, y: k0 * a.y + k1 * c.y + k2 * d.y + k3 * b.y))
                }
            }
        }
        finish()
        return out
    }
}

// MARK: - Paint

/// A `Paint` in pixels, with its colours worked out beforehand.
private enum Ink {
    case flat(SIMD4<Float>)
    case linear([SIMD4<Float>], x: Float, y: Float, dx: Float, dy: Float)
    case radial([SIMD4<Float>], x: Float, y: Float, from: Float, by: Float)
    case angular([SIMD4<Float>], x: Float, y: Float, angle: Float)

    init(_ paint: Paint, _ place: Affine) {
        switch paint {
        case .color(let color): self = .flat(color.light)
        case .linear(let stops, let from, let to):
            let a = place.apply(from), b = place.apply(to), dx = Double(b.x - a.x), dy = Double(b.y - a.y), long = max(dx * dx + dy * dy, 1e-12)
            self = .linear(Self.ramp(stops), x: Float(a.x), y: Float(a.y), dx: Float(dx / long), dy: Float(dy / long))
        case .radial(let stops, let center, let inner, let outer):
            let c = place.apply(center), way = (outer - inner) * place.meanScale
            self = .radial(Self.ramp(stops), x: Float(c.x), y: Float(c.y), from: Float(inner * place.meanScale), by: Float(1 / (abs(way) < 1e-9 ? 1e-9 : way)))
        case .angular(let stops, let center, let angle):
            let c = place.apply(center)
            self = .angular(Self.ramp(stops), x: Float(c.x), y: Float(c.y), angle: Float(angle))
        }
    }

    @inline(__always) func at(_ px: Float, _ py: Float) -> SIMD4<Float> {
        func pick(_ ramp: [SIMD4<Float>], _ t: Float) -> SIMD4<Float> { ramp[Int(min(max(t, 0), 1) * Float(Self.shades - 1) + 0.5)] }
        switch self {
        case .flat(let color): return color
        case .linear(let ramp, let x, let y, let dx, let dy): return pick(ramp, (px - x) * dx + (py - y) * dy)
        case .radial(let ramp, let x, let y, let from, let by): return pick(ramp, (((px - x) * (px - x) + (py - y) * (py - y)).squareRoot() - from) * by)
        case .angular(let ramp, let x, let y, let angle):
            let turn = (atan2f(py - y, px - x) - angle) / (2 * .pi)
            return pick(ramp, turn - turn.rounded(.down))
        }
    }

    private static let shades = 512

    private static func ramp(_ stops: [GradientStop]) -> [SIMD4<Float>] {
        guard let first = stops.first, let last = stops.last else { return Array(repeating: .zero, count: shades) }
        var next = 0
        return (0..<shades).map { index in
            let t = Double(index) / Double(shades - 1)
            while next < stops.count, stops[next].location <= t { next += 1 }
            if next == 0 { return first.color.light }
            if next == stops.count { return last.color.light }
            let a = stops[next - 1], b = stops[next]
            return RGBA.mix(a.color, b.color, (t - a.location) / max(b.location - a.location, 1e-9)).light
        }
    }
}

private extension RGBA {
    /// Premultiplied.
    var light: SIMD4<Float> { SIMD4(Float(r * a), Float(g * a), Float(b * a), Float(a)) }
}
