import Foundation
#if canImport(CoreGraphics)
import CoreGraphics   // CGPoint's Equatable lives here on Apple platforms; elsewhere Foundation has it
#endif

// A tiny, portable vector drawing model.
//
// Tishka's looks are data: the mascot is drawn into a `VectorCanvas`, which records a flat list
// of filled and stroked shapes in absolute coordinates. Each platform shell replays that list
// with whatever it has (SwiftUI's Canvas on macOS, Direct2D or Cairo elsewhere), and `svg()`
// turns it into a file. The character is therefore defined once, for every platform.
//
// Deliberately small: paths, solid and gradient paints, strokes, per-shape opacity, one clip, and
// the two things light needs: a Gaussian blur and additive blending, both per shape. No text, no
// nested layers, no filters beyond that: each would have to be reimplemented per platform.

public struct RGBA: Sendable, Equatable {
    public var r: Double, g: Double, b: Double, a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    /// `RGBA(hex: 0xFF9F0A)`.
    public init(hex: UInt32, alpha: Double = 1) {
        self.init(Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255, alpha)
    }
    public static let black = RGBA(0, 0, 0), white = RGBA(1, 1, 1), clear = RGBA(0, 0, 0, 0)
    public func opacity(_ k: Double) -> RGBA { RGBA(r, g, b, a * k) }
    public static func mix(_ x: RGBA, _ y: RGBA, _ k: Double) -> RGBA {
        RGBA(x.r + (y.r - x.r) * k, x.g + (y.g - x.g) * k, x.b + (y.b - x.b) * k, x.a + (y.a - x.a) * k)
    }
}

public struct GradientStop: Sendable, Equatable {
    public var color: RGBA
    public var location: Double   // 0…1
    public init(_ color: RGBA, at location: Double) { self.color = color; self.location = location }
}

public enum Paint: Sendable, Equatable {
    case color(RGBA)
    case linear([GradientStop], from: CGPoint, to: CGPoint)
    case radial([GradientStop], center: CGPoint, startRadius: Double, endRadius: Double)
    /// A sweep around `center`: location 0 is at `angle` (radians, 0 pointing right) and locations
    /// grow clockwise on screen, as arcs do.
    case angular([GradientStop], center: CGPoint, angle: Double)
}

/// How a shape meets what is already under it.
public enum BlendMode: String, Sendable {
    case normal
    /// Light adds up: the way glows overlap on a black island.
    case plusLighter
    case screen
}

public enum LineCap: String, Sendable { case butt, round, square }
public enum LineJoin: String, Sendable { case miter, round, bevel }

public struct StrokeStyle: Sendable, Equatable {
    public var width: Double
    public var cap: LineCap
    public var join: LineJoin
    public init(width: Double, cap: LineCap = .round, join: LineJoin = .round) { self.width = width; self.cap = cap; self.join = join }
}

/// 2D affine transform: x' = a·x + c·y + tx, y' = b·x + d·y + ty.
public struct Affine: Sendable, Equatable {
    public var a = 1.0, b = 0.0, c = 0.0, d = 1.0, tx = 0.0, ty = 0.0
    public static let identity = Affine()
    public init() {}
    public init(a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double) {
        self.a = a; self.b = b; self.c = c; self.d = d; self.tx = tx; self.ty = ty
    }
    public static func translation(_ x: Double, _ y: Double) -> Affine { Affine(a: 1, b: 0, c: 0, d: 1, tx: x, ty: y) }
    public static func scale(_ x: Double, _ y: Double) -> Affine { Affine(a: x, b: 0, c: 0, d: y, tx: 0, ty: 0) }
    public static func rotation(_ radians: Double) -> Affine {
        Affine(a: cos(radians), b: sin(radians), c: -sin(radians), d: cos(radians), tx: 0, ty: 0)
    }
    /// Rotation, or scale, about a point other than the origin.
    public static func rotation(_ radians: Double, around p: CGPoint) -> Affine {
        translation(-Double(p.x), -Double(p.y)).then(rotation(radians)).then(translation(Double(p.x), Double(p.y)))
    }
    public static func scale(_ x: Double, _ y: Double, around p: CGPoint) -> Affine {
        translation(-Double(p.x), -Double(p.y)).then(scale(x, y)).then(translation(Double(p.x), Double(p.y)))
    }
    /// `self` first, then `next`.
    public func then(_ next: Affine) -> Affine {
        Affine(a: a * next.a + b * next.c, b: a * next.b + b * next.d,
               c: c * next.a + d * next.c, d: c * next.b + d * next.d,
               tx: tx * next.a + ty * next.c + next.tx, ty: tx * next.b + ty * next.d + next.ty)
    }
    public func apply(_ p: CGPoint) -> CGPoint {
        CGPoint(x: a * Double(p.x) + c * Double(p.y) + tx, y: b * Double(p.x) + d * Double(p.y) + ty)
    }
    /// How much lengths grow on average (stroke widths, radii).
    public var meanScale: Double { abs(a * d - b * c).squareRoot() }
}

