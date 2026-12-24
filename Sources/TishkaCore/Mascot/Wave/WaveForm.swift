import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Wave: ribbons of light flowing like a voice.
///
/// Every wave runs on the frame's own clock, always: a mood only decides how tall each kind of wave stands.
/// So nothing ever jumps when moods change, and when the moving kinds stand at zero the picture is still.
enum WaveForm {
    static let own = RGBA(hex: 0x5AD8D0)
    static let iconGradient: (top: RGBA, bottom: RGBA) = (RGBA(hex: 0x143D4A), RGBA(hex: 0x06141A))
    /// How long one mood takes to give way to the next.
    static let blendTime = 0.45

    // MARK: Pose

    /// A soft rise passing along the ribbons: a breath.
    struct Swell { var at: Double; var height: Double }
    /// An echo of the ribbons leaving them: the same waves, standing taller and fading.
    struct Echo { var progress: Double; var strength: Double }

    /// What the ribbons are doing, as numbers that mix.
    struct Pose {
        /// How tall each kind of wave stands: the braid he rests in, the slow and the fast travelling waves,
        /// and the voice.
        var stand = 0.0, slow = 0.0, fast = 0.0, voice = 0.0
        /// How far the ribbons run from the middle, how bright they are, and the glow around them.
        var reach = 1.0, light = 1.0, aura = 0.8
        /// One colour for each ribbon.
        var hues: [RGBA]
        var swells: [Swell] = []
        var echoes: [Echo] = []

        static func mix(_ parts: [(pose: Pose, weight: Double)]) -> Pose {
            var out = Pose(reach: 0, light: 0, aura: 0, hues: Array(repeating: .clear, count: lanes.count))
            for (p, w) in parts {
                out.stand += p.stand * w; out.slow += p.slow * w; out.fast += p.fast * w; out.voice += p.voice * w
                out.reach += p.reach * w; out.light += p.light * w; out.aura += p.aura * w
                for i in out.hues.indices {
                    out.hues[i] = RGBA(out.hues[i].r + p.hues[i].r * w, out.hues[i].g + p.hues[i].g * w, out.hues[i].b + p.hues[i].b * w, 1)
                }
                out.swells += p.swells.map { Swell(at: $0.at, height: $0.height * w) }
                out.echoes += p.echoes.map { Echo(progress: $0.progress, strength: $0.strength * w) }
            }
            return out
        }
    }

    /// What tells one ribbon from the next: its hue beside the tint (for cool and for warm tints); the wave it
    /// stands in when the braid is still; the waves that travel along it; and how it answers a passing swell.
    private struct Lane {
        var cool: Double, warm: Double
        var stand: (waves: Double, turn: Double, gain: Double)
        var flow: (waves: Double, speed: Double, phase: Double)
        var lift: Double
    }

    private static let lanes = [
        Lane(cool: -28, warm: -24, stand: (1.1, 0.5, 1), flow: (1, 1, 0), lift: 1),
        Lane(cool: 6, warm: 2, stand: (1, 2.45, 0.9), flow: (1.22, 1.13, 2.2), lift: -0.6),
        Lane(cool: 36, warm: 12, stand: (1.22, 4.5, 0.8), flow: (0.84, 0.89, 4.3), lift: 0.4),
        Lane(cool: 62, warm: -40, stand: (0.9, 3.5, 0.6), flow: (1.45, 1.21, 5.6), lift: -0.25),
    ]

    /// The ribbons' colours: neighbours of `tint`. Yellows and oranges find theirs towards red, never towards green.
    static func hues(_ tint: RGBA, turn: Double = 0, spread: Double = 1) -> [RGBA] {
        let warm = tint.r >= tint.b && tint.g >= tint.b && tint.r > tint.b + 0.15
        return lanes.map { tint.shifted(hue: turn + (warm ? $0.warm : $0.cool) * spread, saturation: 1.2) }
    }

