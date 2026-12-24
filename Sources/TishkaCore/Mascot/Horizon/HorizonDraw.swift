import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

extension HorizonForm {
    /// Whatever the style, it is the size that says how much there is room for: the face on the card is 52 pt.
    static func draw(_ frame: MascotFrame, style: MascotStyle, size: Double) -> VectorCanvas {
        draw(Pose.mix(frame.blend(over: blendTime).map { (Self.pose($0.span, frame), $0.weight) }, blinks: !frame.reducedMotion), time: frame.time, size: size)
    }

    static func draw(_ pose: Pose, time: Double, size: Double) -> VectorCanvas {
        var canvas = VectorCanvas()
        guard size > 1 else { return canvas }
        // In the island the eyes stand on whole pixels.
        let rich = size >= Eye.card, apart = rich ? size * 0.515 : (size * 0.545).rounded(), middle = rich ? size * 0.5 : (size * 0.5).rounded()
        for side in [-1.0, 1.0] {
            Eye(pose, time: time, side: side, center: CGPoint(x: size + side * apart, y: middle), size: size).draw(on: &canvas)
        }
        return canvas
    }

    /// One eye. It is laid out in a frame of its own: x towards the temple, y down, in units of `s`, 0 in the middle of
    /// the sun. The two eyes mirror each other, the turning included.
    struct Eye {
        /// From this size up it is the drawing for a card. Below, it is the one for the island, where every pixel counts:
        /// fewer lines, bolder, and not a single blur.
        static let card = 48.0

        /// Light that turns: how long its arc is, which way and how fast it goes (radians a second), and where it starts.
        struct Glide { var length: Double, speed: Double, phase: Double }
        /// The arc the ring opens into, and the light that answers it from the iris, the other way round. Lengths and
        /// speeds share nothing, so that the two never line up into a pattern.
        static let lead = Glide(length: 3.9, speed: 2.1, phase: 0.4), answer = Glide(length: 1.7, speed: -1.4, phase: 2.6)

        let pose: Pose, time: Double
        /// -1 for the left eye, 1 for the right one.
        let side: Double
        let center: CGPoint, s: Double, rich: Bool
        /// How far apart the lids are now.
        let open: Double
        /// The radii of the sun, of the ring round it and of the guards, and the width of a burning line. They have to
        /// fit under the lid where the mood holds it: a blink only covers them.
        let sun: Double, ring: Double, rim: Double, thin: Double
        /// How much light is in the ring that stands still, and how much in the arc.
        let held: Double, loose: Double
        /// How far the ring is drawn out into needles. In a call the island never lets it go quite round: there is no room there
        /// for the guards, and a bare ring in a wide eye is a look of surprise.
        var pull: Double { min(rich ? pose.pull : max(pose.pull, 0.35 * pose.ward), 1) }
        /// How much of him is a weapon now, the needles or the guards. Then the iris steps back.
        var drawn: Double { pose.held * (rich ? max(pull, pose.ward) : pull) }
        private(set) var top = CGPoint.zero, inner = CGPoint.zero, outer = CGPoint.zero
        private(set) var upper = VectorPath(), lower = VectorPath(), almond = VectorPath()
        /// Where the arc's light pools, and how far to one side of the sun that is (-1 the nose, 1 the temple).
        private(set) var pool: CGPoint, lean = 0.0