/// A path in absolute coordinates. The building methods mirror CoreGraphics' names.
public struct VectorPath: Sendable, Equatable {
    public enum Element: Sendable, Equatable {
        case move(CGPoint)
        case line(CGPoint)
        case quad(CGPoint, control: CGPoint)
        case cubic(CGPoint, control1: CGPoint, control2: CGPoint)
        case close
    }
    public private(set) var elements: [Element] = []
    public init() {}
    public init(_ build: (inout VectorPath) -> Void) { build(&self) }
    public var isEmpty: Bool { elements.isEmpty }

    public mutating func move(to p: CGPoint) { elements.append(.move(p)) }
    public mutating func addLine(to p: CGPoint) { elements.append(.line(p)) }
    public mutating func addQuadCurve(to p: CGPoint, control: CGPoint) { elements.append(.quad(p, control: control)) }
    public mutating func addCurve(to p: CGPoint, control1: CGPoint, control2: CGPoint) {
        elements.append(.cubic(p, control1: control1, control2: control2))
    }
    public mutating func closeSubpath() { elements.append(.close) }
    public mutating func addPath(_ other: VectorPath) { elements.append(contentsOf: other.elements) }

    public mutating func addLines(_ points: [CGPoint]) {
        guard let first = points.first else { return }
        move(to: first)
        for p in points.dropFirst() { addLine(to: p) }
    }

