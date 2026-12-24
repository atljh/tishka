import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

extension GazeForm {
    static func draw(_ frame: MascotFrame, style: MascotStyle, size: Double) -> VectorCanvas {
        var canvas = VectorCanvas()
        guard size > 1 else { return canvas }
        let eye = Self.eye(frame, rich: style == .full && size >= 48)
        for side in [-1.0, 1.0] {
            let place = Affine.translation(size * (1 + side * 0.5 + 0.03 * eye.pose.shake), size * 0.5)
            canvas.with(transform: Affine.scale(side * size, size).then(place)) { eye.draw(&$0) }
        }
        return canvas
    }

    /// One eye is enough for an icon: it fills the square, where two would be a strip across its middle.
    static func icon(size: Double, accent: RGBA?) -> VectorCanvas {
        var canvas = VectorCanvas()
        let frame = MascotFrame(time: 2.35, mood: .working, moodStart: -30, stirred: 2, look: MascotLook(form: .gaze, accent: accent))
        canvas.with(transform: Affine.scale(0.86 * size, 0.86 * size).then(.translation(0.48 * size, 0.515 * size))) { eye(frame, rich: size >= 48).draw(&$0) }
        return canvas
    }

    private static func eye(_ frame: MascotFrame, rich: Bool) -> GazeEye {
        let still = frame.reducedMotion
        return GazeEye(.mix(frame.blend(over: blendTime).map { (pose($0.span, frame), $0.weight) }, blinks: !still), time: still ? 0 : frame.time, rich: rich)
    }
}

/// One eye in its own units: the box is 1 high, the pupil at 0, x grows away from the nose. It is worked out once and
/// drawn twice: the pair is a mirror image, the turning included.
private struct GazeEye {
    static let zero = CGPoint(x: 0, y: 0), iris = 0.36

    /// The pattern is drawn in two cuts: fine for a card, bold for the island, where a stroke is two pixels.
    struct Cut {
        /// The ring's thickness, and how far from the pupil's edge it lies at rest (in the island: inside it).
        var thick: Double, rest: Double
        /// An arm beyond the half circle it closes to (in half circles), how far its tail swings out, and how it leaves the
        /// pupil when it is wound into it: the less, the steeper.
        var span: Double, swing: Double, wind: Double
        /// How full an arm is, where (1: in the middle), and how sharp its ends are.
        var full: Double, lean: Double, sharp: Double
        static let fine = Cut(thick: 0.036, rest: 0.026, span: 0.85, swing: 0.2, wind: 0.75, full: 1.55, lean: 0.72, sharp: 0.95)
        static let bold = Cut(thick: 0.07, rest: -0.035, span: 0.1, swing: 0.35, wind: 0.65, full: 1.6, lean: 0.95, sharp: 1.4)
    }

    let pose: GazeForm.Pose, time: Double, rich: Bool, cut: Cut
    let open: Double, pupil: Double, ring: Double
    /// Seventeen points along each lid, from the inner corner to the outer one.
    let upper: [CGPoint], lower: [CGPoint]

    init(_ pose: GazeForm.Pose, time: Double, rich: Bool) {
        self.pose = pose; self.time = time; self.rich = rich
        cut = rich ? .fine : .bold
        open = pose.open * (1 - pose.blink)
        pupil = pose.pupil + (rich ? 0 : 0.022)
        let stern = Motion.clamp(pose.stern + (rich ? 0 : 0.4))
        (upper, lower) = Self.lids(open, stern: stern)
        // The pattern keeps between the lids at every phase of its turning; a blink only passes over it. At rest the ring
        // lies close round the pupil, and as it opens it grows to all the room there is.
        let stare = Self.lids(pose.open, stern: stern)
        let room = (stare.upper + stare.lower).map { hypot(Double($0.x), Double($0.y)) }.min() ?? 0
        ring = Motion.mix(pupil + cut.rest, room - 0.012 - cut.thick / 2, Motion.smooth(pose.gap / 0.8))
    }

