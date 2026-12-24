import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

extension HorizonForm {
    /// An arc the ring parts into: how far out it runs (0 at the sun, 1 at the rim), how long it is, which way and
    /// how fast it turns (radians a second), and where it starts. Lengths and speeds share nothing, so that the
    /// arcs never line up into a pattern of their own.
    private struct Glide { var reach: Double, length: Double, speed: Double, phase: Double }
    private static let glides = [
        Glide(reach: 0, length: 3.4, speed: 2.1, phase: 0.4),
        Glide(reach: 0.5, length: 2.6, speed: -1.45, phase: 2.6),
        Glide(reach: 1, length: 1.6, speed: 0.95, phase: 4.4),
    ]
    /// In the island there is room for two: a line, a dark pixel, a line.
    private static let faceGlides = [
        Glide(reach: 0, length: 4.2, speed: 2.1, phase: 0.4),
        Glide(reach: 1, length: 2.2, speed: -1.3, phase: 2.6),
    ]

    /// Whatever the style, it is the size that says how much there is room for: the face on the card is 52 pt.
    static func draw(_ frame: MascotFrame, style: MascotStyle, size: Double) -> VectorCanvas {
        draw(Pose.mix(frame.blend(over: blendTime).map { (Self.pose($0.span, frame), $0.weight) }), time: frame.time, size: size)
    }

    static func draw(_ pose: Pose, time: Double, size: Double) -> VectorCanvas {
        var canvas = VectorCanvas()
        guard size > 1 else { return canvas }
        for side in [-1.0, 1.0] { eye(&canvas, pose, time: time, side: side, s: size, rich: size >= 48) }
        return canvas
    }