    public mutating func addRect(_ r: CGRect) {
        addLines([CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)])
        closeSubpath()
    }

    public mutating func addEllipse(in r: CGRect) {
        let rx = Double(r.width) / 2, ry = Double(r.height) / 2, cx = Double(r.midX), cy = Double(r.midY)
        let k = 0.5522847498307936   // cubic approximation of a quarter circle
        move(to: CGPoint(x: cx + rx, y: cy))
        addCurve(to: CGPoint(x: cx, y: cy + ry), control1: CGPoint(x: cx + rx, y: cy + ry * k), control2: CGPoint(x: cx + rx * k, y: cy + ry))
        addCurve(to: CGPoint(x: cx - rx, y: cy), control1: CGPoint(x: cx - rx * k, y: cy + ry), control2: CGPoint(x: cx - rx, y: cy + ry * k))
        addCurve(to: CGPoint(x: cx, y: cy - ry), control1: CGPoint(x: cx - rx, y: cy - ry * k), control2: CGPoint(x: cx - rx * k, y: cy - ry))
        addCurve(to: CGPoint(x: cx + rx, y: cy), control1: CGPoint(x: cx + rx * k, y: cy - ry), control2: CGPoint(x: cx + rx, y: cy - ry * k))
        closeSubpath()
    }

    public mutating func addCircle(center: CGPoint, radius: Double) {
        addEllipse(in: CGRect(x: Double(center.x) - radius, y: Double(center.y) - radius, width: radius * 2, height: radius * 2))
    }

    /// Corner radii are clamped to half the shorter side.
    public mutating func addRoundedRect(in r: CGRect, cornerRadius: Double) {
        let rad = max(0, min(cornerRadius, Double(min(r.width, r.height)) / 2))
        guard rad > 0 else { addRect(r); return }
        let k = 0.5522847498307936 * rad
        let (x0, y0, x1, y1) = (Double(r.minX), Double(r.minY), Double(r.maxX), Double(r.maxY))
        move(to: CGPoint(x: x0 + rad, y: y0))
        addLine(to: CGPoint(x: x1 - rad, y: y0))
        addCurve(to: CGPoint(x: x1, y: y0 + rad), control1: CGPoint(x: x1 - rad + k, y: y0), control2: CGPoint(x: x1, y: y0 + rad - k))
        addLine(to: CGPoint(x: x1, y: y1 - rad))
        addCurve(to: CGPoint(x: x1 - rad, y: y1), control1: CGPoint(x: x1, y: y1 - rad + k), control2: CGPoint(x: x1 - rad + k, y: y1))
        addLine(to: CGPoint(x: x0 + rad, y: y1))
        addCurve(to: CGPoint(x: x0, y: y1 - rad), control1: CGPoint(x: x0 + rad - k, y: y1), control2: CGPoint(x: x0, y: y1 - rad + k))
        addLine(to: CGPoint(x: x0, y: y0 + rad))
        addCurve(to: CGPoint(x: x0 + rad, y: y0), control1: CGPoint(x: x0, y: y0 + rad - k), control2: CGPoint(x: x0 + rad - k, y: y0))
        closeSubpath()
    }

    /// An arc from `startAngle` to `endAngle` (radians; y grows downwards, so increasing angles run
    /// clockwise on screen). Starts a new subpath if the path is empty, otherwise draws a line to the arc's start.
    public mutating func addArc(center: CGPoint, radius: Double, startAngle: Double, endAngle: Double) {
        let total = endAngle - startAngle
        let pieces = max(1, Int((abs(total) / (Double.pi / 2)).rounded(.up)))
        let step = total / Double(pieces)
        let k = 4.0 / 3.0 * tan(step / 4)
        func point(_ angle: Double) -> CGPoint { CGPoint(x: Double(center.x) + radius * cos(angle), y: Double(center.y) + radius * sin(angle)) }
        let start = point(startAngle)
        if elements.isEmpty { move(to: start) } else { addLine(to: start) }
        for n in 0..<pieces {
            let a0 = startAngle + step * Double(n), a1 = a0 + step
            let p0 = point(a0), p1 = point(a1)
            addCurve(to: p1,
                     control1: CGPoint(x: Double(p0.x) - k * radius * sin(a0), y: Double(p0.y) + k * radius * cos(a0)),
                     control2: CGPoint(x: Double(p1.x) + k * radius * sin(a1), y: Double(p1.y) - k * radius * cos(a1)))
        }
    }

    public func applying(_ t: Affine) -> VectorPath {
        guard t != .identity else { return self }
        var out = VectorPath()
        out.elements = elements.map { element in
            switch element {
            case .move(let p): return .move(t.apply(p))
            case .line(let p): return .line(t.apply(p))
            case .quad(let p, let c): return .quad(t.apply(p), control: t.apply(c))
            case .cubic(let p, let c1, let c2): return .cubic(t.apply(p), control1: t.apply(c1), control2: t.apply(c2))
            case .close: return .close
            }
        }
        return out
    }
}

public extension VectorPath {
    /// SVG path data as far as it needs no arithmetic: absolute M, L, C and Z. Anything else in it: nil.
    init?(svg: String) {
        self.init()
        var command: Character = " ", points: [CGPoint] = [], x: Double?
        let spaced = svg.map { $0 == "," ? " " : "MLCZ".contains($0) ? " \($0) " : String($0) }.joined()
        for word in spaced.split(whereSeparator: \.isWhitespace) {
            if word.count == 1, let letter = word.first, letter.isLetter {
                guard "MLCZ".contains(letter), points.isEmpty, x == nil else { return nil }
                command = letter
                if letter == "Z" { closeSubpath() }
                continue
            }
            guard let number = Double(word), abs(number) < 10_000 else { return nil }
            guard let first = x else { x = number; continue }
            points.append(CGPoint(x: first, y: number)); x = nil
            switch command {
            case "M": move(to: points[0]); command = "L"   // further points after a move are lines
            case "L": addLine(to: points[0])
            case "C": if points.count == 3 { addCurve(to: points[2], control1: points[0], control2: points[1]) } else { continue }
            default: return nil
            }
            points = []
        }
        guard points.isEmpty, x == nil else { return nil }
    }

    /// The path `k` of the way from `a` to `b`, point by point. nil when they are not built alike.
    static func mix(_ a: VectorPath, _ b: VectorPath, _ k: Double) -> VectorPath? {
        guard a.elements.count == b.elements.count else { return nil }
        func way(_ p: CGPoint, _ q: CGPoint) -> CGPoint { CGPoint(x: Double(p.x) + Double(q.x - p.x) * k, y: Double(p.y) + Double(q.y - p.y) * k) }
        var out = VectorPath()
        for pair in zip(a.elements, b.elements) {
            switch pair {
            case let (.move(p), .move(q)): out.move(to: way(p, q))
            case let (.line(p), .line(q)): out.addLine(to: way(p, q))
            case let (.quad(p, c), .quad(q, d)): out.addQuadCurve(to: way(p, q), control: way(c, d))
            case let (.cubic(p, c1, c2), .cubic(q, d1, d2)): out.addCurve(to: way(p, q), control1: way(c1, d1), control2: way(c2, d2))
            case (.close, .close): out.closeSubpath()
            default: return nil
            }
        }
        return out
    }
}