    /// The lids `open` 0…1 apart. `stern` lays the upper one straighter and lower towards the nose.
    static func lids(_ open: Double, stern: Double) -> (upper: [CGPoint], lower: [CGPoint]) {
        typealias Line = [(x: Double, y: Double)]
        func mix(_ a: Line, _ b: Line, _ k: Double) -> Line { zip(a, b).map { (Motion.mix($0.x, $1.x, k), Motion.mix($0.y, $1.y, k)) } }
        // Corner, control, control, apex, control, control, corner.
        let calm: Line = [(-0.44, 0.14), (-0.37, 0.03), (-0.25, -0.23), (0.02, -0.268), (0.21, -0.295), (0.345, -0.175), (0.488, -0.075)]
        let hard: Line = [(-0.44, 0.14), (-0.385, 0.06), (-0.305, -0.18), (-0.02, -0.262), (0.18, -0.32), (0.345, -0.25), (0.488, -0.09)]
        let up = mix(calm, hard, stern)
        let down: Line = [(-0.44, 0.14), (-0.33, 0.165), (-0.15, 0.25), (0.07, 0.25), (0.25, 0.25), (0.385, 0.09), up[6]]
        let shut = mix(down, up, 0.2)   // they meet near the lower one
        func points(_ p: Line) -> [CGPoint] {
            func point(_ i: Int) -> CGPoint {
                let k = i < 8 ? 0 : 3, t = Double(i < 8 ? i : i - 8) / 8, s = 1 - t
                let a = s * s * s, b = 3 * s * s * t, c = 3 * s * t * t, d = t * t * t
                let x: Double = a * p[k].x + b * p[k + 1].x + c * p[k + 2].x + d * p[k + 3].x
                let y: Double = a * p[k].y + b * p[k + 1].y + c * p[k + 2].y + d * p[k + 3].y
                return CGPoint(x: x, y: y)
            }
            return (0...16).map(point)
        }
        return (points(mix(shut, up, open)), points(mix(shut, down, open)))
    }

    // MARK: Paths

    private static func disc(_ radius: Double) -> VectorPath { VectorPath { $0.addCircle(center: zero, radius: radius) } }
    private static func polar(_ far: Double, _ angle: Double) -> CGPoint { CGPoint(x: far * cos(angle), y: far * sin(angle)) }

    /// A closed shape through the middles of its sides, so that its outline is smooth; sharp at the points in `corners`.
    private static func smooth(_ p: [CGPoint], corners: Set<Int>) -> VectorPath {
        func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        return VectorPath { path in
            path.move(to: corners.contains(0) ? p[0] : middle(p[p.count - 1], p[0]))
            for i in p.indices {
                let next = p[(i + 1) % p.count]
                if corners.contains(i) { path.addLine(to: p[i]); path.addLine(to: middle(p[i], next)) } else { path.addQuadCurve(to: middle(p[i], next), control: p[i]) }
            }
            path.closeSubpath()
        }
    }

    /// A ribbon along `line`, `left[i]` and `right[i]` wide on the two sides of point i.
    private static func ribbon(_ line: [CGPoint], _ left: [Double], _ right: [Double]) -> VectorPath {
        var one: [CGPoint] = [], other: [CGPoint] = []
        for i in line.indices {
            let before = line[max(i - 1, 0)], after = line[min(i + 1, line.count - 1)]
            var tx = Double(after.x - before.x), ty = Double(after.y - before.y)
            let length = max(hypot(tx, ty), 1e-9)
            tx /= length; ty /= length
            one.append(CGPoint(x: Double(line[i].x) - ty * left[i], y: Double(line[i].y) + tx * left[i]))
            other.append(CGPoint(x: Double(line[i].x) + ty * right[i], y: Double(line[i].y) - tx * right[i]))
        }
        return smooth(one + other.reversed(), corners: [0, line.count - 1, line.count, 2 * line.count - 1])
    }

