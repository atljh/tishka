import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Whirl: a ball of energy with streams racing round it.
///
/// The streams turn on the frame's own clock, always: a mood only decides how much of them shows.
/// So nothing ever jumps when moods change, and when their weight is zero the picture is still.
enum WhirlForm {
    static let own = RGBA(hex: 0x4DB8FF)
    static let iconGradient: (top: RGBA, bottom: RGBA) = (RGBA(hex: 0x15234E), RGBA(hex: 0x05070F))
    /// How long one mood takes to give way to the next.
    static let blendTime = 0.45

    // MARK: Pose

    struct Ring { var progress: Double; var strength: Double; var color: RGBA }

    /// What the ball is doing, as numbers that mix.
    struct Pose {
        var radius = 1.0, light = 1.0, core = 1.0
        var tint = RGBA.white
        /// How much of the slow streams, the fast streams and the sparks shows.
        var slow = 0.0, fast = 0.0, sparks = 0.0
        var shake = 0.0
        var rings: [Ring] = []

        static func mix(_ parts: [(pose: Pose, weight: Double)]) -> Pose {
            var out = Pose(radius: 0, light: 0, core: 0, tint: .clear)
            for (p, w) in parts {
                out.radius += p.radius * w; out.light += p.light * w; out.core += p.core * w
                out.tint = RGBA(out.tint.r + p.tint.r * w, out.tint.g + p.tint.g * w, out.tint.b + p.tint.b * w, 1)
                out.slow += p.slow * w; out.fast += p.fast * w; out.sparks += p.sparks * w; out.shake += p.shake * w
                out.rings += p.rings.map { Ring(progress: $0.progress, strength: $0.strength * w, color: $0.color) }
            }
            return out
        }
    }

    /// When he needs you he calls in bursts: two ripples, then a patient pause. After a minute, only now and then.
    /// - Returns: seconds into the burst while one runs, and seconds until the next one starts (0 while one runs).
    static func call(_ age: Double) -> (local: Double?, next: Double) {
        let cycle = 2.6, length = 1.55
        func rings(_ n: Int) -> Bool { n < 23 || n % 4 == 0 }
        let n = Int((age / cycle).rounded(.down)), local = age - Double(n) * cycle
        if rings(n), local < length { return (local, 0) }
        var next = n + 1
        while !rings(next) { next += 1 }
        return (nil, Double(next) * cycle - age)
    }

