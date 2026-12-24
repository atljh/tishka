import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

extension WhirlForm {
    // DEV KNOBS (remove)
    static func knob(_ name: String, _ fallback: Double) -> Double { ProcessInfo.processInfo.environment["K_" + name].flatMap(Double.init) ?? fallback }
    /// A great circle a stream runs on, seen at a tilt: how far it is tipped (0 would face us), which way it leans,
    /// how fast it turns (a negative speed runs the other way), where it starts and how far from the heart it runs.
    private struct Orbit { var tilt: Double, lean: Double, speed: Double, phase: Double, radius: Double }

    private static let orbits: [Orbit] = [
        Orbit(tilt: 1.08, lean: -0.45, speed: 1, phase: 0, radius: 0.9),
        Orbit(tilt: 1.12, lean: 0.95, speed: -1.13, phase: 2.1, radius: 0.88),
        Orbit(tilt: 0.98, lean: 2.2, speed: 0.87, phase: 4.2, radius: 0.92),
        Orbit(tilt: 1.10, lean: 1.75, speed: 1.21, phase: 1.0, radius: 0.64),
        Orbit(tilt: 0.87, lean: 3.6, speed: -0.93, phase: 3.3, radius: 0.9),
    ]

    static func draw(_ frame: MascotFrame, style: MascotStyle, size: Double) -> VectorCanvas {
        var canvas = VectorCanvas()
        guard size > 1 else { return canvas }
        let pose = Pose.mix(frame.blend(over: blendTime).map { (Self.pose($0.span, frame), $0.weight) })
        // How much room there is for fine structure: none in the island, all of it from 120 pt up.
        let fine = style == .full ? Motion.smooth((size - 30) / 90) : 0
        let rich = fine > 0.5
        let rest = size * 0.32, r = rest * pose.radius
        let c = CGPoint(x: size / 2, y: size / 2 + pose.drop * rest)
        let cx = Double(c.x), cy = Double(c.y)
        // Nothing reaches further from the centre than this, glow included.
        let room = size * 0.49 - abs(pose.drop) * rest
        let tint = pose.tint, hot = pose.hot, edge = pose.edge
        // The ball itself can only be so bright before it goes flat: light beyond that leaves it as glow.
        let light = min(pose.light, 1.05), flare = pose.bloom + 2 * max(0, pose.light - 1.05)
        // A dim heart glows in his colour, not in grey.
        let white = RGBA.mix(hot, .white, Motion.smooth((pose.light - 0.35) / 0.5))
        let clock = frame.time + pose.lag
        // In the island the heart steps back while the whirl turns, or the arms would drown in it.
        let heart = r * 0.4 * pose.core * (1 - knob("HEART", 0.32) * (1 - fine) * min(1, pose.slow + pose.fast))
        let rim = RGBA.mix(tint, .white, 0.55), rimWidth = max(r * Motion.mix(0.05, 0.024, fine), rich ? 0.8 : 0.6)

        func stop(_ color: RGBA, _ alpha: Double, _ at: Double) -> GradientStop {
            GradientStop(RGBA(color.r, color.g, color.b, Motion.clamp(alpha)), at: at)
        }
        func disc(_ center: CGPoint, _ radius: Double) -> VectorPath { VectorPath { $0.addCircle(center: center, radius: radius) } }
        func polar(_ radius: Double, _ angle: Double) -> CGPoint { CGPoint(x: cx + radius * cos(angle), y: cy + radius * sin(angle)) }
        /// A patch of light on the rim, fading both ways along it.
        func rimLight(_ canvas: inout VectorCanvas, at angle: Double, strength: Double) {
            canvas.stroke(VectorPath { $0.addArc(center: c, radius: r * 0.972, startAngle: angle - 0.8, endAngle: angle + 0.8) },
                          .radial([stop(.white, 0.95 * strength, 0), stop(rim, 0.4 * strength, 0.45), stop(rim, 0, 1)],
                                  center: polar(r * 0.972, angle), startRadius: 0, endRadius: r * 0.7), width: rimWidth * 1.7, cap: .butt)
        }
        /// A band along the glass from one angle to another, swelling in the middle.
        func crescent(_ radius: Double, from: Double, to: Double, width: Double) -> VectorPath {
            var line: [CGPoint] = [], half: [Double] = []
            for j in 0...8 {
                let u = Double(j) / 8
                line.append(polar(radius, from + (to - from) * u))
                half.append(width * sin(.pi * u))
            }
            return ribbon(line, half)
        }

        /// The whirl: arms winding out of the heart in a tilted plane, wider and brighter on the side nearer to us:
        /// a soft veil with, as far as it is `crisp`, bright filaments in it. A negative `wind` winds it the other way.
        func whirl(_ canvas: inout VectorCanvas, weight: Double, phase: Double, wind: Double, tilt: Double, crisp: Double, spots: Double = 0) {
            guard weight > 0.001 else { return }
            let lean = -0.35 + pose.sway
            let cosT = cos(tilt), sinT = sin(tilt), cosL = cos(lean), sinL = sin(lean)
            // There is no telling one turn from two in the island: there the arms are short and bold.
            let turns = Motion.mix(wind < 0 ? -2.8 : 3.5, wind, fine), reach = 0.64
            let steps = rich ? 20 : 10
            let near = CGPoint(x: cx - sinL * sinT * r * 0.2, y: cy + cosL * sinT * r * 0.2)
            func arm(_ start: Double, length: Double, width: Double) -> VectorPath {
                var line: [CGPoint] = [], half: [Double] = []
                for j in 0...steps {
                    let u = Double(j) / Double(steps)
                    let angle = start - turns * length * u, far = r * (Motion.mix(0.08, 0.14, fine) + reach * length * pow(u, 0.9))
                    let x = far * cos(angle), y = far * sin(angle)
                    line.append(CGPoint(x: cx + x * cosL - y * cosT * sinL, y: cy + x * sinL + y * cosT * cosL))
                    half.append(width * (0.35 + 0.65 * sin(.pi * pow(u, 0.6))) * (1 - Motion.smooth((u - 0.7) / 0.3)) * (1 + 0.5 * sinT * y / r))
                }
                return ribbon(line, half)
            }
            func shine(_ alpha: Double) -> Paint {
                .radial([stop(white, 0.9 * alpha, 0.12), stop(hot, 0.7 * alpha, 0.45), stop(tint, 0.2 * alpha, 0.8), stop(tint, 0, 1)],
                        center: near, startRadius: 0, endRadius: r * (0.34 + reach))
            }
            for i in 0..<2 {
                let start = phase + Double(i) * .pi
                if rich {
                    canvas.with(blur: r * 0.05) { $0.fill(arm(start, length: 1, width: r * 0.085), shine(0.45 * weight)) }
                    canvas.with(blur: r * 0.014) { $0.fill(arm(start, length: 1, width: r * 0.026), shine(crisp * weight)) }
                    canvas.with(blur: r * 0.02) { $0.fill(arm(start + .pi / 2, length: 0.7, width: r * 0.018), shine(0.45 * crisp * weight)) }
                } else {
                    canvas.with(blur: r * 0.06) { $0.fill(arm(start, length: 1, width: r * Motion.mix(0.14, 0.08, fine * 2)), shine(weight)) }
                }
                // Where an arm of a turning whirl points, the glass lights up.
                if spots > 0 {
                    let tip = start - turns, x = cos(tip), y = sin(tip)
                    rimLight(&canvas, at: atan2(x * sinL + y * cosT * cosL, x * cosL - y * cosT * sinL), strength: spots * weight)
                }
            }
        }

        /// A stream: a comet on a tilted orbit. Its light is a sweep round the centre, so that it can fade along its
        /// tail, dim on the far side of the ball and go out behind the heart.
        func stream(_ canvas: inout VectorCanvas, _ orbit: Orbit, head: Double, reach: Double, weight: Double) {
            let a = r * orbit.radius, cosT = cos(orbit.tilt), sinT = sin(orbit.tilt), cosL = cos(orbit.lean), sinL = sin(orbit.lean)
            let way = orbit.speed < 0 ? -1.0 : 1.0, steps = rich ? 16 : 10, width = r * Motion.mix(knob("CW", 0.11), 0.03, fine)
            var line: [CGPoint] = [], half: [Double] = [], colors: [RGBA] = [], angles: [Double] = []
            var turned = 0.0, last = 0.0
            for j in 0...steps {
                let u = Double(j) / Double(steps), angle = head - way * reach * (1 - u)
                let flat = a * cos(angle), deep = a * sin(angle) * cosT
                let x = flat * cosL - deep * sinL, y = flat * sinL + deep * cosL
                let near = sin(angle) * sinT, depth = Motion.smooth(0.5 + 0.5 * near)
                let behind = Motion.smooth(-near / 0.2) * (1 - Motion.smooth(((x * x + y * y).squareRoot() / heart - 0.6) / 0.6))
                let far = Motion.mix(knob("FAR", 0.22), 0.22, fine)
                let lit = weight * (far + (1 - far) * depth) * (1 - behind) * pow(u, knob("TAIL", 2)) * (1 - 0.5 * Motion.smooth((u - 0.92) / 0.08))
                let color = u < 0.6 ? RGBA.mix(tint, hot, u / 0.6) : RGBA.mix(hot, .white, (u - 0.6) / 0.4)
                line.append(CGPoint(x: cx + x, y: cy + y))
                half.append(width * pow(u, 0.8) * (1 - 0.8 * Motion.smooth((u - 0.86) / 0.14)) * (0.65 + 0.6 * depth))
                colors.append(RGBA(color.r, color.g, color.b, Motion.clamp(lit)))
                let screen = atan2(y, x)
                if j > 0 { turned += (screen - last).remainder(dividingBy: 2 * .pi) }
                last = screen
                angles.append(turned)
            }
            let gap = (2 * Double.pi - abs(turned)) / 2
            guard gap > 0.05 else { return }
            let tail = atan2(Double(line[0].y) - cy, Double(line[0].x) - cx)
            var stops = (0...steps).map { GradientStop(colors[$0], at: ((turned < 0 ? angles[$0] - turned : angles[$0]) + gap) / (2 * .pi)) }
            if turned < 0 { stops.reverse() }
            canvas.fill(ribbon(line, half), .angular(stops, center: c, angle: (turned < 0 ? tail + turned : tail) - gap))
        }

        canvas.with(blend: .plusLighter) { canvas in
            // The glow he throws on the dark around him: what he lets go shows outside the glass, not on it.
            let halo = min(r * (1.42 + 0.2 * flare), room), limb = min(r / halo, 0.9), shine = light * (1 + 0.9 * flare)
            canvas.fill(disc(c, halo), .radial([stop(tint, 0.1 * light, 0), stop(tint, 0.14 * light, limb * 0.86), stop(tint, 0.3 * shine, limb),
                                                stop(edge, 0.1 * shine, limb + (1 - limb) * 0.45), stop(edge, 0, 1)],
                                               center: c, startRadius: 0, endRadius: halo))
            // The ball: white-hot inside, his colour around it, a deeper one towards the edge, and the glass catching light at the very edge.
            let dim = 1 - 0.35 * pose.gather, deep = RGBA.mix(tint, edge, 0.55)
            canvas.fill(disc(c, r), .radial([stop(white, 0.7 * light, 0), stop(hot, 0.85 * light, 0.18), stop(tint, 0.9 * light * dim, 0.42),
                                             stop(deep, 0.92 * light * dim, 0.66), stop(edge, 0.95 * light * dim, 0.86),
                                             stop(edge, 0.8 * light, 0.94), stop(deep, 0.8 * light, 0.985), stop(deep, 0, 1)],
                                            center: c, startRadius: 0, endRadius: r))
            // The tracks the streams run on, on the near side of the glass: faint, and only where there is room to see them.
            if rich {
                let show = (0.03 + 0.08 * min(pose.drift + pose.race, 1)) * light
                for orbit in orbits where orbit.radius > 0.8 {
                    let a = r * orbit.radius, b = a * cos(orbit.tilt)
                    canvas.with(transform: .rotation(orbit.lean, around: c)) { canvas in
                        canvas.stroke(VectorPath { $0.addEllipse(in: CGRect(x: cx - a, y: cy - b, width: a * 2, height: b * 2)) },
                                      .angular([stop(hot, 0.15 * show, 0), stop(hot, show, 0.25), stop(hot, 0.15 * show, 0.5), stop(hot, 0, 0.75), stop(hot, 0.15 * show, 1)],
                                               center: c, angle: 0), width: max(r * 0.012, 0.5))
                    }
                }
            }
            whirl(&canvas, weight: 0.6 * pose.calm * light, phase: 0.9, wind: 5.6, tilt: 0.98, crisp: 0.35)
            whirl(&canvas, weight: pose.slow * light * Motion.mix(knob("ARMS", 1), 1, fine), phase: clock * 1.05, wind: 5.6, tilt: 0.98, crisp: 1, spots: Motion.mix(knob("SPOTS", 0.7), 0.3, fine))
            whirl(&canvas, weight: pose.fast * light * Motion.mix(knob("ARMS", 1), 1, fine), phase: clock * knob("SPIN", 3.9), wind: 6.2, tilt: 0.98, crisp: 1, spots: Motion.mix(knob("SPOTS", 0.7), 0.3, fine))
            whirl(&canvas, weight: pose.inward * light, phase: clock * 0.9, wind: -4.4, tilt: 0.7, crisp: 0.6)
            for (weight, turn, reach, count) in [(pose.drift, 1.4, 1.6, rich ? 3 : Int(knob("COUNT", 2))), (pose.race, knob("RACE", 5.4), knob("REACH", 2.7), rich ? 5 : Int(knob("COUNT", 2)))] where weight * knob("COMETS", 1) > 0.001 {
                canvas.with(blur: size * Motion.mix(0.012, 0.004, fine)) { canvas in
                    for orbit in orbits.prefix(count) {
                        stream(&canvas, orbit, head: clock * turn * orbit.speed + orbit.phase, reach: reach, weight: weight * light)
                    }
                }
            }
            // The heart.
            canvas.fill(disc(c, heart), .radial([stop(white, light, 0), stop(white, 0.6 * light, 0.38), stop(hot, 0.22 * light, 0.72), stop(hot, 0, 1)],
                                               center: c, startRadius: 0, endRadius: heart))
            // Light catching the rim, most of it at the upper left and an answer to it at the lower right.
            let rimLit = light * (1 + 0.6 * flare)
            canvas.stroke(disc(c, r * 0.972), .angular([stop(rim, 0.8 * rimLit, 0), stop(rim, 0.2 * rimLit, 0.2), stop(rim, 0.12 * rimLit, 0.36),
                                                        stop(rim, 0.3 * rimLit, 0.5), stop(rim, 0.12 * rimLit, 0.64), stop(rim, 0.2 * rimLit, 0.8),
                                                        stop(rim, 0.8 * rimLit, 1)], center: c, angle: -2.36), width: rimWidth)
            if rich {
                // Glass: a crisp reflection of the light above him, and the same light gathered on the far wall.
                canvas.with(blur: r * 0.028) { $0.fill(crescent(r * 0.83, from: -2.95, to: -1.7, width: r * 0.032), RGBA.white.opacity(Motion.clamp(0.3 * light))) }
                canvas.with(blur: r * 0.05) { $0.fill(crescent(r * 0.83, from: 0.2, to: 1.35, width: r * 0.07), hot.opacity(Motion.clamp(0.3 * light))) }
            } else {
                canvas.with(transform: .rotation(-0.62, around: polar(r * 0.52, -2.3)), blur: r * 0.07) { canvas in
                    let at = polar(r * 0.52, -2.3)
                    canvas.fill(VectorPath { $0.addEllipse(in: CGRect(x: Double(at.x) - r * 0.25, y: Double(at.y) - r * 0.13, width: r * 0.5, height: r * 0.26)) },
                                RGBA.white.opacity(Motion.clamp(0.26 * light)))
                }
            }
            for glint in pose.glints where glint.strength > 0.001 { rimLight(&canvas, at: glint.angle, strength: glint.strength) }
            // Sparks thrown off the surface.
            if pose.sparks > 0.001 {
                for i in 0..<(rich ? 9 : 3) {
                    let life = 1.1 + 0.6 * Motion.hash(i, 11)
                    let turn = frame.time / life + Motion.hash(i, 12)
                    let born = turn.rounded(.down), phase = turn - born
                    let angle = 2 * Double.pi * Motion.hash(i, Int(born) &* 31 &+ 13) + phase * 1.4
                    let dot = r * Motion.mix(0.1, 0.05, fine) * (0.7 + 0.6 * Motion.hash(i, 14))
                    let at = polar(min(r * (0.98 + 0.5 * Motion.easeOut(phase, power: 2)), room - dot), angle)
                    let alpha = pose.sparks * light * Motion.swell(phase)
                    canvas.fill(disc(at, dot), .radial([stop(.white, alpha, 0), stop(hot, 0.6 * alpha, 0.5), stop(tint, 0, 1)], center: at, startRadius: 0, endRadius: dot))
                }
            }
            // Sparks flung off all at once, the way the whirl turns: streaks that shorten as they slow.
            for burst in pose.bursts where burst.strength > 0.001 {
                let count = rich ? 9 : 5, width = rest * Motion.mix(0.14, 0.045, fine)
                let alpha = burst.strength * Motion.smooth(burst.progress / 0.08) * (1 - Motion.smooth((burst.progress - 0.3) / 0.7))
                func place(_ i: Int, _ progress: Double) -> CGPoint {
                    let flight = Motion.easeOut(progress, power: 3)
                    let far = rest * (1.1 + (0.3 + 0.14 * Motion.hash(i, 22)) * flight)
                    return polar(min(far, room - width), 2 * Double.pi * (Double(i) + 0.7 * Motion.hash(i, 21)) / Double(count) + (0.5 + 0.5 * Motion.hash(i, 23)) * flight)
                }
                for i in 0..<count {
                    let from = place(i, max(0, burst.progress - 0.13)), to = place(i, burst.progress)
                    canvas.stroke(VectorPath { $0.move(to: from); $0.addLine(to: to) },
                                  .linear([stop(tint, 0, 0), stop(hot, 0.5 * alpha, 0.6), stop(.white, alpha, 1)], from: from, to: to),
                                  width: width * (0.6 + 0.6 * Motion.hash(i, 24)))
                }
            }
            // Ripples.
            for ring in pose.rings where ring.strength > 0.001 {
                let width = r * 0.1 * (1 - 0.6 * ring.progress)
                let radius = min(r * (1 + 0.55 * Motion.easeOut(ring.progress, power: 2.2)), room - width)
                let alpha = ring.strength * pow(1 - ring.progress, 1.6) * 0.85
                canvas.with(blur: size * 0.01) { canvas in
                    canvas.stroke(disc(c, radius), RGBA.mix(ring.color, .white, 0.35).opacity(Motion.clamp(alpha)), width: width)
                }
            }
        }
        return canvas
    }

    /// A ribbon along `line`, `half[i]` wide on each side of point i, with its outline rounded off.
    private static func ribbon(_ line: [CGPoint], _ half: [Double]) -> VectorPath {
        var left: [CGPoint] = [], right: [CGPoint] = []
        for i in line.indices {
            let before = line[max(i - 1, 0)], after = line[min(i + 1, line.count - 1)]
            var tx = Double(after.x - before.x), ty = Double(after.y - before.y)
            let length = max((tx * tx + ty * ty).squareRoot(), 1e-9)
            tx /= length; ty /= length
            left.append(CGPoint(x: Double(line[i].x) - ty * half[i], y: Double(line[i].y) + tx * half[i]))
            right.append(CGPoint(x: Double(line[i].x) + ty * half[i], y: Double(line[i].y) - tx * half[i]))
        }
        let outline = left + right.reversed()
        func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        var path = VectorPath()
        path.move(to: middle(outline[outline.count - 1], outline[0]))
        for i in outline.indices { path.addQuadCurve(to: middle(outline[i], outline[(i + 1) % outline.count]), control: outline[i]) }
        path.closeSubpath()
        return path
    }
}
