import SwiftUI
import TishkaCore

// Replays a portable `VectorCanvas` (TishkaCore) with SwiftUI. This is all a platform has to
// provide to draw Tishka.

extension VectorPath {
    var swiftUIPath: Path {
        var path = Path()
        for element in elements {
            switch element {
            case .move(let p): path.move(to: p)
            case .line(let p): path.addLine(to: p)
            case .quad(let p, let control): path.addQuadCurve(to: p, control: control)
            case .cubic(let p, let c1, let c2): path.addCurve(to: p, control1: c1, control2: c2)
            case .close: path.closeSubpath()
            }
        }
        return path
    }
}

extension RGBA {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
}

extension GraphicsContext {
    func draw(_ canvas: VectorCanvas) {
        for shape in canvas.shapes {
            var ctx = self
            if let clip = shape.clip { ctx.clip(to: clip.swiftUIPath) }
            if shape.blend != .normal { ctx.blendMode = shape.blend == .screen ? .screen : .plusLighter }
            if shape.blur > 0 { ctx.addFilter(.blur(radius: shape.blur)) }
            let shading: Shading
            switch shape.paint {
            case .color(let c): shading = .color(c.color)
            case .linear(let stops, let from, let to):
                shading = .linearGradient(Gradient(stops: stops.map { .init(color: $0.color.color, location: $0.location) }), startPoint: from, endPoint: to)
            case .radial(let stops, let center, let r0, let r1):
                shading = .radialGradient(Gradient(stops: stops.map { .init(color: $0.color.color, location: $0.location) }), center: center, startRadius: r0, endRadius: r1)
            case .angular(let stops, let center, let angle):
                shading = .conicGradient(Gradient(stops: stops.map { .init(color: $0.color.color, location: $0.location) }), center: center, angle: .radians(angle))
            }
            let path = shape.path.swiftUIPath
            if let s = shape.stroke {
                let cap: CGLineCap = s.cap == .round ? .round : s.cap == .square ? .square : .butt
                let join: CGLineJoin = s.join == .round ? .round : s.join == .bevel ? .bevel : .miter
                ctx.stroke(path, with: shading, style: SwiftUI.StrokeStyle(lineWidth: s.width, lineCap: cap, lineJoin: join))
            } else {
                ctx.fill(path, with: shading, style: FillStyle(eoFill: shape.evenOdd))
            }
        }
    }
}