    /// When he needs you he calls in bursts: two swells, then a patient pause. After a minute, only now and then.
    /// - Returns: seconds into the burst while one runs, and seconds until the next one starts (0 while one runs).
    static func call(_ age: Double) -> (local: Double?, next: Double) {
        let cycle = 2.6, length = 1.55
        func calls(_ n: Int) -> Bool { n < 23 || n % 4 == 0 }
        let n = Int((age / cycle).rounded(.down)), local = age - Double(n) * cycle
        if calls(n), local < length { return (local, 0) }
        var next = n + 1
        while !calls(next) { next += 1 }
        return (nil, Double(next) * cycle - age)
    }

    static func pose(_ span: MoodSpan, _ frame: MascotFrame) -> Pose {
        let t = frame.time, age = max(0, t - span.start), quiet = max(0, t - span.stirred)
        let base = frame.look.accent ?? own
        let still = frame.reducedMotion, lively = frame.lively && !still
        var p = Pose(hues: hues(base))
        switch span.mood {
        case .idle:
            p.stand = 0.3; p.reach = 0.92; p.light = 0.8
            if !still, let breath = Motion.window(t, period: 12, length: 2.4).progress {
                let rise = Motion.swell(breath)
                p.swells = [Swell(at: Motion.mix(-0.8, 0.8, Motion.smooth(breath)), height: 0.5 * rise)]
                p.light += 0.12 * rise; p.aura += 0.2 * rise
            }
            p.slow = lively ? 0.2 : 0
        case .listening:
            let awake = still ? 0 : 1 - Motion.smoother((quiet - 5) / 2)
            p.hues = hues(RGBA.mix(base, .white, 0.15))
            p.stand = 0.5; p.voice = 0.5 * awake; p.light = 1; p.aura = 0.95
            p.slow = lively ? 0.2 * (1 - awake) : 0
        case .working:
            let act = still ? 0 : 1 - Motion.smoother((quiet - 17) / 3)
            p.stand = 0.45 * (1 - act); p.fast = act * (0.9 + 0.1 * Motion.noise(t * 1.3, seed: 1))
            p.reach = 0.97; p.light = 0.88 + 0.1 * act; p.aura = 0.8 + 0.1 * act
            p.slow = lively ? 0.25 * (1 - act) : 0
        case .needsYou:
            p.hues = hues(RGBA.mix(base, MoodColor.needsYou, 0.9)); p.stand = 0.62; p.light = 1.1; p.aura = 1.1
            if !still, let local = call(age).local {
                let pulse = max(Motion.swell(local / 0.6), 0.7 * Motion.swell((local - 0.4) / 0.6))
                p.stand += 0.7 * pulse; p.light += 0.25 * pulse; p.aura += 0.6 * pulse
                for (delay, strength) in [(0.1, 1.0), (0.5, 0.75)] where local >= delay && local < delay + 1.0 {
                    p.echoes.append(Echo(progress: (local - delay) / 1.0, strength: strength))
                }
            }
        case .done:
            p.hues = hues(RGBA.mix(base, MoodColor.done, 0.88)); p.stand = 0.3; p.reach = 0.92; p.light = 0.9
            if !still {
                // The ribbons draw together into one short line; it lets go, runs out to its full length and
                // blooms; then the braid opens again, a little too far at first, as a spring would.
                let release = Motion.easeOut((age - 0.42) / 0.3)
                let flash = Motion.easeOut((age - 0.38) / 0.12) * (1 - Motion.smoother((age - 0.5) / 0.9))
                p.stand = 0.3 * Motion.mix(Motion.spring(age - 0.62, frequency: 1.5, damping: 0.45), 1, Motion.smoother((age - 1.2) / 0.6))
                p.reach = Motion.mix(Motion.mix(0.55, 1, release), 0.92, Motion.smoother((age - 0.72) / 1))
                p.light = 0.9 + 0.5 * flash; p.aura = 0.8 + 0.9 * flash
            }
        case .failed:
            p.hues = hues(RGBA.mix(base, MoodColor.failed, 0.92)); p.stand = 0.2; p.reach = 0.72; p.light = 0.5; p.aura = 0.5
            if !still {
                let fall = Motion.smoother(age / 1.3)
                let flare = Motion.easeOut(age / 0.1) * (1 - Motion.smoother((age - 0.1) / 0.8))
                // The falter: the braid loses its hold, catches itself, loses it again, each time weaker.
                let falter = exp(-age * 2.6) * cos(2 * .pi * 2.4 * age) * (1 - Motion.smoother((age - 0.9) / 0.7))
                p.stand = 0.2 * fall + 0.6 * falter
                p.reach = Motion.mix(1, 0.72, fall)
                p.light = Motion.mix(1, 0.5, fall) + 0.5 * flare; p.aura = Motion.mix(0.9, 0.5, fall) + 0.5 * flare
                let blip = (age - 1.3) / 0.75, last = Motion.swell(blip)
                if last > 0 {
                    p.swells = [Swell(at: Motion.mix(-0.45, 0.35, Motion.smooth(blip)), height: 0.4 * last)]
                    p.light += 0.12 * last
                }
            }
        case .sleep:
            p.hues = hues(RGBA.mix(base, RGBA(0.42, 0.48, 0.86), 0.5)); p.stand = 0.14; p.reach = 0.62; p.light = 0.34; p.aura = 0.45
            if !still, let breath = Motion.window(t, period: 13, length: 3).progress {
                let rise = Motion.swell(breath)
                p.swells = [Swell(at: Motion.mix(-0.6, 0.6, Motion.smooth(breath)), height: 0.3 * rise)]
                p.light += 0.08 * rise
            }
            p.slow = lively ? 0.06 : 0
        case .dance:
            p.stand = 0.3; p.light = 0.95; p.aura = 0.9
            if !still {
                let joy = Motion.smooth(age / 0.3) * (1 - Motion.smoother((age - 6.9) / 0.8))
                let count = (age / 0.5).rounded(.down), beat = age - count * 0.5
                let kick = Motion.smooth(beat / 0.07) * exp(-beat * 6) * (1 - Motion.smooth((beat - 0.4) / 0.1))
                p.stand = 0.3 * (1 - joy) + 1.1 * joy * kick * (count.truncatingRemainder(dividingBy: 2) == 0 ? 1 : -1)
                p.fast = 0.35 * joy; p.light = 0.95 + 0.2 * joy * kick; p.aura = 0.9 + 0.3 * joy * kick
                let turned = hues(base, turn: 80 * sin(t * 1.9), spread: 1.8)
                for i in p.hues.indices { p.hues[i] = RGBA.mix(p.hues[i], turned[i], joy) }
            }
        }
        if frame.speaking, !still {
            p.voice += 0.5; p.light += 0.06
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
        case .idle: return Motion.window(frame.time, period: 12, length: 2.4).next
        case .listening: return until(7, quiet)
        case .working: return until(20, quiet)
        case .needsYou: return call(age).next
        case .done: return until(1.85, age)
        case .failed: return until(2.05, age)
        case .sleep: return Motion.window(frame.time, period: 13, length: 3).next
        case .dance: return until(7.7, age)
        }
    }