    /// The opening between the lids.
    private var almond: VectorPath { Self.smooth(upper + lower[1..<16].reversed(), corners: [0, 16]) }

    /// The pattern, let out by `inner` and `outer` on its two sides: a ring, or the two arms it has broken into. Shut, the
    /// tail of one arm lies over the head of the other along a slant, and as it opens they slide apart.
    private func storm(inner: Double = 0, outer: Double = 0) -> VectorPath {
        let thick = cut.thick, part = Motion.smooth(pose.gap)
        guard part > 0 else {   // a ring that rests must be the same however far the clock has turned it
            return VectorPath { $0.addCircle(center: Self.zero, radius: ring + thick / 2 + outer); $0.addCircle(center: Self.zero, radius: max(ring - thick / 2 - inner, 0)) }
        }
        // In the island the arms always come out of the pupil: apart from it they would be two marks round a ring.
        let reach = rich ? pose.reach : 1
        let steps = rich ? 32 : 18, span = Double.pi * Motion.mix(1.22, 1 + cut.span + 0.2 * reach, part)
        func middle(_ u: Double) -> Double {   // how far from the centre an arm runs, from its head (0) to its tail (1)
            let free = ring * (1 - 0.48 * pow(1 - u, 1.1) + cut.swing * pow(u, 2.2))
            let wound = pupil * 0.8 + (ring * (1 + cut.swing) - pupil * 0.8) * pow(u, cut.wind)
            return Motion.mix(ring, Motion.mix(free, wound, reach), part)
        }
        func joint(_ u: Double) -> Double { min(2.3 * Motion.smooth(u / 0.18) - 1, 1) }
        return VectorPath { path in
            for start in [0, Double.pi] {
                let head = start + time * GazeForm.turn + pose.spin
                var line: [CGPoint] = [], out: [Double] = [], back: [Double] = []
                for j in 0...steps {
                    let u = Double(j) / Double(steps), belly = pow(sin(.pi * pow(u, cut.lean)), cut.sharp)
                    let lit = Motion.mix(1, min(belly + 0.35 * sin(.pi * u), 1), part)
                    line.append(Self.polar(middle(u), head - span * u))
                    out.append(thick / 2 * Motion.mix(joint(u), cut.full * belly, part) + outer * lit)
                    back.append(thick / 2 * Motion.mix(joint(1 - u), cut.full * belly, part) + inner * lit)
                }
                path.addPath(Self.ribbon(line, out, back))
            }
        }
    }

    /// The light that pours out between the arms: a stream along the middle of each opening.
    private func streams() -> VectorPath {
        VectorPath { path in
            for start in [0, Double.pi] {
                let head = start + time * GazeForm.turn + pose.spin - 0.1
                let line = (0...16).map { Self.polar(ring * Motion.mix(0.75, 1.45, pow(Double($0) / 16, 1.1)), head - 3 * Double($0) / 16) }
                let half = (0...16).map { 0.03 * pose.gap * pow(sin(.pi * pow(Double($0) / 16, 0.7)), 0.8) }
                path.addPath(Self.ribbon(line, half, half))
            }
        }
    }

    /// Every `groups`th of `count` fibres, as blades pointed at both ends and bent by the storm.
    private func fibres(_ group: Int = 0, of groups: Int = 1, count: Int, from: ClosedRange<Double>, to: ClosedRange<Double>, width: Double, seed: Int) -> VectorPath {
        func bent(_ far: Double, _ angle: Double) -> CGPoint { Self.polar(far, angle - 0.6 * pose.gap * pow(max(far - pupil, 0) / 0.24, 1.2)) }
        return VectorPath { path in
            for i in stride(from: group, to: count, by: groups) {
                let angle = 2 * .pi * (Double(i) + 0.8 * Motion.hash(i, seed)) / Double(count)
                let root = Motion.mix(from.lowerBound, from.upperBound, Motion.hash(i, seed + 1)), tip = Motion.mix(to.lowerBound, to.upperBound, Motion.hash(i, seed + 2))
                let mid = Motion.mix(root, tip, 0.35), wide = 2 * width * (0.5 + Motion.hash(i, seed + 3)) / mid, sway = angle + 0.06 * (Motion.hash(i, seed + 4) - 0.5)
                path.move(to: bent(root, angle))
                path.addQuadCurve(to: bent(tip, angle), control: bent(mid, sway - wide))
                path.addQuadCurve(to: bent(root, angle), control: bent(mid, sway + wide))
                path.closeSubpath()
            }
        }
    }