/// One recorded drawing command.
public struct VectorShape: Sendable, Equatable {
    public var path: VectorPath
    public var paint: Paint
    /// nil: filled.
    public var stroke: StrokeStyle?
    public var evenOdd = false
    /// Drawn only inside this path, when set.
    public var clip: VectorPath?
    /// Gaussian blur radius in canvas units; 0 is sharp.
    public var blur = 0.0
    public var blend = BlendMode.normal
}

/// Records shapes. The current transform, opacity and clip apply to what is drawn while they are set.
public struct VectorCanvas: Sendable {
    public private(set) var shapes: [VectorShape] = []
    public private(set) var transform = Affine.identity
    public private(set) var opacity = 1.0
    public private(set) var clip: VectorPath?
    public private(set) var blur = 0.0
    public private(set) var blend = BlendMode.normal
    public init() {}

    public mutating func fill(_ path: VectorPath, _ paint: Paint, evenOdd: Bool = false) {
        add(path, paint, nil, evenOdd)
    }
    public mutating func fill(_ path: VectorPath, _ color: RGBA) { add(path, .color(color), nil, false) }

    public mutating func stroke(_ path: VectorPath, _ paint: Paint, width: Double, cap: LineCap = .round, join: LineJoin = .round) {
        add(path, paint, StrokeStyle(width: width * transform.meanScale, cap: cap, join: join), false)
    }
    public mutating func stroke(_ path: VectorPath, _ color: RGBA, width: Double, cap: LineCap = .round, join: LineJoin = .round) {
        stroke(path, .color(color), width: width, cap: cap, join: join)
    }

    /// Runs `body` with an extra transform (applied before the current one), opacity (multiplied), clip
    /// (replacing the current one: clips do not nest), blur (a radius in the units of `body`, replacing the
    /// current one; each shape is blurred on its own) and/or blend mode, then restores them.
    public mutating func with(transform extra: Affine? = nil, opacity extraOpacity: Double? = nil, clip newClip: VectorPath? = nil,
                              blur newBlur: Double? = nil, blend newBlend: BlendMode? = nil,
                              _ body: (inout VectorCanvas) -> Void) {
        let saved = (transform, opacity, clip, blur, blend)
        if let extra { transform = extra.then(transform) }
        if let extraOpacity { opacity *= extraOpacity }
        if let newClip { clip = newClip.applying(transform) }
        if let newBlur { blur = max(0, newBlur) * transform.meanScale }
        if let newBlend { blend = newBlend }
        body(&self)
        (transform, opacity, clip, blur, blend) = saved
    }

    private mutating func add(_ path: VectorPath, _ paint: Paint, _ stroke: StrokeStyle?, _ evenOdd: Bool) {
        guard opacity > 0.001, !path.isEmpty else { return }
        shapes.append(VectorShape(path: path.applying(transform), paint: resolve(paint), stroke: stroke, evenOdd: evenOdd, clip: clip,
                                  blur: blur, blend: blend))
    }

    private func resolve(_ paint: Paint) -> Paint {
        func fade(_ stops: [GradientStop]) -> [GradientStop] { opacity == 1 ? stops : stops.map { GradientStop($0.color.opacity(opacity), at: $0.location) } }
        switch paint {
        case .color(let c): return .color(c.opacity(opacity))
        case .linear(let stops, let from, let to): return .linear(fade(stops), from: transform.apply(from), to: transform.apply(to))
        case .radial(let stops, let center, let r0, let r1):
            return .radial(fade(stops), center: transform.apply(center), startRadius: r0 * transform.meanScale, endRadius: r1 * transform.meanScale)
        case .angular(let stops, let center, let angle):
            return .angular(fade(stops), center: transform.apply(center), angle: angle + atan2(transform.b, transform.a))
        }
    }
}

// MARK: - SVG