    // MARK: Drawing

    static func draw(_ frame: MascotFrame, style: MascotStyle, size: Double) -> VectorCanvas {
        var canvas = VectorCanvas()
        guard size > 1 else { return canvas }
        let pose = Pose.mix(frame.blend(over: blendTime).map { (Self.pose($0.span, frame), $0.weight) })
        let rich = style == .full && size >= 48
        let t = frame.time, cx = size / 2, cy = size / 2, c = CGPoint(x: cx, y: cy)
        let count = rich ? 4 : 3, steps = rich ? 32 : 20
        let reach = size * 0.455 * pose.reach, lift = size * 0.4
        let fade = min(reach, size * 0.49)
        let glow = min(pose.light, 1.25)
        func stop(_ color: RGBA, _ alpha: Double, _ at: Double) -> GradientStop {
            GradientStop(RGBA(color.r, color.g, color.b, Motion.clamp(alpha)), at: at)
        }

        // Where each ribbon runs: every kind of wave added up, inside an envelope that brings both ends to rest.
        var xs: [Double] = [], envelope: [Double] = [], taper: [Double] = []
        for j in 0...steps {
            let x = -1 + 2 * Double(j) / Double(steps), fall = max(0, 1 - x * x)
            xs.append(x); envelope.append(pow(fall, 0.62)); taper.append(pow(fall, 0.6))
        }
        var lines: [[CGPoint]] = []
        for (i, lane) in lanes.prefix(count).enumerated() {
            let voice = pose.voice == 0 ? 0 : pose.voice * (0.6 * Motion.noise(t * 2.6, seed: 20 + i) + 0.4 * Motion.noise(t * 5.3, seed: 30 + i))
            let stand = (pose.stand + voice) * lane.stand.gain, flow = lane.flow
            let slow = flow.phase - 1.35 * flow.speed * t, fast = flow.phase - 5.2 * flow.speed * t, ripple = 1.7 * flow.phase - 8.3 * flow.speed * t
            lines.append(xs.indices.map { j in
                let x = xs[j]
                var w = stand * sin(.pi * lane.stand.waves * x + lane.stand.turn)
                if pose.slow != 0 { w += pose.slow * sin(.pi * 0.9 * flow.waves * x + slow) }
                if pose.fast != 0 { w += pose.fast * (sin(.pi * flow.waves * x + fast) + (rich ? 0.25 : 0.1) * sin(.pi * 2.1 * flow.waves * x + ripple)) }
                for swell in pose.swells {
                    let d = (x - swell.at) / 0.36
                    w += swell.height * lane.lift * exp(-d * d)
                }
                return CGPoint(x: cx + reach * x, y: cy - lift * envelope[j] * tanh(w))
            })
        }

        canvas.with(blend: .plusLighter) { canvas in
            // The glow he throws on the dark around him: what makes the whole sit in a circle.
            let tint = pose.hues[1], deep = tint.shifted(hue: 0, saturation: 1.15, brightness: 0.7)
            let halo = size * 0.5 * (0.45 + 0.55 * pose.reach), air = pose.aura * glow
            canvas.fill(VectorPath { $0.addCircle(center: c, radius: halo) },
                        .radial([stop(tint, 0.62 * air, 0), stop(tint, 0.36 * air, 0.4), stop(deep, 0.12 * air, 0.75), stop(deep, 0, 1)],
                                center: c, startRadius: 0, endRadius: halo))
            // Silk between neighbouring ribbons, and at a size where they can be seen, its threads.
            for i in 0..<(count - 1) {
                let color = RGBA.mix(pose.hues[i], pose.hues[i + 1], 0.5), dark = color.shifted(hue: 0, saturation: 1.15, brightness: 0.7)
                var veil = VectorPath()
                veil.move(to: lines[i][0])
                curve(&veil, lines[i]); curve(&veil, lines[i + 1].reversed())
                veil.closeSubpath()
                let silk = (rich ? 0.2 : 0.5) * glow
                canvas.fill(veil, .radial([stop(color, silk, 0), stop(color, 0.8 * silk, 0.6), stop(dark, 0.4 * silk, 0.9), stop(dark, 0, 1)],
                                          center: c, startRadius: 0, endRadius: fade))
                if rich {
                    var strands = VectorPath()
                    for k in [0.25, 0.5, 0.75] {
                        let between = lines[i].indices.map { j in
                            CGPoint(x: Double(lines[i][j].x), y: Motion.mix(Double(lines[i][j].y), Double(lines[i + 1][j].y), k))
                        }
                        strands.move(to: between[0])
                        curve(&strands, between)
                    }
                    canvas.stroke(strands, .radial([stop(RGBA.mix(color, .white, 0.3), 0.34 * glow, 0), stop(color, 0.3 * glow, 0.6), stop(dark, 0.12 * glow, 0.9), stop(dark, 0, 1)],
                                                   center: c, startRadius: 0, endRadius: fade), width: max(size * 0.0045, 0.5))
                }
            }
            // The ribbons, the nearest first: a soft light around each and a pale thread inside it.
            let body = size * (rich ? 0.012 : 0.055), nib = rich ? 0.6 : 0
            for i in 0..<count {
                let color = pose.hues[i], dark = color.shifted(hue: 0, saturation: 1.15, brightness: 0.7)
                let near = (rich ? [1, 0.82, 0.66, 0.55] : [1, 0.9, 0.8])[i], shine = glow * (rich ? [1, 0.9, 0.78, 0.7] : [1, 0.95, 0.9])[i]
                canvas.with(blur: size * (rich ? 0.022 : 0.03)) { canvas in
                    canvas.fill(ribbon(lines[i], taper.map { $0 * body * near * (rich ? 4 : 2.1) }, nib: 0),
                                .radial([stop(color, 0.4 * shine, 0), stop(color, 0.34 * shine, 0.5), stop(dark, 0.18 * shine, 0.85), stop(dark, 0, 1)],
                                        center: c, startRadius: 0, endRadius: fade))
                }
                canvas.fill(ribbon(lines[i], taper.map { $0 * body * near }, nib: nib),
                            .radial([stop(RGBA.mix(color, .white, 0.45), 0.9 * shine, 0), stop(RGBA.mix(color, .white, 0.25), 0.9 * shine, 0.45),
                                     stop(color, 0.8 * shine, 0.78), stop(dark, 0.4 * shine, 0.93), stop(dark, 0, 1)],
                                    center: c, startRadius: 0, endRadius: fade))
            }
            // Echoes leaving the ribbons.
            for echo in pose.echoes where echo.strength > 0.001 {
                let grow = 1 + 0.8 * Motion.easeOut(echo.progress, power: 2.2), limit = size * 0.43
                let alpha = echo.strength * pow(1 - echo.progress, 1.6) * 0.6 * glow
                for i in 0..<2 {
                    let far = lines[i].map { CGPoint(x: Double($0.x), y: cy + limit * tanh((Double($0.y) - cy) * grow / limit)) }
                    var path = VectorPath()
                    path.move(to: far[0])
                    curve(&path, far)
                    canvas.with(blur: size * 0.008) { canvas in
                        canvas.stroke(path, .radial([stop(RGBA.mix(pose.hues[i], .white, 0.3), alpha, 0), stop(pose.hues[i], alpha, 0.7), stop(pose.hues[i], 0, 1)],
                                                    center: c, startRadius: 0, endRadius: fade),
                                      width: size * (rich ? 0.014 : 0.035))
                    }
                }
            }
        }
        return canvas
    }

