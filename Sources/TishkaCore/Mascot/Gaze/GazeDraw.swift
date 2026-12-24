import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

extension GazeForm {
    static func draw(_ frame: MascotFrame, style: MascotStyle, size: Double) -> VectorCanvas {
        if let pattern = frame.look.iris { return PatternedGaze.draw(frame, pattern, size: size) }
        var canvas = VectorCanvas()
        guard size > 1 else { return canvas }
        // The size alone says how much there is to see, so that he grows from the bar to the card without a jump.
        let eye = GazeEye(pose(in: frame), time: frame.reducedMotion ? 0 : frame.time, size: size)
        for side in [-1.0, 1.0] {
            // A blade may be two pixels wide: they must be whole ones.
            let place = Affine.translation((size * (1 + side * 0.5)).rounded(), (size * 0.5).rounded())
            canvas.with(transform: Affine.scale(side * size, size).then(place)) { eye.draw(&$0) }
        }
        return canvas
    }

    /// One eye is enough for an icon: it fills the square, where two would be a strip across its middle.
    static func icon(size: Double, accent: RGBA?) -> VectorCanvas {
        var canvas = VectorCanvas()
        let frame = MascotFrame(time: 2.35, mood: .working, moodStart: -30, stirred: 2, look: MascotLook(form: .gaze, accent: accent))
        let eye = GazeEye(pose(in: frame), time: frame.time, size: size)
        canvas.with(transform: Affine.scale(size, size).then(.translation(0.476 * size, 0.5 * size))) { eye.draw(&$0) }
        return canvas
    }
}

/// One eye in its own units: the box is 1 high, the pupil at 0, x grows away from the nose. It is worked out once and
/// drawn twice: the pair is a mirror image.
private struct GazeEye {
    static let zero = CGPoint(x: 0, y: 0)
    /// How far from the middle of the pupil the iris ends.
    static let iris = 0.33

    let pose: GazeForm.Pose, time: Double, size: Double
    /// Whether there is room for fibres at all: on the island he is all glow.
    let rich: Bool
    /// Fibres of the finest drawing to one of this: the card has room for half as many, twice as thick.
    let grain: Int
    /// How much of the light is in the fibres and not in the glow behind them: the larger he is, the more. 0…1
    let depth: Double
    let open: Double
    /// The pupil's half width and height as drawn. It is never less than two pixels across: a thinner one would only turn grey.
    let width: Double, height: Double
    /// 0 for a pupil at rest and wider, 1 for the thinnest blade: how hard the light is squeezed.
    let tight: Double
    /// Seventeen points along each lid, from the inner corner to the outer one.
    let upper: [CGPoint], lower: [CGPoint]

    init(_ pose: GazeForm.Pose, time: Double, size: Double) {
        self.pose = pose; self.time = time; self.size = size
        rich = size >= 40
        grain = size < 80 ? 2 : 1
        depth = Motion.clamp((size - 40) / 60)
        open = pose.open * (1 - pose.blink)
        width = max(pose.pupil.width, 1 / size)
        height = pose.pupil.height
        tight = 1 - Motion.smooth((pose.pupil.width - 0.008) / 0.075)
        (upper, lower) = Self.lids(open, stern: pose.stern)
    }