    // MARK: Drawing

    /// Colours as stops of a gradient: a light that burns with his heat, the coal at a heat, and shadow.
    private func light(_ color: RGBA, _ alpha: Double, _ at: Double) -> GradientStop { GradientStop(color.opacity(Motion.clamp(alpha * pose.heat)), at: at) }
    private func coal(_ heat: Double, _ at: Double, _ alpha: Double = 1) -> GradientStop { GradientStop(pose.ember.at(heat * pose.heat).opacity(alpha), at: at) }
    private func shade(_ alpha: Double, _ at: Double) -> GradientStop { GradientStop(pose.ember.ink.opacity(alpha), at: at) }
    private func round(_ stops: [GradientStop], from: Double = 0, to radius: Double, around center: CGPoint = zero) -> Paint {
        .radial(stops, center: center, startRadius: from, endRadius: radius)
    }

    func draw(_ canvas: inout VectorCanvas) {
        // The light he throws on his own lids.
        let halo = 0.48, thrown = open * ((rich ? 0.16 : 0.05) + 0.5 * pose.flare)
        canvas.fill(Self.disc(halo), round((0...6).map { n in
            let r = Double(n) / 6
            return light(pose.ember.glow, 0.7 * thrown * exp(-4.5 * r * r) * (1 - r), r)
        }, to: halo))
        guard pose.slip > 0 else { return drawPiece(&canvas, opening: almond) }

        // Broken: beyond the crack a shard of the eye has slipped away, and the light leaks out along both its edges.
        let crack = Self.fault.map { CGPoint(x: $0.x, y: max(Self.height(upper, at: $0.x), min($0.y, Self.height(lower, at: $0.x)))) }   // it ends at the lids
        let head = crack[0].x, foot = crack[crack.count - 1].x, slip = pose.slip * (rich ? 0.6 : 1)
        func shape(_ points: [CGPoint]) -> VectorPath { VectorPath { $0.addLines(points); $0.closeSubpath() } }
        func glow(_ alpha: Double, _ at: Double) -> GradientStop { GradientStop(pose.ember.hot.opacity(Motion.clamp(alpha * pose.crack)), at: at) }
        let edge = VectorPath { $0.addLines(crack) }, shine = round([glow(1, 0.1), glow(0.7, 0.5), glow(0, 1)], to: 0.36)
        func piece(_ outline: [CGPoint], side: Double, _ place: Affine) {
            let opening = shape(outline), around = shape(Self.fault + [CGPoint(x: side, y: 0.7), CGPoint(x: side, y: -0.7)])
            canvas.with(transform: place) { canvas in
                drawPiece(&canvas, opening: opening, around: around)
                if rich { canvas.with(clip: opening, blend: .screen) { $0.stroke(edge, shine, width: 0.018) } }
            }
        }
        piece(upper.filter { $0.x < head } + crack + lower.filter { $0.x < foot }.reversed(), side: -0.7, .identity)
        let fallen = Affine.rotation(0.12 * slip).then(.translation(0.025 * slip, 0.06 * slip))
        piece(upper.filter { $0.x > head } + lower[..<16].filter { $0.x > foot }.reversed() + crack.reversed(), side: 0.7, fallen)
    }

    /// The crack across the eye, from above the upper lid to below the lower one.
    private static let fault = [(0.24, -0.34), (0.085, -0.15), (0.117, -0.112), (0.008, 0.02), (0.045, 0.05), (-0.085, 0.19), (-0.2, 0.34)].map { CGPoint(x: $0.0, y: $0.1) }