    static func pose(_ span: MoodSpan, _ frame: MascotFrame) -> Pose {
        let t = frame.time, age = max(0, t - span.start), quiet = max(0, t - span.stirred)
        let base = frame.look.accent ?? own
        let still = frame.reducedMotion, lively = frame.lively && !still
        var p = Pose(tint: base)
        switch span.mood {
        case .idle:
            let breath = still ? 0 : Motion.window(t, period: 12, length: 2.2).progress.map(Motion.swell) ?? 0
            p.radius = 0.92 + 0.05 * breath; p.light = 0.78 + 0.14 * breath; p.core = 0.9 + 0.08 * breath
            p.slow = lively ? 0.55 : 0
        case .listening:
            let awake = still ? 0 : 1 - Motion.smoother((quiet - 5) / 2)
            p.radius = 1.05; p.light = 0.96; p.core = 1.15 + 0.07 * awake * sin(t * 2.4)
            p.tint = RGBA.mix(base, .white, 0.22)
            p.slow = max(awake, lively ? 0.6 : 0)
        case .working:
            let act = still ? 0 : 1 - Motion.smoother((quiet - 17) / 3)
            p.radius = 1 + 0.025 * act * Motion.noise(t * 1.7, seed: 1)
            p.light = 0.9 + 0.1 * act + 0.06 * act * Motion.noise(t * 3.1, seed: 2)
            p.core = 1 + 0.12 * act * Motion.noise(t * 4.3, seed: 3)
            p.fast = act; p.sparks = 0.9 * act
            p.slow = lively ? 0.6 * (1 - act) : 0
        case .needsYou:
            let amber = RGBA.mix(base, MoodColor.needsYou, 0.9)
            p.tint = amber; p.light = 1.1; p.core = 1.1
            if !still, let local = call(age).local {
                let pulse = max(Motion.swell(local / 0.6), 0.7 * Motion.swell((local - 0.4) / 0.6))
                p.radius = 1 + 0.07 * pulse; p.light = 1.1 + 0.2 * pulse; p.core = 1.1 + 0.3 * pulse
                for (delay, strength) in [(0.0, 1.0), (0.4, 0.75)] where local >= delay && local < delay + 1.15 {
                    p.rings.append(Ring(progress: (local - delay) / 1.15, strength: strength, color: amber))
                }
            }
        case .done:
            let green = RGBA.mix(base, MoodColor.done, 0.88)
            p.tint = green; p.radius = 0.96; p.light = 0.92
            if !still {
                let bloom = Motion.easeOut(age / 0.18) * (1 - Motion.smoother((age - 0.18) / 1.4))
                let flash = Motion.easeOut(age / 0.08) * (1 - Motion.smoother((age - 0.08) / 0.7))
                p.radius = 0.96 + 0.2 * bloom; p.light = 0.92 + 0.55 * flash; p.core = 1 + 0.6 * flash
                p.fast = 1 - Motion.smoother((age - 0.15) / 1.2)
                p.sparks = Motion.swell(age / 1.8)
                for (delay, life, strength) in [(0.04, 1.0, 1.0), (0.32, 1.1, 0.55)] where age >= delay && age < delay + life {
                    p.rings.append(Ring(progress: (age - delay) / life, strength: strength, color: green))
                }
            }
        case .failed:
            p.tint = RGBA.mix(base, MoodColor.failed, 0.92); p.radius = 0.8; p.light = 0.55; p.core = 0.6
            if !still {
                let fall = Motion.smoother(age / 1.3)
                let flare = Motion.easeOut(age / 0.07) * (1 - Motion.smoother((age - 0.07) / 0.9))
                let unsteady = 1 - Motion.smoother((age - 0.9) / 0.8)
                p.radius = 1 - 0.2 * fall
                p.light = Motion.mix(1, 0.55, fall) + 0.5 * flare + 0.16 * unsteady * Motion.noise(age * 13, seed: 5)
                p.core = Motion.mix(1, 0.6, fall) + 0.3 * flare
                p.shake = unsteady * sin(age * 2 * .pi * 8) * exp(-age * 2.6)
            }
        case .sleep:
            let breath = still ? 0 : Motion.window(t, period: 13, length: 3).progress.map(Motion.swell) ?? 0
            p.tint = RGBA.mix(base, RGBA(0.42, 0.48, 0.86), 0.5)
            p.radius = 0.62 + 0.04 * breath; p.light = 0.34 + 0.1 * breath; p.core = 0.55
        case .dance:
            p.light = 0.95
            if !still {
                let joy = Motion.smooth(age / 0.3) * (1 - Motion.smoother((age - 6.9) / 0.8))
                let beat = (age / 0.5).truncatingRemainder(dividingBy: 1) * 0.5
                let kick = Motion.smooth(beat / 0.05) * exp(-beat * 7) * (1 - Motion.smooth((beat - 0.4) / 0.1))
                p.radius = 1 + 0.1 * joy * kick; p.light = 0.95 + 0.2 * joy * kick; p.core = 1 + 0.2 * joy * kick
                p.tint = RGBA.mix(base, RGBA(hex: 0xFF6BA8), joy * (0.5 - 0.5 * cos(age * .pi)))
                p.fast = joy; p.sparks = 0.8 * joy
            }
        }
        if frame.speaking, !still {
            let voice = 0.5 + 0.5 * Motion.noise(t * 7, seed: 9)
            p.core += 0.25 * voice; p.light += 0.08 * voice
        }
        return p
    }

    static func stillFor(_ frame: MascotFrame) -> TimeInterval {
        let age = frame.time - frame.moodStart, quiet = frame.time - frame.stirred
        if age < blendTime { return 0 }
        if frame.reducedMotion { return .infinity }
        if frame.lively || frame.speaking { return 0 }
        func until(_ end: Double, _ value: Double) -> TimeInterval { value < end ? 0 : .infinity }
        switch frame.mood {
        case .idle: return Motion.window(frame.time, period: 12, length: 2.2).next
        case .listening: return until(7, quiet)
        case .working: return until(20, quiet)
        case .needsYou: return call(age).next
        case .done: return until(1.85, age)
        case .failed: return until(1.7, age)
        case .sleep: return Motion.window(frame.time, period: 13, length: 3).next
        case .dance: return until(7.7, age)
        }
    }

    // MARK: Drawing

    /// The great circles the streams run on, seen at a tilt: how far each is tipped, which way it leans,
    /// how fast it turns (a negative speed runs the other way) and where it starts.
    private static let orbits: [(tilt: Double, lean: Double, speed: Double, phase: Double)] = [
        (1.13, 0.35, 1, 0), (1.26, 2.44, -1.13, 2.1), (1.01, 4.62, 0.87, 4.2), (1.40, 1.40, 1.21, 1.0), (0.87, 3.49, -0.93, 3.3), (1.20, 5.60, 1.07, 5.2),
    ]