public extension VectorCanvas {
    /// The drawing as a standalone SVG document of the given size.
    func svg(width: Double, height: Double) -> String {
        var defs = "", body = ""
        var id = 0
        func num(_ v: Double) -> String {
            let s = String(format: "%.2f", v)
            return s.hasSuffix(".00") ? String(s.dropLast(3)) : s
        }
        func pt(_ p: CGPoint) -> String { "\(num(Double(p.x))) \(num(Double(p.y)))" }
        func d(_ path: VectorPath) -> String {
            path.elements.map { e in
                switch e {
                case .move(let p): return "M\(pt(p))"
                case .line(let p): return "L\(pt(p))"
                case .quad(let p, let c): return "Q\(pt(c)) \(pt(p))"
                case .cubic(let p, let c1, let c2): return "C\(pt(c1)) \(pt(c2)) \(pt(p))"
                case .close: return "Z"
                }
            }.joined()
        }
        func rgb(_ c: RGBA) -> String {
            String(format: "#%02x%02x%02x", Int((c.r * 255).rounded()), Int((c.g * 255).rounded()), Int((c.b * 255).rounded()))
        }
        func stops(_ list: [GradientStop]) -> String {
            list.map { "<stop offset=\"\(num($0.location))\" stop-color=\"\(rgb($0.color))\" stop-opacity=\"\(num($0.color.a))\"/>" }.joined()
        }
        for shape in shapes {
            var paintAttr: String, alpha = 1.0
            switch shape.paint {
            case .color(let c): paintAttr = rgb(c); alpha = c.a
            case .linear(let list, let from, let to):
                id += 1
                defs += "<linearGradient id=\"g\(id)\" gradientUnits=\"userSpaceOnUse\" x1=\"\(num(Double(from.x)))\" y1=\"\(num(Double(from.y)))\" x2=\"\(num(Double(to.x)))\" y2=\"\(num(Double(to.y)))\">\(stops(list))</linearGradient>"
                paintAttr = "url(#g\(id))"
            case .radial(let list, let center, let r0, let r1):
                id += 1
                // SVG has no start radius: squeeze the stops into r0/r1…1 instead.
                let inner = r1 > 0 ? r0 / r1 : 0
                let moved = list.map { GradientStop($0.color, at: inner + $0.location * (1 - inner)) }
                defs += "<radialGradient id=\"g\(id)\" gradientUnits=\"userSpaceOnUse\" cx=\"\(num(Double(center.x)))\" cy=\"\(num(Double(center.y)))\" r=\"\(num(r1))\">\(stops(moved))</radialGradient>"
                paintAttr = "url(#g\(id))"
            case .angular(let list, _, _):
                // SVG has no sweep gradient: the middle stop stands in for it.
                let middle = list.isEmpty ? RGBA.clear : list[list.count / 2].color
                paintAttr = rgb(middle); alpha = middle.a
            }
            var attrs = "d=\"\(d(shape.path))\""
            if let s = shape.stroke {
                attrs += " fill=\"none\" stroke=\"\(paintAttr)\" stroke-width=\"\(num(s.width))\" stroke-linecap=\"\(s.cap.rawValue)\" stroke-linejoin=\"\(s.join.rawValue)\""
                if alpha < 1 { attrs += " stroke-opacity=\"\(num(alpha))\"" }
            } else {
                attrs += " fill=\"\(paintAttr)\""
                if alpha < 1 { attrs += " fill-opacity=\"\(num(alpha))\"" }
                if shape.evenOdd { attrs += " fill-rule=\"evenodd\"" }
            }
            if let clip = shape.clip {
                id += 1
                defs += "<clipPath id=\"c\(id)\"><path d=\"\(d(clip))\"/></clipPath>"
                attrs += " clip-path=\"url(#c\(id))\""
            }
            if shape.blur > 0 {
                id += 1
                defs += "<filter id=\"f\(id)\" x=\"-100%\" y=\"-100%\" width=\"300%\" height=\"300%\"><feGaussianBlur stdDeviation=\"\(num(shape.blur))\"/></filter>"
                attrs += " filter=\"url(#f\(id))\""
            }
            if shape.blend != .normal { attrs += " style=\"mix-blend-mode:\(shape.blend == .screen ? "screen" : "plus-lighter")\"" }
            body += "<path \(attrs)/>"
        }
        return "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(num(width))\" height=\"\(num(height))\" viewBox=\"0 0 \(num(width)) \(num(height))\">"
            + (defs.isEmpty ? "" : "<defs>\(defs)</defs>") + body + "</svg>"
    }
}