    /// One eye. `side` is -1 for the left one and 1 for the right: they mirror each other, the turning included.
    /// Everything is laid out in the eye's own frame: x towards the temple, y down, in units of `s`, 0 in the middle
    /// of the sun. `rich` is the drawing for a card; the other one is for the island, where every pixel counts:
    /// fewer lines, bolder, on whole pixels, and not a single blur.
    private static func eye(_ canvas: inout VectorCanvas, _ pose: Pose, time: Double, side: Double, s: Double, rich: Bool) {
        let apart = rich ? s * 0.515 : (s * 0.545).rounded()
        let cx = s + side * apart, cy = rich ? s * 0.5 : (s * 0.5).rounded()
        let center = CGPoint(x: cx, y: cy)
        let tint = pose.tint, deep = pose.deep, light = pose.light, flare = pose.flare
        /// The eye's axis runs down to the nose, and the ring's needles run along it.
        let tilt = -0.185, cosT = cos(tilt), sinT = sin(tilt)

        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: cx + side * x * s, y: cy + y * s) }
        func along(_ u: Double, _ v: Double) -> CGPoint { at(u * cosT - v * sinT, u * sinT + v * cosT) }
        /// An angle from the eye's axis, clockwise in the right eye, as one on screen.
        func screen(_ a: Double) -> Double { side > 0 ? a + tilt : .pi - a - tilt }
        func disc(_ radius: Double) -> VectorPath { VectorPath { $0.addCircle(center: center, radius: radius * s) } }
        func arc(_ radius: Double, _ from: Double, _ to: Double, drop: Double = 0) -> VectorPath {
            VectorPath { $0.addArc(center: at(0, drop), radius: radius * s, startAngle: screen(from), endAngle: screen(to)) }
        }
        func stop(_ color: RGBA, _ alpha: Double, _ place: Double) -> GradientStop {
            GradientStop(RGBA(color.r, color.g, color.b, Motion.clamp(alpha)), at: place)
        }
        func round(_ stops: [GradientStop], _ radius: Double, _ c: CGPoint? = nil) -> Paint { .radial(stops, center: c ?? center, startRadius: 0, endRadius: radius * s) }
        /// Paint for the finer lines, by how far along the eye's axis they have come from the sun, the same on both sides
        /// but for `lean` (-1 all the light by the nose, 1 all of it by the temple).
        func beside(_ stops: [(x: Double, color: RGBA, alpha: Double)], lean: Double = 0) -> Paint {
            .linear(stops.reversed().map { stop($0.color, $0.alpha * (1 - lean), 0.5 - $0.x / 0.9) } + stops.map { stop($0.color, $0.alpha * (1 + lean), 0.5 + $0.x / 0.9) },
                    from: along(-0.45, 0), to: along(0.45, 0))
        }
        /// The colour of a line by how hot it is: 0 going out, 0.5 his colour, 1 burning, 1.5 white.
        func ember(_ heat: Double) -> RGBA {
            heat < 0.5 ? RGBA.mix(deep, tint, Motion.clamp(heat * 2)) : heat < 1 ? RGBA.mix(tint, pose.hot, heat * 2 - 1) : RGBA.mix(pose.hot, .white, Motion.clamp((heat - 1) * 2))
        }

        // The lids. The corner by the nose sits lower and the upper lid is highest towards the temple: a frown.
        // Shut, they meet a little below the sun.
        let open = pose.open * (1 - pose.shut), shutAt = rich ? 0.125 : 2.5 / 22
        func lift(_ open: Double) -> Double { 0.02 + 0.27 * open }
        func fall(_ open: Double) -> Double { Motion.mix(shutAt, rich ? 0.30 : 0.33, open) }
        let inner = at(-0.45, 0.10), outer = at(0.45, -0.07)
        let top = at(Motion.mix(-0.12, 0.10, open), Motion.mix(shutAt, -lift(1), rich ? open : 0.9 * open)), bottom = at(Motion.mix(-0.12, -0.09, open), fall(open))
        let bend = Motion.mix(0.5, 0.72, open)
        func arch(_ path: inout VectorPath, from a: CGPoint, over m: CGPoint, to b: CGPoint) {
            func toward(_ p: CGPoint, _ q: CGPoint, _ kx: Double, _ ky: Double) -> CGPoint {
                CGPoint(x: Motion.mix(Double(p.x), Double(q.x), kx), y: Motion.mix(Double(p.y), Double(q.y), ky))
            }
            path.addCurve(to: m, control1: toward(a, m, 0.40, bend), control2: toward(m, a, 0.45, 0))
            path.addCurve(to: b, control1: toward(m, b, 0.45, 0), control2: toward(b, m, 0.40, bend))
        }
        var upper = VectorPath(), lower = VectorPath(), almond = VectorPath()
        upper.move(to: inner); arch(&upper, from: inner, over: top, to: outer)
        lower.move(to: outer); arch(&lower, from: outer, over: bottom, to: inner)
        almond.move(to: inner); arch(&almond, from: inner, over: top, to: outer); arch(&almond, from: outer, over: bottom, to: inner)
        almond.closeSubpath()

        // What the pattern has to fit in is how far this mood lifts the lid: a blink only covers it.
        let sun = rich ? 0.108 * pose.sun : 0.126, thin = rich ? max(0.0105, 0.9 / s) : 0.057
        let ring = rich ? max(sun + 0.018, min(0.145, lift(pose.open) - 0.012)) : 0.155
        let rim = rich ? max(ring + 0.03, min(0.225, lift(pose.open) - 0.014)) : 0.26
        /// How much light the shadow of the upper lid leaves to a line at this height.
        func shade(_ y: Double) -> Double { Motion.mix(rich ? 0.35 : 0.7, 1, Motion.smooth((y + lift(pose.open)) / 0.16)) }

        // The arcs' light, and where it pools: among their heads.
        let loose = (1 - pose.held) * light, part = pose.part, arcs = rich ? glides : faceGlides
        func head(_ glide: Glide) -> Double { glide.phase + glide.speed * time + 0.45 * sin(time * 0.8 + glide.phase) }
        var pool = center, lean = 0.0
        if loose > 0.001 {
            let heads = arcs.map { screen(head($0)) }, reach = 0.14 / Double(arcs.count) * loose * part * s
            pool = CGPoint(x: cx + reach * heads.reduce(0) { $0 + cos($1) }, y: cy + reach * heads.reduce(0) { $0 + sin($1) })
            lean = 3.5 * side * Double(pool.x - center.x) / s
        }

        // The light the eye throws on the dark around it.
        canvas.with(blend: .plusLighter) { canvas in
            let shine = (0.16 + 0.6 * flare) * light * (0.35 + 0.65 * open)
            canvas.fill(disc(0.48), round([1, 0.74, 0.5, 0.27, 0.09, 0].enumerated().map { stop(deep, shine * $1, Double($0) / 5) }, 0.48))
        }
        if open > 0.004 {
            canvas.with(clip: almond, blend: .plusLighter) { canvas in
                // What little of the iris the line lights: most of it round the sun, nothing at the rim. In the island
                // it takes more, or a ring in the dark would be one half of a pair of spectacles. A flash is for the lines
                // and their bloom, and the iris stays dark behind them; in the island nothing blooms, so there it takes that too.
                let floor = (rich ? 1 : 2.8 - loose - pose.held * (1.3 * pose.crack + 1.5 * min(pose.pull, 1))) * light
                let flood = rich ? 0.2 * flare : flare
                canvas.fill(almond, round([stop(deep, (0.55 + 0.35 * flood) * floor, 0.24), stop(deep, (0.30 + 0.4 * flood) * floor, 0.40),
                                           stop(deep, (0.08 + 0.3 * flood) * floor, 0.66), stop(deep, 0, 1)], 0.44, pool))
                if flare > 0.001 { canvas.fill(disc(0.3), round([stop(tint, 0.1 * flare, 0.3), stop(tint, 0.035 * flare, 0.6), stop(tint, 0, 1)], 0.3)) }
                // Finer lines beyond the ring, all but dark: light bends round the sun, from one corner of the eye to
                // the other. As many as there are pixels for, and all of them above the lower lid. They are lit beside the
                // sun and dim over and under it: they run to the corners, and must not close into ripples round the pupil.
                var field = VectorPath()
                if rich {
                    let room = fall(pose.open) - 0.014 - ring, count = min(6, max(3, Int(s / 20)))
                    for k in 1...count {
                        let u = Double(k) / Double(count), h = ring + room * u * (0.75 + 0.25 * u), w = ring * (1 + 0.96 * u)
                        for m in [-1.0, 1.0] {
                            field.addLines((-16...16).map { j in let x = Double(j) / 16 * 0.45; return along(x, m * h * exp(-pow(abs(x) / w, 2.2))) })
                        }
                    }
                    let bright = (0.6 + 0.4 * flare) * light
                    canvas.stroke(field, beside([(0, deep, 0.14 * light), (0.12, deep, 0.2 * light), (0.21, tint, bright), (0.30, deep, bright), (0.44, deep, 0)], lean: lean),
                                  width: max(0.0035 * s, 0.5), cap: .butt)
                }
                // Light running along them; in the island, where they do not show, over the iris itself.
                for wave in pose.waves where wave.strength > 0.001 {
                    let place = Motion.mix(0.30, 1, wave.place), k = wave.strength * light
                    if rich {
                        let x = 0.45 * (place - 0.05)
                        canvas.stroke(field, beside([(max(0, x - 0.09), tint, 0), (x, ember(0.8), k), (min(0.45, x + 0.07), tint, 0)]), width: max(0.0055 * s, 0.6), cap: .butt)
                    } else {
                        canvas.fill(almond, round([stop(tint, 0, max(0, place - 0.22)), stop(tint, 0.32 * k, place - 0.05), stop(tint, 0, min(1, place + 0.12))], 0.45))
                    }
                }
            }
            canvas.with(clip: almond) { canvas in   // the shadow the upper lid lays on all that
                canvas.fill(almond, .linear([stop(.black, 0.85, 0), stop(.black, 0.4, 0.45), stop(.black, 0, 1)], from: top, to: CGPoint(x: Double(top.x), y: Double(top.y) + 0.16 * s)))
            }

            /// A burning line: its bloom, its glow, and the line itself, laid over them so that it keeps its colour. The ends
            /// are round: cut ones flicker as a needle grows, where its last piece is shorter than the line is wide.
            func burn(_ path: VectorPath, glow: Paint, line: Paint, weight: Double = 1) {
                canvas.with(clip: almond) { canvas in
                    canvas.with(blend: .plusLighter) { canvas in
                        if rich {
                            canvas.with(opacity: 0.8, blur: s * 0.024) { $0.stroke(path, glow, width: 0.042 * weight * s) }
                            canvas.with(opacity: 0.55, blur: s * 0.006) { $0.stroke(path, glow, width: 0.021 * weight * s) }
                        } else {
                            canvas.with(opacity: 0.25) { $0.stroke(path, glow, width: 2.6 * thin * s) }
                        }
                    }
                    canvas.stroke(path, line, width: thin * weight * s)
                }
            }

            // The arcs. Light has no head and no tail here: it swells along the arc and dies away behind. Closed, they
            // are one even ring.
            if loose > 0.001 {
                if !rich {   // At this size the ring itself stays, dim, and its light runs on it.
                    canvas.with(clip: almond) { $0.stroke(disc(ring), ember(0.35).opacity(Motion.clamp(0.6 * loose)), width: thin * s) }
                }
                for glide in arcs {
                    let radius = Motion.mix(ring, Motion.mix(rich ? sun + 0.022 : ring, rim, glide.reach), part)
                    let length = Motion.mix(2 * .pi, glide.length, Motion.smooth(part)), way = glide.speed < 0 ? -1.0 : 1.0
                    let front = head(glide), margin = (2 * .pi - length) / 2, clockwise = way * side > 0
                    func trail(_ color: (Double) -> RGBA) -> Paint {   // by how far along the arc, 0 at the back
                        var stops = (0...12).map { j in
                            let u = Double(j) / 12, c = color(u), y = radius * sin(front - way * length * (1 - u) + tilt)
                            return stop(c, c.a * loose * shade(y), (margin + length * (clockwise ? u : 1 - u)) / (2 * .pi))
                        }
                        if !clockwise { stops.reverse() }
                        return .angular(stops, center: center, angle: screen(front) - (clockwise ? length : 0) - margin)
                    }
                    func streak(_ u: Double) -> Double { Motion.smooth(u / 0.72) * (1 - Motion.smooth((u - 0.74) / 0.26)) }
                    burn(arc(radius, front - way * length, front),
                         glow: trail { u in RGBA.mix(deep, tint, 0.5 * u).opacity(Motion.mix(1 / 3, streak(u), part)) },
                         line: trail { u in ember(Motion.mix(0.5, 0.15 + 0.85 * streak(u), part)).opacity(Motion.mix(1, streak(u).squareRoot(), part)) })
                }
            }

            // The ring that stands still: two halves, over and under the sun, with a seam between them at either end of the
            // axis. Drawn out, the halves meet in needles; broken, the lower one has fallen off the sun.
            let held = pose.held * light
            if held > 0.001 {
                let pull = min(pose.pull, 1), needle = rich ? 0.445 : 0.43
                let seam = rich ? (0.055 + 0.5 * thin / ring) * (1 - pull) : 0   // in the island it would be less than a pixel
                let fallen = -0.25 * pose.crack, c = cos(fallen), d = sin(fallen)
                func shaded(_ alpha: Double, _ heat: Double) -> Paint {   // down from the lid
                    let y = cy - lift(pose.open) * s
                    return .linear([stop(ember(0.05 + 0.3 * heat), 0.55 * alpha, 0), stop(ember(0.8 * heat), 0.85 * alpha, 0.5), stop(ember(heat), alpha, 1)],
                                   from: CGPoint(x: cx, y: y), to: CGPoint(x: cx, y: y + 0.17 * s))
                }
                var halves = VectorPath()
                for m in [-1.0, 1.0] {
                    let steps = rich ? 24 : 12
                    halves.addLines((-steps...steps).map { j in
                        let a = Double(j) / Double(steps) * (.pi / 2 - seam), x = ring * sin(a)
                        let far = Motion.smooth((abs(a) - 0.7) / (.pi / 2 - 0.7)), out = x + (a < 0 ? -1 : 1) * (needle - ring) * far
                        let u = Motion.mix(x, out, pull), v = m * Motion.mix(ring * cos(a), ring * exp(-pow(abs(out) / ring, 2.4)), pull)
                        return m < 0 ? along(u, v) : along(u * c - v * d - 0.12 * pose.crack, u * d + v * c + 0.033 * pose.crack)
                    })
                }
                burn(halves, glow: shaded(held, 0.3), line: shaded(held, (0.55 + 0.6 * flare) * (1 - 0.35 * pose.crack)))
                // It burns hottest at the seams, the outer one above all; in the island only there, or red would turn to salmon.
                let seams = rich ? [stop(ember(1), 0, 0.12), stop(ember(0.95), 0.6 * held, 0.32), stop(ember(0.7), 0, 0.42), stop(ember(0.7), 0, 0.52), stop(ember(1.25), held, 0.68), stop(ember(1), 0, 0.92)]
                                 : [stop(ember(1), flare * held, 0.2), stop(ember(1), 0, 0.4), stop(ember(1), 0, 0.6), stop(ember(0.95 + 0.4 * flare), held, 0.68), stop(ember(1), flare * held, 0.8)]
                canvas.with(clip: almond) { canvas in
                    canvas.stroke(halves, .linear(seams, from: along(-needle, 0), to: along(needle, 0)), width: 0.75 * thin * s)
                }
                if pose.ward > 0.001, rich {
                    // The guards. They sit a little low, so that the upper one keeps clear of the lid.
                    let drop = 0.018 * pose.ward, radius = Motion.mix(ring, rim, pose.ward) - drop, half = 1.0, alpha = held * pose.ward
                    var guards = VectorPath()
                    for turn in [-Double.pi / 2, .pi / 2] { guards.addPath(arc(radius, turn + pose.slip - half, turn + pose.slip + half, drop: drop)) }
                    burn(guards, glow: shaded(0.6 * alpha, 0.3), line: shaded(0.9 * alpha, 0.5 + 0.5 * flare), weight: 0.8)
                }
            }
            // A light that runs once round the ring.
            for runner in pose.runners where runner.strength > 0.001 {
                let alpha = runner.strength * Motion.swell(runner.progress), front = -Double.pi / 2 + 2 * .pi * Motion.smoother(runner.progress)
                let stops = [stop(pose.hot, 0, 0), stop(pose.hot, 0, 0.55), stop(pose.hot, 0.5 * alpha, 0.85), stop(.white, alpha, 0.995), stop(.white, 0, 1)]
                let mirrored = stops.reversed().map { GradientStop($0.color, at: 1 - $0.location) }
                canvas.with(clip: almond, blur: rich ? s * 0.006 : 0, blend: .plusLighter) { canvas in
                    canvas.stroke(disc(ring), .angular(side > 0 ? stops : mirrored, center: center, angle: screen(front)), width: 1.7 * thin * s)
                }
            }
            // The sun is black: nothing is darker.
            canvas.with(clip: almond) { $0.fill(disc(sun), .black) }
        }

        // The lids: the light of the eye catches their edges and fades over the skin beyond. Shut, they keep one line of it.
        func lit(_ alpha: Double, _ color: RGBA) -> Paint {
            round([stop(color, alpha, 0.2), stop(color, (rich ? 0.7 : 0.85) * alpha, 0.42), stop(color, (rich ? 0.2 : 0.45) * alpha, 0.72), stop(color, 0, 1)], 0.46)
        }
        canvas.with(blend: .plusLighter) { canvas in
            if rich {
                func beyond(_ line: VectorPath, _ from: CGPoint, _ to: CGPoint, _ far: Double) -> VectorPath {
                    var path = line
                    path.addLine(to: CGPoint(x: Double(to.x), y: cy + far * s)); path.addLine(to: CGPoint(x: Double(from.x), y: cy + far * s)); path.closeSubpath()
                    return path
                }
                canvas.with(clip: beyond(upper, inner, outer, -0.46), blur: s * 0.018) { $0.stroke(upper, lit((0.55 + 0.7 * flare) * light, deep), width: 0.045 * s, cap: .butt) }
                canvas.with(clip: beyond(lower, outer, inner, 0.46), blur: s * 0.018) { $0.stroke(lower, lit((0.35 + 0.6 * flare) * light, deep), width: 0.04 * s, cap: .butt) }
            }
            let shut = 1 - open
            canvas.stroke(upper, lit((rich ? 0.6 + 0.3 * shut + 0.4 * flare : 0.9 + 0.3 * flare) * light, ember((rich ? 0.3 : 0.4) + 0.4 * shut * light * light)),
                          width: rich ? max(0.009 * s, 0.9) : 0.05 * s)
            canvas.stroke(lower, lit((rich ? 0.35 : 0.6) * (1 + flare) * open * light, ember(0.3)), width: max(0.007 * s, 0.8))
        }
    }
}