    static func draw(_ frame: MascotFrame, style: MascotStyle, size: Double) -> VectorCanvas {
        var canvas = VectorCanvas()
        guard size > 1 else { return canvas }
        let pose = Pose.mix(frame.blend(over: blendTime).map { (Self.pose($0.span, frame), $0.weight) })
        let rich = style == .full && size >= 48
        let rest = size * 0.32, r = rest * pose.radius
        let c = CGPoint(x: size / 2 + pose.shake * rest * 0.09, y: size / 2)
        let cx = Double(c.x), cy = Double(c.y)
        let tint = pose.tint, light = pose.light, glow = min(light, 1.2)
        // One colour gives three: a paler, warmer heart and a deeper, cooler edge.
        // (Yellows and oranges deepen towards red, everything else towards violet: never towards green.)
        let warm = tint.r >= tint.b && tint.g >= tint.b && tint.r > tint.b + 0.15
        let hot = RGBA.mix(tint.shifted(hue: warm ? 8 : -14), .white, 0.62)
        let edge = tint.shifted(hue: warm ? -24 : 26, saturation: 1.1, brightness: warm ? 0.7 : 0.55)
        let spin = pose.slow + pose.fast
        func stop(_ color: RGBA, _ alpha: Double, _ at: Double) -> GradientStop {
            GradientStop(RGBA(color.r, color.g, color.b, Motion.clamp(alpha)), at: at)
        }
        func disc(_ center: CGPoint, _ radius: Double) -> VectorPath { VectorPath { $0.addCircle(center: center, radius: radius) } }
        func polar(_ radius: Double, _ angle: Double) -> CGPoint { CGPoint(x: cx + radius * cos(angle), y: cy + radius * sin(angle)) }

        canvas.with(blend: .plusLighter) { canvas in
            // The glow he throws on the dark around him.
            let halo = min(r * 1.36, size * 0.49)
            canvas.fill(disc(c, halo), .radial([stop(tint, 0.42 * light, 0), stop(tint, 0.22 * light, 0.55), stop(edge, 0.1 * light, 0.8), stop(edge, 0, 1)],
                                              center: c, startRadius: 0, endRadius: halo))
            // The ball: white-hot inside, his colour around it, a deeper one at the edge, and an edge you can see.
            canvas.fill(disc(c, r), .radial([stop(.white, 0.7 * light, 0), stop(hot, 0.8 * light, 0.2), stop(tint, 0.9 * light, 0.52),
                                             stop(edge, 0.95 * light, 0.88), stop(edge, 0.7 * light, 0.965), stop(edge, 0, 1)],
                                            center: c, startRadius: 0, endRadius: r))
            // The tracks the streams run on: faint, and only where there is room to see them.
            if rich {
                for orbit in orbits {
                    let a = r * 0.9, b = a * abs(cos(orbit.tilt))
                    canvas.with(transform: .rotation(orbit.lean, around: c)) { canvas in
                        canvas.stroke(VectorPath { $0.addEllipse(in: CGRect(x: cx - a, y: cy - b, width: a * 2, height: b * 2)) },
                                      hot.opacity(Motion.clamp((0.05 + 0.07 * min(spin, 1)) * glow)), width: max(r * 0.016, 0.5))
                    }
                }
            }
            // The whirl inside: arms winding out of the core.
            for (weight, turn, arms) in [(pose.slow, 1.1, 2), (pose.fast, 4.6, rich ? 3 : 2)] where weight > 0.001 {
                canvas.with(blur: r * (rich ? 0.05 : 0.07)) { canvas in
                    for arm in 0..<arms {
                        let start = frame.time * turn + Double(arm) * 2 * .pi / Double(arms)
                        var line: [CGPoint] = [], half: [Double] = []
                        let steps = rich ? 18 : 11
                        for j in 0...steps {
                            let u = Double(j) / Double(steps)
                            line.append(polar(r * (0.1 + 0.68 * pow(u, 0.9)), start - 2.9 * u))
                            half.append(r * (rich ? 0.085 : 0.11) * (0.35 + 0.65 * sin(.pi * pow(u, 0.7))) * (1 - Motion.smooth((u - 0.8) / 0.2)))
                        }
                        let alpha = weight * glow
                        canvas.fill(ribbon(line, half), .radial([stop(.white, 0.75 * alpha, 0.12), stop(hot, 0.5 * alpha, 0.5), stop(tint, 0, 1)],
                                                              center: c, startRadius: 0, endRadius: r * 0.82))
                    }
                }
            }
            // Streams racing round the ball, brighter on the near side.
            for (weight, turn, reach, width, count) in [(pose.slow, 1.5, 1.5, rich ? 0.05 : 0.085, rich ? 3 : 2),
                                                        (pose.fast, 6.2, 2.3, rich ? 0.055 : 0.095, rich ? 6 : 3)] where weight > 0.001 {
                canvas.with(blur: size * (rich ? 0.007 : 0.012)) { canvas in
                    for orbit in orbits.prefix(count) {
                        let head = frame.time * turn * orbit.speed + orbit.phase
                        let a = r * 0.9, b = a * abs(cos(orbit.tilt)), way = orbit.speed < 0 ? -1.0 : 1.0
                        let (cosL, sinL) = (cos(orbit.lean), sin(orbit.lean))
                        var line: [CGPoint] = [], half: [Double] = []
                        let steps = rich ? 18 : 11
                        for j in 0...steps {
                            let u = Double(j) / Double(steps), angle = head - way * reach * (1 - u)
                            let x = a * cos(angle), y = b * sin(angle)
                            line.append(CGPoint(x: cx + x * cosL - y * sinL, y: cy + x * sinL + y * cosL))
                            half.append(r * width * pow(u, 0.8) * (1 - Motion.smooth((u - 0.9) / 0.1) * 0.75))
                        }
                        let alpha = weight * (0.62 + 0.38 * sin(head)) * glow
                        canvas.fill(ribbon(line, half), .linear([stop(tint, 0, 0), stop(hot, 0.45 * alpha, 0.5), stop(.white, alpha, 1)],
                                                              from: line[0], to: line[steps]))
                    }
                }
            }
            // The core.
            let core = r * 0.4 * pose.core
            canvas.fill(disc(c, core), .radial([stop(.white, light, 0), stop(.white, 0.6 * light, 0.38), stop(hot, 0.22 * light, 0.72), stop(hot, 0, 1)],
                                              center: c, startRadius: 0, endRadius: core))
            // Light catching the rim, strongest at the upper left, and a soft glint under it.
            let rim = RGBA.mix(tint, .white, 0.55)
            canvas.stroke(disc(c, r * 0.972), .angular([stop(rim, 0.7 * glow, 0), stop(rim, 0.16 * glow, 0.3), stop(rim, 0.1 * glow, 0.5),
                                                        stop(rim, 0.16 * glow, 0.7), stop(rim, 0.7 * glow, 1)], center: c, angle: -2.36),
                          width: max(r * 0.05, rich ? 0.8 : 0.6))
            canvas.with(transform: .rotation(-0.62, around: polar(r * 0.52, -2.3)), blur: r * 0.07) { canvas in
                let at = polar(r * 0.52, -2.3)
                canvas.fill(VectorPath { $0.addEllipse(in: CGRect(x: Double(at.x) - r * 0.25, y: Double(at.y) - r * 0.13, width: r * 0.5, height: r * 0.26)) },
                            RGBA.white.opacity(Motion.clamp(0.26 * glow)))
            }
            // Sparks thrown off the surface.
            if pose.sparks > 0.001 {
                for i in 0..<(rich ? 10 : 5) {
                    let life = 1.1 + 0.6 * Motion.hash(i, 11)
                    let turn = frame.time / life + Motion.hash(i, 12)
                    let born = turn.rounded(.down), phase = turn - born
                    let angle = 2 * Double.pi * Motion.hash(i, Int(born) &* 31 &+ 13) + phase * 1.4
                    let dot = r * (rich ? 0.055 : 0.09) * (0.7 + 0.6 * Motion.hash(i, 14))
                    let far = min(r * (0.98 + 0.5 * Motion.easeOut(phase, power: 2)), size * 0.485 - dot)
                    let at = polar(far, angle)
                    let alpha = pose.sparks * glow * Motion.swell(phase)
                    canvas.fill(disc(at, dot), .radial([stop(.white, alpha, 0), stop(hot, 0.6 * alpha, 0.5), stop(tint, 0, 1)], center: at, startRadius: 0, endRadius: dot))
                }
            }
            // Ripples.
            for ring in pose.rings where ring.strength > 0.001 {
                let width = r * 0.1 * (1 - 0.6 * ring.progress)
                let radius = min(r * (1 + 0.55 * Motion.easeOut(ring.progress, power: 2.2)), size * 0.485 - width)
                let alpha = ring.strength * pow(1 - ring.progress, 1.6) * 0.85
                canvas.with(blur: size * 0.01) { canvas in
                    canvas.stroke(disc(c, radius), RGBA.mix(ring.color, .white, 0.35).opacity(Motion.clamp(alpha)), width: width)
                }
            }
        }
        return canvas
    }

    /// A ribbon along `line`, `half[i]` wide on each side of point i.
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
        var path = VectorPath()
        path.addLines(left + right.reversed())
        path.closeSubpath()
        return path
    }

    static func icon(size: Double, accent: RGBA?) -> VectorCanvas {
        draw(MascotFrame(time: 2.35, mood: .working, moodStart: -30, stirred: 2, look: MascotLook(form: .whirl, accent: accent)), style: .full, size: size)
    }
}
