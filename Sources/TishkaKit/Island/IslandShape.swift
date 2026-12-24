import SwiftUI

/// The island's one shape, at any size.
///
/// With a `flare` it hangs from the display's top edge like the camera housing does: concave
/// corners where it meets the edge, convex ones below, and the flares lie inside `rect`. Without
/// one it floats: a rounded rectangle, a capsule when the radius is half its height.
struct IslandShape: Shape {
    var flare: CGFloat = 0
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        guard flare > 0 else {
            let r = max(0, min(radius, rect.width / 2, rect.height / 2))
            return Path(roundedRect: rect, cornerRadius: r, style: r * 2 >= rect.height ? .circular : .continuous)
        }
        let f = max(0, min(flare, rect.width / 4, rect.height / 2))
        let r = max(0, min(radius, (rect.width - 2 * f) / 2, rect.height))
        let (x0, x1, y0, y1) = (rect.minX, rect.maxX, rect.minY, rect.maxY)
        var path = Path()
        path.move(to: CGPoint(x: x0, y: y0))
        path.addArc(tangent1End: CGPoint(x: x0 + f, y: y0), tangent2End: CGPoint(x: x0 + f, y: y0 + f), radius: f)
        path.addArc(tangent1End: CGPoint(x: x0 + f, y: y1), tangent2End: CGPoint(x: x0 + f + r, y: y1), radius: r)
        path.addArc(tangent1End: CGPoint(x: x1 - f, y: y1), tangent2End: CGPoint(x: x1 - f, y: y1 - r), radius: r)
        path.addArc(tangent1End: CGPoint(x: x1 - f, y: y0), tangent2End: CGPoint(x: x1, y: y0), radius: f)
        path.addLine(to: CGPoint(x: x1, y: y0))
        path.closeSubpath()
        return path
    }
}