    private static func height(_ lid: [CGPoint], at x: CGFloat) -> CGFloat {
        let i = max(1, lid.firstIndex { $0.x >= x } ?? 16), a = lid[i - 1], b = lid[i]
        return a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x)
    }

    /// The eye, or a piece of it: what is seen through `opening`, and as much of the lids' edges as lies `around` it.
    private func drawPiece(_ canvas: inout VectorCanvas, opening: VectorPath, around: VectorPath? = nil) {
        if open > 0.01 { canvas.with(clip: opening) { drawOpening(&$0) } }
        // Light caught by the edges of the lids: only near the iris, and never all the way round. Shut, it is all there is.
        let shut = Motion.smooth(1 - 2 * open)
        func rim(_ lid: [CGPoint], _ width: Double, reach: Double) -> VectorPath {
            let half = lid.map { width / 2 * pow(1 - Motion.smooth(abs(Double($0.x)) / reach), 0.8) }
            return Self.ribbon(lid, half, half)
        }
        func drawRims(_ canvas: inout VectorCanvas) {
            if rich || shut > 0 {
                let width = rich ? Motion.mix(0.016, 0.02, shut) : 0.07 * shut, center = CGPoint(x: 0, y: Motion.mix(0.2, -0.24, open))
                let light = [coal(Motion.mix(0.62, 0.9, shut), 0, 0.85), coal(0.6, 0.45, 0.6), coal(0.4, 1, 0)]
                canvas.fill(rim(upper, width, reach: 0.47), round(light, to: 0.44, around: center))
            }
            if rich {   // the fold of the upper lid, fainter still, and the lower lid
                let rise = 0.055 * Motion.mix(0.5, 1, open), center = CGPoint(x: 0.02, y: Motion.mix(0.1, -0.3, open))
                func folded(_ point: CGPoint) -> CGPoint {
                    let x = Double(point.x), y = Double(point.y)
                    return CGPoint(x: x, y: y - rise * (1 - 4 * x * x))
                }
                canvas.fill(rim(upper.map(folded), 0.01, reach: 0.42), round([coal(0.5, 0, 0.55), coal(0.4, 0.6, 0.33), coal(0.3, 1, 0)], to: 0.4, around: center))
                canvas.fill(rim(lower, 0.011, reach: 0.26), round([coal(0.55, 0, 0.65), coal(0.3, 1, 0)], to: 0.24, around: CGPoint(x: 0.02, y: 0.24)))
            }
        }
        canvas.with(clip: around, blend: .screen) { drawRims(&$0) }
    }

    /// What is seen between the lids: the dark eyeball, the coal, its fibres, the ink on it, the pupil, the upper lid's shadow.
    private func drawOpening(_ canvas: inout VectorCanvas) {
        let ember = pose.ember, gap = pose.gap, flare = pose.flare, iris = Self.iris, almond = self.almond
        // The eye itself is dark: only near the iris does any light fall on it.
        let ball = rich ? (near: 0.2 + 0.2 * flare, far: 0.1 * flare) : (near: 0.36 + 0.18 * gap + 0.3 * flare, far: 0.13 + 0.22 * gap + 0.45 * flare)
        canvas.fill(almond, .color(ember.ink))
        canvas.fill(almond, round([coal(ball.near, 0), coal(Motion.mix(ball.near, ball.far, 0.6), 0.45), coal(ball.far, 1)], from: 0.22, to: 0.44, around: CGPoint(x: 0, y: 0.05)))
        // The coal's heat falls away from the pupil; the open storm lets it reach further. In the island there is no room
        // for a slow fall: there the iris stays lit as far as the lids cut it.
        let far = Motion.mix(0.115, 0.15, gap) + 0.07 * flare
        canvas.fill(Self.disc(iris), round((0...12).map { n in
            let r = Motion.mix(pupil, iris, Double(n) / 12), out = r - pupil
            let heat = rich ? 0.94 * exp(-pow(out / far, 1.15)) : 0.58 + 0.06 * gap + 0.32 * exp(-out / Motion.mix(0.045, 0.07, gap)) - out
            return coal(max(heat, 0), r / iris, 1 - (rich ? Motion.smooth((r - 0.29) / 0.07) : Motion.smooth((r - 0.22) / 0.11)))
        }, to: iris))
        if rich {
            let pits = fibres(count: 54, from: (pupil + 0.005)...(pupil + 0.07), to: 0.2...0.34, width: 0.006, seed: 60)
            canvas.fill(pits, round([shade(0.8, 0), shade(0.8, 0.6), shade(0, 1)], to: 0.34))
            canvas.with(blend: .screen) { canvas in
                for g in 0..<3 {   // light runs along the fibres, each third of them at its own time
                    let thread = fibres(g, of: 3, count: 78, from: (pupil - 0.05)...(pupil - 0.01), to: 0.16...0.32, width: 0.007, seed: 40)
                    canvas.fill(thread, round((0...10).map { n in
                        let u = Double(n) / 10, along = Motion.mix(pupil, 0.32, u) * 4.2 + Double(g) / 3
                        func wave(_ x: Double) -> Double { pow(0.5 + 0.5 * sin(2 * .pi * x), 3) }
                        let lit = 0.55 + 0.8 * pose.run * wave(along - time * 0.75) + 0.8 * pose.gather * wave(along + time * 0.75)
                        return light(.mix(ember.hot, ember.glow, Motion.smooth(u / 0.35)), lit * pow(1 - u, 1.2), u)
                    }, from: pupil, to: 0.32))
                }
                if gap > 0 {
                    canvas.with(blur: 0.012) { $0.fill(streams(), round([light(ember.glow, 0.8, 0.35), light(ember.glow, 0.4, 0.7), light(ember.glow, 0, 1)], to: 0.31)) }
                }
                // Where the light behind the ink gets round it.
                let edge = Motion.mix(0.55, 1, gap)
                canvas.fill(storm(inner: 0.007, outer: Motion.mix(0.0018, 0.007, gap)),
                            round([light(ember.hot, edge, 0), light(ember.hot, 0.95 * edge, 0.4), light(ember.hot, 0.5 * edge, 0.75), light(ember.hot, 0, 1)], to: 0.3), evenOdd: gap == 0)
            }
        }
        canvas.fill(storm(), .color(ember.ink), evenOdd: gap == 0)
        canvas.with(blend: .screen) { canvas in
            if rich {   // the fire is brighter than the ink is black: close to the pupil its light washes over it
                canvas.fill(Self.disc(pupil + 0.09), round([light(ember.glow, 0.42, 0), light(ember.glow, 0.18, 0.3), light(ember.glow, 0.05, 0.62), light(ember.glow, 0, 1)], from: pupil, to: pupil + 0.09))
            }
            if pose.lapLight > 0 {
                let head = -Double.pi / 2 + 2 * .pi * pose.lap, track = rich ? ring : pupil + 0.05, wide = pose.lapLight * (rich ? 0.012 : 0.035)
                let line = (0...14).map { Self.polar(track, head - 2.4 * Double($0) / 14) }
                let half = (0...14).map { wide * pow(1 - Double($0) / 14, 1.2) * Motion.smooth(Double($0) / 1.5) }
                canvas.fill(Self.ribbon(line, half, half), .color(ember.pale.opacity(Motion.clamp(pose.lapLight))))
            }
        }
        canvas.fill(Self.disc(pupil), .black)
        let lid = upper[8]
        canvas.fill(almond, .linear([shade(0.94, 0), shade(0.66, 0.3), shade(0.22, 0.65), shade(0, 1)], from: CGPoint(x: Double(lid.x) - 0.02, y: Double(lid.y) - 0.01),
                                    to: CGPoint(x: Double(lid.x) + 0.01, y: Double(lid.y) + (rich ? 0.22 : 0.05))))
    }
}