        init(_ pose: Pose, time: Double, side: Double, center: CGPoint, size s: Double) {
            (self.pose, self.time, self.side, self.center, self.s) = (pose, time, side, center, s)
            rich = s >= Self.card
            open = pose.open * (1 - pose.shut)
            held = pose.held * pose.light; loose = (1 - pose.held) * pose.light
            let room = Self.lift(pose.open)
            sun = rich ? 0.108 * pose.sun : 0.126; thin = rich ? max(0.0105, 0.9 / s) : 0.057
            ring = rich ? max(sun + 0.018, min(0.145, room - 0.012)) : 0.155
            rim = rich ? max(ring + 0.03, min(0.225, room - 0.014)) : 0.26
            pool = center

            // The corner by the nose sits lower, and the upper lid is highest towards the temple: a frown. Shut, the lids
            // meet a little below the sun. At work the island lifts the lid off the arc, for it has no pixel to lose.
            inner = at(-0.45, 0.10); outer = at(0.45, -0.07)
            top = at(Motion.mix(-0.12, 0.10, open), Motion.mix(shutAt, -Self.lift(1), rich ? open : (0.9 + 0.1 * pose.part * (1 - pose.held)) * open))
            let bottom = at(Motion.mix(-0.12, -0.09, open), fall(open)), bend = Motion.mix(0.5, 0.72, open)
            func arch(_ path: inout VectorPath, from a: CGPoint, over m: CGPoint, to b: CGPoint) {
                func toward(_ p: CGPoint, _ q: CGPoint, _ kx: Double, _ ky: Double) -> CGPoint {
                    CGPoint(x: Motion.mix(Double(p.x), Double(q.x), kx), y: Motion.mix(Double(p.y), Double(q.y), ky))
                }
                path.addCurve(to: m, control1: toward(a, m, 0.40, bend), control2: toward(m, a, 0.45, 0))
                path.addCurve(to: b, control1: toward(m, b, 0.45, 0), control2: toward(b, m, 0.40, bend))
            }
            upper.move(to: inner); arch(&upper, from: inner, over: top, to: outer)
            lower.move(to: outer); arch(&lower, from: outer, over: bottom, to: inner)
            almond.move(to: inner); arch(&almond, from: inner, over: top, to: outer); arch(&almond, from: outer, over: bottom, to: inner)
            almond.closeSubpath()

            if loose > 0.001 {
                let a = screen(head(Self.lead)), b = screen(head(Self.answer)), reach = (rich ? 0.10 : 0.09) * loose * pose.part * s
                pool = CGPoint(x: Double(center.x) + reach * (cos(a) + 0.4 * cos(b)), y: Double(center.y) + reach * (sin(a) + 0.4 * sin(b)))
                lean = 3.5 * side * Double(pool.x - center.x) / s
            }
        }

        // MARK: Places