    /// The lids `open` 0…1 apart. `stern` lays the upper one straighter and lower towards the nose.
    static func lids(_ open: Double, stern: Double) -> (upper: [CGPoint], lower: [CGPoint]) {
        typealias Line = [(x: Double, y: Double)]
        func mix(_ a: Line, _ b: Line, _ k: Double) -> Line { zip(a, b).map { (Motion.mix($0.x, $1.x, k), Motion.mix($0.y, $1.y, k)) } }
        // Corner, control, control, apex, control, control, corner.
        let calm: Line = [(-0.44, 0.14), (-0.36, 0.03), (-0.23, -0.195), (0.02, -0.25), (0.2, -0.29), (0.35, -0.19), (0.488, -0.075)]
        let hard: Line = [(-0.44, 0.14), (-0.36, 0.07), (-0.22, -0.125), (0.0, -0.22), (0.18, -0.298), (0.36, -0.25), (0.488, -0.095)]
        let up = mix(calm, hard, stern)
        let down: Line = [(-0.44, 0.14), (-0.33, 0.165), (-0.15, 0.25), (0.07, 0.25), (0.25, 0.25), (0.385, 0.09), up[6]]
        let shut = mix(down, up, 0.35)   // they meet nearer the lower one, in a slanting line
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

    /// A closed shape through the middles of its sides, so that its outline is smooth; sharp at the points in `corners`.
    private static func smooth(_ p: [CGPoint], corners: Set<Int> = []) -> VectorPath {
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

    /// A ribbon along `line`, `half[i]` wide on each side of point i.
    private static func ribbon(_ line: [CGPoint], _ half: [Double]) -> VectorPath {
        var one: [CGPoint] = [], other: [CGPoint] = []
        for i in line.indices {
            let before = line[max(i - 1, 0)], after = line[min(i + 1, line.count - 1)]
            var tx = Double(after.x - before.x), ty = Double(after.y - before.y)
            let length = max(hypot(tx, ty), 1e-9)
            tx /= length; ty /= length
            one.append(CGPoint(x: Double(line[i].x) - ty * half[i], y: Double(line[i].y) + tx * half[i]))
            other.append(CGPoint(x: Double(line[i].x) + ty * half[i], y: Double(line[i].y) - tx * half[i]))
        }
        return smooth(one + other.reversed(), corners: [0, line.count - 1, line.count, 2 * line.count - 1])
    }

    /// The opening between the lids.
    private var almond: VectorPath { Self.smooth(upper + lower[1..<16].reversed(), corners: [0, 16]) }

    /// The pupil's edge at an angle, let out by `out`: a circle, a blade sharp at both ends, or anything between.
    /// In the island a blade is full nearly to its ends, or there would be too little of it.
    private func edge(_ angle: Double, out: Double = 0, tip: Double? = nil) -> CGPoint {
        let c = cos(angle), s = sin(angle)
        let blade = 1 - pow(abs(s), rich ? 2 : 3)
        let flat = Motion.mix(abs(c), blade, pose.pupil.blade)
        return CGPoint(x: (c < 0 ? -1 : 1) * (width + out) * flat, y: (height + (tip ?? out)) * s)
    }

    private func pupil(out: Double = 0, tip: Double? = nil) -> VectorPath { Self.smooth((0..<32).map { edge(2 * .pi * (Double($0) + 0.5) / 32, out: out, tip: tip) }) }

    /// A point of the iris: on which fibre, and how far along it, 0 at the pupil's edge and 1 at the rim. The edge moves and
    /// the rim does not, and all that lies between them is drawn along.
    private func at(_ angle: Double, _ along: Double) -> CGPoint {
        let root = edge(angle)
        return CGPoint(x: Motion.mix(Double(root.x), Self.iris * cos(angle), along), y: Motion.mix(Double(root.y), Self.iris * sin(angle), along))
    }

    /// One fibre: where it leaves the pupil, where it is drawn to on its way, where it ends, and how thick it is, 0.4…1.6.
    private struct Fibre {
        var root: CGPoint, bend: CGPoint, tip: CGPoint, wide: Double

        func at(_ s: Double) -> CGPoint {
            let r = 1 - s, a = r * r, b = 2 * r * s, c = s * s
            return CGPoint(x: a * Double(root.x) + b * Double(bend.x) + c * Double(tip.x), y: a * Double(root.y) + b * Double(bend.y) + c * Double(tip.y))
        }
    }

    /// The `i`th of `count` fibres. Those of one `seed` belong together.
    private func fibre(_ i: Int, of count: Int, from: ClosedRange<Double>, to: ClosedRange<Double>, seed: Int) -> Fibre {
        let angle = 2 * .pi * (Double(i) + 0.8 * Motion.hash(i, seed)) / Double(count)
        let start = Motion.mix(from.lowerBound, from.upperBound, Motion.hash(i, seed + 1)), end = Motion.mix(to.lowerBound, to.upperBound, Motion.hash(i, seed + 2))
        let root = at(angle, start), tip = at(angle, end), sway = 0.05 * (Motion.hash(i, seed + 4) - 0.5) * end
        let dx = Double(tip.x - root.x), dy = Double(tip.y - root.y), length = max(hypot(dx, dy), 1e-6)
        // They leave a blade square to its edge and bend away from it only then; at its tips they have nowhere to bend.
        let turn = 0.42 - 0.26 * pose.pupil.blade * abs(cos(angle)) * end
        let bend = CGPoint(x: Double(root.x) + 0.42 * dx - dy / length * sway, y: Double(root.y) + turn * dy + dx / length * sway)
        return Fibre(root: root, bend: bend, tip: tip, wide: 0.4 + 1.2 * pow(Motion.hash(i, seed + 3), 2))
    }

    /// Every `groups`th of `count` fibres, as blades pointed at both ends. On the card none is thinner than a pixel, or they
    /// would clot.
    private func fibres(_ group: Int = 0, of groups: Int = 1, count: Int, from: ClosedRange<Double>, to: ClosedRange<Double>, width: Double, seed: Int) -> VectorPath {
        let least = grain > 1 ? 1 / size : 0
        return VectorPath { path in
            for i in stride(from: group, to: count / grain, by: groups) {
                let one = fibre(i, of: count / grain, from: from, to: to, seed: seed)
                Self.blade(&path, one.root, one.bend, one.tip, wide: max(width * Double(grain) * one.wide, least))
            }
        }
    }

    /// The fibres that carry the light.
    private func thread(_ i: Int) -> Fibre { fibre(i, of: Self.threads / grain, from: Self.near, to: 0.5...1, seed: 40) }
    static let threads = 84, near = -0.02...0.02

    /// A blade from `root` to `tip` by way of `bend`, `wide` across at its widest.
    private static func blade(_ path: inout VectorPath, _ root: CGPoint, _ bend: CGPoint, _ tip: CGPoint, wide: Double) {
        let dx = Double(tip.x - root.x), dy = Double(tip.y - root.y), length = max(hypot(dx, dy), 1e-6)
        let nx = -dy / length * wide, ny = dx / length * wide
        path.move(to: root)
        path.addQuadCurve(to: tip, control: CGPoint(x: Double(bend.x) + nx, y: Double(bend.y) + ny))
        path.addQuadCurve(to: root, control: CGPoint(x: Double(bend.x) - nx, y: Double(bend.y) - ny))
        path.closeSubpath()
    }

    /// Light running along single fibres, each time along another, out from the pupil or in to it. It begins and ends as
    /// nothing.
    private func currents(_ count: Int, inward: Bool, strength: Double, seed: Int) -> VectorPath {
        VectorPath { path in
            for i in 0..<count {
                let turn = time / (1.1 + 0.9 * Motion.hash(i, seed)) + Motion.hash(i, seed + 1), lap = turn.rounded(.down), u = turn - lap
                let one = thread(Int(Motion.hash(i, Int(lap) &* 31 &+ seed) * Double(Self.threads / grain)))
                let run = inward ? 1 - u : u, size = Motion.swell(u) * strength
                let head = Motion.clamp(run + 0.36 * size), tail = Motion.clamp(run - 0.36 * size)
                guard head > tail else { continue }
                Self.blade(&path, one.at(tail), one.at((head + tail) / 2), one.at(head), wide: 0.0085 * Double(grain) * size)
            }
        }
    }

    // MARK: Light

    /// How much of the light is left at this distance from the middle: a failure puts it out from there.
    private func left(_ r: Double) -> Double { 1 - Motion.smooth(pose.gone / 0.12) * (1 - Motion.smooth((r - Motion.mix(0.16, 0.4, pose.gone)) / 0.09)) }

    /// How much of it is left close to the pupil: that goes first.
    private var lit: Double { 1 - Motion.smooth(pose.gone / 0.4) }

    /// Colours as stops of a gradient: a light that burns with his heat, and the coal at a heat.
    private func light(_ color: RGBA, _ alpha: Double, _ at: Double) -> GradientStop { GradientStop(color.opacity(Motion.clamp(alpha * pose.heat)), at: at) }
    private func coal(_ heat: Double, _ at: Double, _ alpha: Double = 1) -> GradientStop { GradientStop(pose.ember.at(heat * pose.heat).opacity(alpha), at: at) }
    private func round(_ stops: [GradientStop], from: Double = 0, to radius: Double, around center: CGPoint = zero) -> Paint {
        .radial(stops, center: center, startRadius: from, endRadius: radius)
    }

    // MARK: Drawing

    func draw(_ canvas: inout VectorCanvas) {
        // The light he throws on the dark around him.
        let halo = 0.48, thrown = open * (0.1 + 0.12 * tight + 0.45 * pose.flare) * (1 - pose.gone)
        if thrown > 0 {
            canvas.fill(VectorPath { $0.addCircle(center: Self.zero, radius: halo) }, round((0...6).map { n in
                let r = Double(n) / 6
                return light(pose.ember.glow, thrown * pow(1 - r, 2), r)
            }, to: halo))
        }
        if open > 0.01 { canvas.with(clip: almond) { drawIris(&$0) } }
        drawLids(&canvas)
    }

    /// The pupil's edge where it burns: hottest at its waist, gone at the tips.
    private func burning(_ strength: Double) -> Paint {
        let color = pose.ember.at(Motion.mix(0.6, 0.94, tight) * pose.heat + 0.1 * flow(0, waves: 0) + 0.1 * pose.flare)
        let stops = [(0.0, 0.1), (0.25, 0.75), (0.5, 1.0), (0.75, 0.85), (1.0, 0.25)].map { GradientStop(color.opacity(strength * lit * $0.1), at: $0.0) }
        return .linear(stops, from: CGPoint(x: 0, y: -height), to: CGPoint(x: 0, y: height))
    }

    /// What still glows when the light has gone out: bits of a few fibres, no two alike, the last of the fire low and to
    /// one side.
    private func embers(_ canvas: inout VectorCanvas) {
        guard pose.relic > 0 else { return }
        func bits(_ some: [(fibre: Int, from: Double, to: Double)], wide: Double) -> VectorPath {
            VectorPath { path in
                for one in some {
                    let line = thread(one.fibre / grain)
                    Self.blade(&path, line.at(one.from), line.at((one.from + one.to) / 2), line.at(one.to), wide: rich ? wide * Double(grain) : 4 * wide)
                }
            }
        }
        let hot = bits([(7, 0.2, 1), (11, 0.5, 1)], wide: 0.014)
        let dim = bits([(3, 0.5, 0.9), (9, 0.1, 0.6), (15, 0.3, 0.9), (20, 0.6, 1), (31, 0.2, 0.7), (35, 0.6, 1), (47, 0.3, 0.7), (75, 0.5, 0.9)], wide: 0.010)
        for blur in rich ? [0.022, 0.005] : [0.7 / size] {   // each a glow with a core
            canvas.with(blur: blur, blend: .screen) { canvas in
                canvas.fill(hot, light(pose.ember.hot, pose.relic, 0).color)
                canvas.fill(dim, light(pose.ember.glow, 0.45 * pose.relic, 0).color)
            }
        }
    }

    /// The shadow of the upper lid, and of the lashes nobody sees.
    private func shadow(_ canvas: inout VectorCanvas) {
        let line = VectorPath { $0.addLines(Array(upper[1..<15])) }
        canvas.with(blur: rich ? 0.03 : 1 / size) { $0.stroke(line, pose.ember.ink.opacity(0.9), width: rich ? 0.085 : 2 / size) }
    }

    /// Light on its way along the fibres at `u`, 0 at the pupil's edge and 1 at the rim. `phase` sets fibres apart from one
    /// another; `waves` is how many there are from edge to rim.
    private func flow(_ u: Double, phase: Double = 0, waves: Double) -> Double {
        func wave(_ x: Double) -> Double { pow(0.5 + 0.5 * sin(2 * .pi * x), 3) }
        // A front, brightest at its crest, with the light it leaves behind it.
        let surge = pose.waves.reduce(0) { $0 + $1.strength * (exp(-pow((u - $1.place) / 0.15, 2)) + 0.4 * Motion.smooth(($1.place - u) / 0.3)) }
        return pose.run * wave(waves * u + phase - time * 0.75) + pose.gather * wave(waves * u + phase + time * 0.75) + 1.3 * surge
    }

    /// The coal behind the fibres: hottest at the pupil and dying away into the corners; a flare spreads it. When the light
    /// has gone out, it still smoulders.
    private var coals: Paint {
        let flare = pose.flare
        return round((0...12).map { n in
            let place = Double(n) / 12, r = 0.5 * place, u = (r - width) / (Self.iris - width)
            let near = exp(-pow(r / (0.24 + 0.16 * flare), 1.5)), fade = 1 - Motion.smooth((place - 0.5 - 0.15 * flare) / 0.5)
            // A blade has its burning edge, a round pupil only this; not while light gathers there, or it would be a ring.
            let rest = 0.16 * (1 - tight) * (1 - pose.gather) * exp(-max(u, 0) / 0.25)
            let glow = (0.28 + (0.52 + 0.06 * tight + 0.06 * pose.gather + 0.04 * flare) * near + rest + 0.12 * flow(u, waves: 0.4)) * fade
            let dark = 0.44 * exp(-pow(r / 0.17, 2)) + 0.13 * (1 - Motion.smooth((r - 0.2) / 0.27))
            return coal(Motion.mix(glow, dark, depth * (1 - 0.5 * flare)) * (0.3 + 0.7 * left(r)), place)
        }, to: 0.5, around: CGPoint(x: 0, y: 0.025 * depth))
    }

    private func drawIris(_ canvas: inout VectorCanvas) {
        let ember = pose.ember, flare = pose.flare, px = 1 / size
        canvas.fill(almond, coals)
        if rich { drawFibres(&canvas) }
        canvas.with(blend: .screen) { canvas in   // the light squeezed out of the pupil lies close round it
            canvas.with(blur: max(0.03, 1.1 * px)) { canvas in
                canvas.fill(pupil(out: max(0.04, 1.6 * px)), light(ember.glow, (0.4 + 0.35 * tight + 0.25 * pose.gather + 0.3 * flare) * lit, 0).color)
            }
            if rich { canvas.with(blur: Motion.mix(0.018, 0.008, tight)) { canvas in canvas.fill(pupil(out: 0.012), light(ember.hot, (0.4 + 0.5 * tight) * lit, 0).color) } }
        }
        if tight > 0 { canvas.fill(pupil(out: max(0.007, px), tip: 0), burning(tight)) }
        canvas.fill(pupil(), .black)
        embers(&canvas)
        shadow(&canvas)
    }

    private func drawFibres(_ canvas: inout VectorCanvas) {
        let ember = pose.ember, flare = pose.flare, iris = Self.iris, share = Motion.mix(0.5, 1, depth)
        let veil = fibres(count: 24, from: 0...0.05, to: 0.5...0.9, width: 0.03, seed: 20)
        canvas.with(blur: 0.008, blend: .screen) { canvas in
            canvas.fill(veil, round((0...8).map { n in let r = iris * Double(n) / 8; return light(ember.body, 0.5 * pow(1 - r / iris, 1.4) * left(r), Double(n) / 8) }, to: iris))
        }
        // Between them it is dark; when the eye blazes, only deeper in colour.
        let gaps = fibres(count: 60, from: 0.1...0.4, to: 0.65...1.05, width: 0.009, seed: 60), dark = ember.at(0.45 * flare), k = Motion.mix(0.2, 0.85, depth)
        canvas.fill(gaps, round([(0.0, k), (0.75, k), (1.0, 0.0)].map { GradientStop(dark.opacity($0.1), at: $0.0) }, to: iris))
        canvas.with(blend: .screen) { canvas in
            let reach = iris * (1 + 0.35 * flare)
            for g in 0..<3 {   // light runs along the fibres, each third of them at its own time and with its own heat
                let threads = fibres(g, of: 3, count: Self.threads, from: Self.near, to: 0.5...(1 + 0.35 * flare), width: 0.008, seed: 40)
                canvas.fill(threads, round((0...12).map { n in
                    let u = Double(n) / 12, r = Motion.mix(width, reach, u)
                    let heat = 0.54 - 0.06 * Double(g) + 0.34 * exp(-u / 0.2) + (0.16 + 0.1 * (1 - u)) * flow(u, phase: Double(g) / 3, waves: 1.3) - 0.3 * u
                    return GradientStop(ember.at(heat * pose.heat * (0.45 + 0.55 * left(r))).opacity(0.95 * share * pow(1 - u, 0.8)), at: u)
                }, from: width, to: reach))
            }
            // Close to the pupil they are finer and burn.
            let fringe = fibres(count: 64, from: -0.02...0, to: 0.1...0.4, width: 0.005, seed: 80), fade = (0.42 + 0.33 * tight) * lit * share
            canvas.fill(fringe, round([light(ember.hot, fade, 0), light(ember.hot, 0.8 * fade, 0.25), light(ember.glow, 0.35 * fade, 0.65), light(ember.glow, 0, 1)], to: 0.25))
            if pose.run + pose.gather > 0 {
                var path = currents(16, inward: false, strength: pose.run, seed: 100)
                path.addPath(currents(16, inward: true, strength: pose.gather, seed: 120))
                let color = light(ember.hot, 0.75 * lit * share, 0).color
                canvas.fill(path, color)
                canvas.with(blur: 0.012) { $0.fill(path, color) }
            }
        }
    }

    /// Light caught by the edges of the lids, and by the skin beyond them: only near the iris, never all the way round. When
    /// they are shut, it is all there is.
    private func drawLids(_ canvas: inout VectorCanvas) {
        let shut = Motion.smooth(1 - 2 * open), ember = pose.ember, left = 1 - 0.5 * pose.gone
        // On the card a lit edge would stand off the eye like a brow.
        let clear = Motion.mix(Motion.mix(0.3, 1, depth), 1, shut)
        if rich, open > 0.01 {
            let skin = VectorPath { path in
                path.addLines(upper[1..<16].map { CGPoint(x: $0.x, y: $0.y - 0.012) })
                path.addLines(lower[1..<16].map { CGPoint(x: $0.x, y: $0.y + 0.012) })
            }
            let strength = (0.28 + 0.22 * pose.flare) * left * open * clear
            canvas.with(blur: 0.02, blend: .plusLighter) { canvas in
                canvas.stroke(skin, round([light(ember.glow, strength, 0), light(ember.glow, 0.5 * strength, 0.4), light(ember.glow, 0, 1)], from: 0.2, to: 0.38), width: 0.03, cap: .butt)
            }
        }
        guard rich || shut > 0 else { return }
        func rim(_ lid: [CGPoint], _ width: Double, reach: Double) -> VectorPath {
            Self.ribbon(lid, lid.map { width / 2 * pow(1 - Motion.smooth(abs(Double($0.x)) / reach), 0.8) })
        }
        var rims = rim(upper, rich ? Motion.mix(0.010, 0.02, shut) : 0.07 * shut, reach: Motion.mix(0.33, 0.47, shut))
        if rich { rims.addPath(rim(lower, 0.010, reach: 0.26)) }
        canvas.with(blend: .screen) { canvas in
            canvas.fill(rims, round([coal(Motion.mix(0.58, 0.9, shut) * left, 0, 0.85 * clear), coal(0.5 * left, 0.4, 0.5 * clear), coal(0.4 * left, 1, 0)], from: 0.18, to: 0.45))
        }
    }
}