    /// A smooth curve through `points` from the path's current point, which is the first of them.
    private static func curve(_ path: inout VectorPath, _ points: [CGPoint]) {
        let last = points.count - 1
        for i in 1...last {
            let a = points[max(i - 2, 0)], b = points[i - 1], c = points[i], d = points[min(i + 1, last)]
            path.addCurve(to: c, control1: CGPoint(x: Double(b.x) + Double(c.x - a.x) / 6, y: Double(b.y) + Double(c.y - a.y) / 6),
                          control2: CGPoint(x: Double(c.x) - Double(d.x - b.x) / 6, y: Double(c.y) - Double(d.y - b.y) / 6))
        }
    }

    /// A ribbon along `line`, `half[i]` wide on each side of point i, with smooth edges. A `nib` above zero
    /// draws it as a flat pen would: full where the line runs level, finer where it climbs.
    private static func ribbon(_ line: [CGPoint], _ half: [Double], nib: Double) -> VectorPath {
        var left: [CGPoint] = [], right: [CGPoint] = []
        for i in line.indices {
            let before = line[max(i - 1, 0)], after = line[min(i + 1, line.count - 1)]
            var tx = Double(after.x - before.x), ty = Double(after.y - before.y)
            let length = max((tx * tx + ty * ty).squareRoot(), 1e-9)
            tx /= length; ty /= length
            let h = half[i] * (1 - nib + nib * abs(tx))
            left.append(CGPoint(x: Double(line[i].x) - ty * h, y: Double(line[i].y) + tx * h))
            right.append(CGPoint(x: Double(line[i].x) + ty * h, y: Double(line[i].y) - tx * h))
        }
        var path = VectorPath()
        path.move(to: left[0])
        curve(&path, left)
        path.addLine(to: right[right.count - 1])
        curve(&path, right.reversed())
        path.closeSubpath()
        return path
    }

    static func icon(size: Double, accent: RGBA?) -> VectorCanvas {
        draw(MascotFrame(time: 2.35, mood: .working, moodStart: -30, stirred: 2, look: MascotLook(form: .wave, accent: accent)), style: .full, size: size)
    }
}