        /// The eye's axis runs down to the nose, and the ring's needles run along it.
        private static let tilt = -0.185, cosT = cos(tilt), sinT = sin(tilt)
        private var shutAt: Double { rich ? 0.125 : 2.5 / 22 }
        /// How high over the sun the upper lid stands, and how far under it the lower one.
        private static func lift(_ open: Double) -> Double { 0.02 + 0.27 * open }
        func fall(_ open: Double) -> Double { Motion.mix(shutAt, rich ? 0.30 : 0.33, open) }

        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: Double(center.x) + side * x * s, y: Double(center.y) + y * s) }
        func along(_ u: Double, _ v: Double) -> CGPoint { at(u * Self.cosT - v * Self.sinT, u * Self.sinT + v * Self.cosT) }
        /// An angle from the eye's axis, clockwise in the right eye, as one on screen.
        private func screen(_ a: Double) -> Double { side > 0 ? a + Self.tilt : .pi - a - Self.tilt }
        /// Where a light that turns has got to.
        private func head(_ glide: Glide) -> Double {
            glide.phase + glide.speed * time + 0.45 * sin(time * 0.8 + glide.phase) + (glide.speed < 0 ? -pose.spin : pose.spin)
        }
        func disc(_ radius: Double) -> VectorPath { VectorPath { $0.addCircle(center: center, radius: radius * s) } }
        private func arc(_ radius: Double, _ from: Double, _ to: Double, drop: Double = 0) -> VectorPath {
            VectorPath { $0.addArc(center: at(0, drop), radius: radius * s, startAngle: screen(from), endAngle: screen(to)) }
        }

        // MARK: Paint

        /// The colour of a line by how hot it is: 0 going out, 0.5 his colour, 1 burning, 1.5 white. A dim line has to be
        /// a cool one: orange at half strength is brown.
        func ember(_ heat: Double) -> RGBA {
            heat < 0.5 ? RGBA.mix(pose.deep, pose.tint, Motion.clamp(heat * 2)) : heat < 1 ? RGBA.mix(pose.tint, pose.hot, heat * 2 - 1)
                : RGBA.mix(pose.hot, .white, Motion.clamp((heat - 1) * 2))
        }
        func stop(_ color: RGBA, _ alpha: Double, _ place: Double) -> GradientStop {
            GradientStop(RGBA(color.r, color.g, color.b, Motion.clamp(alpha)), at: place)
        }
        func round(_ stops: [GradientStop], _ radius: Double, _ around: CGPoint? = nil) -> Paint {
            .radial(stops, center: around ?? center, startRadius: 0, endRadius: radius * s)
        }
        /// Paint for a light that turns, by how far along its arc, 0 at the back. The upper lid lays its shadow on it.
        func sweep(_ glide: Glide, _ length: Double, at radius: Double, _ color: (Double) -> RGBA) -> Paint {
            let front = head(glide), way = glide.speed < 0 ? -1.0 : 1.0, clockwise = way * side > 0, margin = .pi - length / 2
            var stops = (0...12).map { j in
                let u = Double(j) / 12, c = color(u), y = radius * sin(front - way * length * (1 - u) + Self.tilt)
                let shade = Motion.mix(rich ? 0.35 : 0.7, 1, Motion.smooth((y + Self.lift(pose.open)) / 0.16))
                return stop(c, c.a * loose * shade, (margin + length * (clockwise ? u : 1 - u)) / (2 * .pi))
            }
            if !clockwise { stops.reverse() }
            return .angular(stops, center: center, angle: screen(front) - (clockwise ? length : 0) - margin)
        }

        // MARK: Drawing

        func draw(on canvas: inout VectorCanvas) {
            // The light the eye throws on the dark around it.
            canvas.with(blend: .plusLighter) { canvas in
                let shine = (0.16 + 0.6 * pose.flare) * pose.light * (0.35 + 0.65 * open)
                canvas.fill(disc(0.48), round([1, 0.74, 0.5, 0.27, 0.09, 0].enumerated().map { stop(pose.deep, shine * $1, Double($0) / 5) }, 0.48))
            }
            if open > 0.004 {
                drawIris(on: &canvas)
                if loose > 0.001 { drawArc(on: &canvas) }
                if held > 0.001 { drawRing(on: &canvas) }
                drawRunners(on: &canvas)
                canvas.with(clip: almond) { $0.fill(disc(sun), .black) }   // the sun is black: nothing is darker
            }
            drawLids(on: &canvas)
        }

        /// A burning line: its bloom, its glow, and the line itself, laid over them so that it keeps its colour. The ends
        /// are round: cut ones flicker as a needle grows, where its last piece is shorter than the line is wide.
        private func burn(_ path: VectorPath, weight: Double = 1, glow: Paint, line: Paint, on canvas: inout VectorCanvas) {
            canvas.with(clip: almond) { canvas in
                canvas.with(blend: .plusLighter) { canvas in
                    if rich {
                        canvas.with(opacity: 0.8 - 0.36 * drawn, blur: s * 0.024) { $0.stroke(path, glow, width: 0.042 * weight * s) }
                        canvas.with(opacity: 0.55, blur: s * 0.006) { $0.stroke(path, glow, width: 0.021 * weight * s) }
                    } else {
                        canvas.with(opacity: 0.25 + 0.6 * loose * pose.part) { $0.stroke(path, glow, width: (2.6 + 0.8 * pose.part * (1 - pose.held)) * thin * s) }
                    }
                }
                canvas.stroke(path, line, width: thin * weight * s)
            }
        }

        /// The arc: light that swells from a long dark tail to a burning head. Closed, it is one even ring.
        private func drawArc(on canvas: inout VectorCanvas) {
            let part = pose.part, front = head(Self.lead), length = Motion.mix(2 * .pi, Self.lead.length, Motion.smooth(part))
            func swell(_ u: Double) -> Double { Motion.smooth(u / (rich ? 0.6 : 0.35)) * (1 - Motion.smooth((u - 0.92) / 0.08)) }
            func heat(_ u: Double) -> Double {
                rich ? 0.3 + 0.6 * Motion.smooth(u / 0.7) + 0.45 * Motion.smooth((u - 0.75) / 0.17)
                    : 0.55 + 0.4 * Motion.smooth((u - 0.1) / 0.5) + 0.4 * Motion.smooth((u - 0.68) / 0.2)
            }
            // In the island the sun reaches up to the arc: where the arc is not, the ring has to be seen to be open.
            if !rich { canvas.with(clip: almond) { $0.fill(disc(ring + 0.5 * thin), RGBA.black.opacity(part * (1 - pose.held))) } }
            burn(arc(ring, front - length, front), weight: rich ? 1 + 0.1 * part : 1,
                 glow: sweep(Self.lead, length, at: ring) { u in RGBA.mix(pose.deep, pose.tint, 0.5 * u).opacity(Motion.mix(1, swell(u), part)) },
                 line: sweep(Self.lead, length, at: ring) { u in ember(Motion.mix(0.5, heat(u), part)).opacity(Motion.mix(1, rich ? swell(u).squareRoot() : swell(u), part)) },
                 on: &canvas)
            if !rich {   // the answer: on a card it is in the corona
                let back = head(Self.answer), band = Self.answer.length
                canvas.with(clip: almond, blend: .plusLighter) {
                    $0.stroke(arc(rim, back + band, back), sweep(Self.answer, band, at: rim) { u in pose.tint.opacity(0.25 * part * Motion.swell(u)) }, width: 2.4 / 22 * s, cap: .butt)
                }
            }
        }

        /// The ring that stands still: two halves, over and under the sun, with a seam between them at either end of the axis.
        /// Drawn out, the halves meet in needles. Broken, the long piece stays, and a short one by the nose has fallen off.
        private func drawRing(on canvas: inout VectorCanvas) {
            let crack = pose.crack, flare = pose.flare, needle = rich ? 0.445 : 0.43
            let end = .pi / 2 - (rich ? (0.055 + 0.5 * thin / ring) * (1 - pull) : 0)   // in the island a seam is less than a pixel
            func shaded(_ alpha: Double, _ heat: Double) -> Paint {   // down from the lid
                let y = Double(center.y) - Self.lift(pose.open) * s
                return .linear([stop(ember(0.05 + 0.3 * heat), 0.55 * alpha, 0), stop(ember(0.8 * heat), 0.85 * alpha, 0.5), stop(ember(heat), alpha, 1)],
                               from: CGPoint(x: Double(center.x), y: y), to: CGPoint(x: Double(center.x), y: y + 0.17 * s))
            }
            func point(_ a: Double, _ m: Double) -> (u: Double, v: Double) {   // a: from straight over or under the sun, + to the temple
                let x = ring * sin(a), far = Motion.smooth((abs(a) - 0.7) / (.pi / 2 - 0.7)), out = x + (a < 0 ? -1 : 1) * (needle - ring) * far
                return (Motion.mix(x, out, pull), m * Motion.mix(ring * cos(a), ring * exp(-pow(abs(out) / ring, 2.4)), pull))
            }
            func piece(_ from: Double, _ to: Double, _ m: Double, _ place: (Double, Double) -> CGPoint) -> [CGPoint] {
                let n = max(1, Int(((rich ? 48.0 : 24.0) * (to - from) / .pi).rounded(.up)))
                return (0...n).map { let p = point(from + (to - from) * Double($0) / Double(n), m); return place(p.u, p.v) }
            }
            // It jumps clear of the sun first, and turns over as it falls, till it lies partly behind the lower lid.
            let split = rich ? -0.35 : -0.5, middle = point((split - end) / 2, 1), off = crack.squareRoot(), turn = (rich ? -1.7 : -1.6) * crack * crack
            let c = cos(turn), d = sin(turn), du = (rich ? -0.085 : -0.15) * off, dv = rich ? 0.07 * off : 0
            var halves = VectorPath()
            halves.addLines(piece(Motion.mix(-end, 0.2, crack), end, -1, along))
            halves.addLines(piece(split + (rich ? 0.2 : 0.4) * crack, end, 1, along))
            halves.addLines(piece(Motion.mix(-end, split - (rich ? 0.9 : 0.7), crack), split, 1) { u, v in
                let x = u - middle.u, y = v - middle.v
                return along(middle.u + x * c - y * d + du, middle.v + x * d + y * c + dv)
            })
            burn(halves, glow: shaded(held, 0.3), line: shaded(held, (0.55 + (rich ? 0.6 : 0.25) * flare) * (1 - 0.35 * crack)), on: &canvas)
            // It burns hottest at the seams, the outer one above all; in the island only there, or red would turn to salmon,
            // and in a flash in the needles.
            let seams = rich ? [stop(ember(1), 0, 0.12), stop(ember(0.95), 0.6 * held, 0.32), stop(ember(0.7), 0, 0.42), stop(ember(0.7), 0, 0.52), stop(ember(1.25), held, 0.68), stop(ember(1), 0, 0.92)]
                             : [stop(ember(1.2), flare * held, 0.22), stop(ember(1), 0, 0.36), stop(ember(1), 0, 0.6), stop(ember(0.95), held, 0.68), stop(ember(1.2), flare * held, 0.78)]
            canvas.with(clip: almond) {
                $0.stroke(halves, .linear(seams, from: along(-needle, 0), to: along(needle, 0)), width: 0.75 * thin * s)
            }
            if pose.ward > 0.001, rich {
                // The guards. They sit a little low, so that the upper one keeps clear of the lid.
                let drop = 0.018 * pose.ward, radius = Motion.mix(ring, rim, pose.ward) - drop, half = 1.0, alpha = held * pose.ward
                var guards = VectorPath()
                for turn in [-Double.pi / 2, .pi / 2] { guards.addPath(arc(radius, turn + pose.slip - half, turn + pose.slip + half, drop: drop)) }
                burn(guards, weight: 0.8, glow: shaded(0.6 * alpha, 0.3), line: shaded(0.9 * alpha, 0.5 + 0.5 * flare), on: &canvas)
            }
        }

        /// A light that runs once round the ring.
        private func drawRunners(on canvas: inout VectorCanvas) {
            for runner in pose.runners where runner.strength > 0.001 {
                let alpha = runner.strength * Motion.swell(runner.progress), front = -Double.pi / 2 + 2 * .pi * Motion.smoother(runner.progress)
                let stops = [stop(pose.hot, 0, 0), stop(pose.hot, 0, 0.55), stop(pose.hot, 0.5 * alpha, 0.85), stop(.white, alpha, 0.995), stop(.white, 0, 1)]
                let mirrored = stops.reversed().map { GradientStop($0.color, at: 1 - $0.location) }
                canvas.with(clip: almond, blur: rich ? s * 0.006 : 0, blend: .plusLighter) {
                    $0.stroke(disc(ring), .angular(side > 0 ? stops : mirrored, center: center, angle: screen(front)), width: 1.7 * thin * s)
                }
            }
        }

        /// The lids: the light of the eye catches their edges and fades over the skin beyond. Shut, they keep one line of it.
        private func drawLids(on canvas: inout VectorCanvas) {
            let light = pose.light, flare = pose.flare, shut = 1 - open
            func lit(_ alpha: Double, _ color: RGBA) -> Paint {   // brightest where the arc's light falls on them
                rich ? round([stop(color, alpha, 0.2), stop(color, 0.7 * alpha, 0.42), stop(color, 0.2 * alpha, 0.72), stop(color, 0, 1)], 0.46,
                             CGPoint(x: Double(center.x + pool.x) / 2, y: Double(center.y + pool.y) / 2))
                     : round([stop(color, Motion.mix(0.5, 1, shut) * alpha, 0.2), stop(color, Motion.mix(0.45, 0.85, shut) * alpha, 0.5), stop(color, Motion.mix(0.15, 0.45, shut) * alpha, 0.75), stop(color, 0, 1)], 0.46)
            }
            if rich {
                func beyond(_ line: VectorPath, _ from: CGPoint, _ to: CGPoint, _ far: Double) -> VectorPath {
                    var path = line
                    path.addLine(to: CGPoint(x: Double(to.x), y: Double(center.y) + far * s)); path.addLine(to: CGPoint(x: Double(from.x), y: Double(center.y) + far * s)); path.closeSubpath()
                    return path
                }
                canvas.with(clip: beyond(upper, inner, outer, -0.46), blur: s * 0.018, blend: .plusLighter) { $0.stroke(upper, lit((0.55 + 0.7 * flare) * light, pose.deep), width: 0.045 * s, cap: .butt) }
                canvas.with(clip: beyond(lower, outer, inner, 0.46), blur: s * 0.018, blend: .plusLighter) { $0.stroke(lower, lit((0.35 + 0.6 * flare) * light, pose.deep), width: 0.04 * s, cap: .butt) }
            }
            // In the island the lid lies over the top of the ring and hides it: adding up, the two would burn there twice as bright.
            canvas.with(blend: rich ? .plusLighter : .normal) { canvas in
                canvas.stroke(upper, lit((rich ? 0.6 + 0.3 * shut + 0.4 * flare : 0.9 + 0.3 * flare) * light, ember((rich ? 0.3 : 0.4) + (rich ? 0.4 : 0.2) * shut * light * light)),
                              width: rich ? max(0.009 * s, 0.9) : 0.05 * s)
                canvas.stroke(lower, lit((rich ? 0.35 : 0.6) * (1 + flare) * open * light, ember(0.3)), width: max(0.007 * s, 0.8))
            }
        }
    }
}
