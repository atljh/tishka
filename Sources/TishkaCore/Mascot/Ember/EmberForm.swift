import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Ember: a living flame from the hearth, the one look that remembers Tishka is a house spirit.
///
/// The flame sways and licks on the frame's own clock, always: a mood only decides how much of the slow
/// sway and of the fast flicker shows. So nothing jumps when moods change, and when their weight is zero
/// it stands perfectly still, like a candle in a room with no draught.
enum EmberForm {
    static let own = RGBA(hex: 0xFF6E1C)
    static let iconGradient: (top: RGBA, bottom: RGBA) = (RGBA(hex: 0x5C2A14), RGBA(hex: 0x1E0C06))
    /// How long one mood takes to give way to the next.
    static let blendTime = 0.45

    // MARK: Pose

    /// Something that happens once and passes: a ripple of light, a burst of sparks, a wisp.
    struct Event { var progress: Double; var strength: Double; var color: RGBA }

    /// What the fire is doing, as numbers that mix.
    struct Pose {
        /// The flame's height and half-width in boxes. No height, no flame: only the coal it burns on.
        var height = 0.56, width = 0.135
        var light = 1.0, core = 1.0
        /// How much of the coal shows.
        var coal = 0.0
        var tint = RGBA.white
        /// How much of the slow sway, the fast flicker and the rising sparks shows.
        var slow = 0.0, fast = 0.0, sparks = 0.0
        /// How far the tip bends aside, in widths.
        var lean = 0.0
        var ripples: [Event] = [], bursts: [Event] = [], wisps: [Event] = []

        static func mix(_ parts: [(pose: Pose, weight: Double)]) -> Pose {
            var out = Pose(height: 0, width: 0, light: 0, core: 0, tint: .clear)
            for (p, w) in parts {
                out.height += p.height * w; out.width += p.width * w; out.light += p.light * w; out.core += p.core * w
                out.coal += p.coal * w; out.lean += p.lean * w
                out.tint = RGBA(out.tint.r + p.tint.r * w, out.tint.g + p.tint.g * w, out.tint.b + p.tint.b * w, 1)
                out.slow += p.slow * w; out.fast += p.fast * w; out.sparks += p.sparks * w
                func faded(_ events: [Event]) -> [Event] { events.map { Event(progress: $0.progress, strength: $0.strength * w, color: $0.color) } }
                out.ripples += faded(p.ripples); out.bursts += faded(p.bursts); out.wisps += faded(p.wisps)
            }
            return out
        }
    }

    /// When he needs you he calls in bursts: the flame flares twice, then waits. After a minute, only now and then.
    /// - Returns: seconds into the burst while one runs, and seconds until the next one starts (0 while one runs).
    static func call(_ age: Double) -> (local: Double?, next: Double) {
        let cycle = 2.7, length = 1.65
        func flares(_ n: Int) -> Bool { n < 22 || n % 4 == 0 }
        let n = Int((age / cycle).rounded(.down)), local = age - Double(n) * cycle
        if flares(n), local < length { return (local, 0) }
        var next = n + 1
        while !flares(next) { next += 1 }
        return (nil, Double(next) * cycle - age)
    }

    /// Quickly up over `rise` seconds, easing back over `fall`: exactly nothing before and after.
    private static func flare(_ x: Double, rise: Double, fall: Double) -> Double {
        guard x > 0, x < rise + fall else { return 0 }
        return Motion.smooth(x / rise) * (1 - Motion.smoother((x - rise) / fall))
    }

    static func pose(_ span: MoodSpan, _ frame: MascotFrame) -> Pose {
        let t = frame.time, age = max(0, t - span.start), quiet = max(0, t - span.stirred)
        let base = frame.look.accent ?? own
        let still = frame.reducedMotion, lively = frame.lively && !still
        var p = Pose(tint: base)
        switch span.mood {
        case .idle:
            // The breath is one slow sway: out to one side, through to the other, and home.
            let breath = still ? nil : Motion.window(t, period: 12, length: 2.6).progress
            let swell = breath.map(Motion.swell) ?? 0
            p.lean = 0.55 * swell * sin(2 * .pi * (breath ?? 0))
            p.height = 0.56 + 0.03 * swell; p.light = 0.86 + 0.1 * swell
            p.slow = lively ? 0.55 : 0
        case .listening:
            let awake = still ? 0 : 1 - Motion.smoother((quiet - 5) / 2)
            p.height = 0.7; p.width = 0.14; p.light = 1; p.core = 1.25
            p.tint = RGBA.mix(base, .white, 0.08)
            p.slow = max(awake, lively ? 0.6 : 0)
        case .working:
            let act = still ? 0 : 1 - Motion.smoother((quiet - 17) / 3)
            p.height = 0.62; p.width = 0.15; p.light = 0.94 + 0.06 * act
            p.fast = act; p.sparks = act
            p.slow = lively ? 0.6 * (1 - act) : 0
        case .needsYou:
            let amber = RGBA.mix(base, MoodColor.needsYou, 0.9)
            p.tint = amber; p.height = 0.66; p.width = 0.155; p.light = 1.12; p.core = 1.3
            if !still, let local = call(age).local {
                let up = flare(local, rise: 0.16, fall: 0.5) + 0.75 * flare(local - 0.44, rise: 0.16, fall: 0.6)
                p.height += 0.12 * up; p.width += 0.02 * up; p.light += 0.4 * up; p.core += 0.3 * up; p.fast = 0.5 * up
                for (delay, strength) in [(0.06, 1.0), (0.5, 0.75)] where local >= delay && local < delay + 1.15 {
                    p.ripples.append(Event(progress: (local - delay) / 1.15, strength: strength, color: amber))
                }
            }
        case .done:
            let green = RGBA.mix(base, MoodColor.done, 0.88)
            p.tint = green; p.height = 0.57; p.light = 0.95
            if !still {
                // On its way from his colour to green it goes white-hot, not muddy.
                p.tint = RGBA.mix(green, .white, 0.6 * (1 - Motion.smoother((age - 0.15) / 0.5)))
                // It gathers itself, leaps, and settles: once below rest before it comes home.
                let gather = Motion.swell(age / 0.36), leap = flare(age - 0.2, rise: 0.2, fall: 0.6)
                p.height += 0.2 * leap - 0.12 * gather - 0.035 * Motion.swell((age - 0.9) / 0.7)
                p.width += 0.022 * gather - 0.022 * leap
                p.light += 0.5 * flare(age - 0.04, rise: 0.3, fall: 0.9); p.core += 0.35 * gather + 0.3 * leap
                p.fast = flare(age - 0.38, rise: 0.25, fall: 1.25)
                if age >= 0.34, age < 1.84 { p.bursts.append(Event(progress: (age - 0.34) / 1.5, strength: 1, color: green)) }
                if age >= 0.26, age < 1.36 { p.ripples.append(Event(progress: (age - 0.26) / 1.1, strength: 0.9, color: green)) }
            }
        case .failed:
            p.tint = RGBA.mix(base, MoodColor.failed, 0.92)
            p.height = 0; p.width = 0.1; p.light = 0.5; p.core = 0.75; p.coal = 1
            if !still {
                let fall = Motion.smoother(age / 1.25), flash = flare(age, rise: 0.09, fall: 0.8)
                let unsteady = 1 - Motion.smoother((age - 0.7) / 0.7)
                // It catches twice on the way down, each time weaker: a falter.
                p.height = 0.6 * (1 - fall) + 0.16 * Motion.swell((age - 0.3) / 0.45) + 0.08 * Motion.swell((age - 0.78) / 0.42)
                p.width = Motion.mix(0.15, 0.1, fall)
                p.light = Motion.mix(1, 0.5, fall) + 0.45 * flash; p.core = Motion.mix(1, 0.75, fall) + 0.3 * flash
                p.coal = Motion.smooth(age / 0.9)
                p.lean = 0.6 * unsteady * sin(age * 2 * .pi * 2.4) * exp(-age * 1.6)
                p.fast = unsteady
                if age >= 1, age < 2.5 { p.wisps.append(Event(progress: (age - 1) / 1.5, strength: 1, color: p.tint)) }
            }
        case .sleep:
            // Banked for the night: a pilot flame on its coal, and now and then the glow swells.
            let breath = still ? 0 : Motion.window(t, period: 13, length: 3).progress.map(Motion.swell) ?? 0
            p.height = 0.24 + 0.03 * breath; p.width = 0.085; p.coal = 0.7
            p.light = 0.42 + 0.16 * breath; p.core = 0.6 + 0.1 * breath
            p.slow = lively ? 0.6 : 0
        case .dance:
            p.height = 0.6; p.light = 0.95
            if !still {
                let joy = Motion.smooth(age / 0.3) * (1 - Motion.smoother((age - 6.9) / 0.8))
                let beat = (age / 0.5).truncatingRemainder(dividingBy: 1) * 0.5
                let kick = Motion.smooth(beat / 0.05) * exp(-beat * 7) * (1 - Motion.smooth((beat - 0.4) / 0.1))
                let swing = sin(2 * .pi * age)
                p.lean = 0.9 * joy * swing * (1.5 - 0.5 * swing * swing)
                p.height = 0.6 + 0.1 * joy * kick; p.light = 0.95 + 0.2 * joy * kick; p.core = 1 + 0.25 * joy * kick
                p.tint = RGBA.mix(base, base.shifted(hue: -40), joy * (0.5 - 0.5 * cos(age * .pi)))
                p.fast = 0.5 * joy; p.sparks = 0.9 * joy
            }
        }
        if frame.speaking, !still {
            let voice = 0.5 + 0.5 * Motion.noise(t * 7, seed: 9)
            p.height *= 1 + 0.1 * voice; p.core += 0.25 * voice; p.light += 0.08 * voice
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
        case .idle: return Motion.window(frame.time, period: 12, length: 2.6).next
        case .listening: return until(7, quiet)
        case .working: return until(20, quiet)
        case .needsYou: return call(age).next
        case .done: return until(1.9, age)
        case .failed: return until(2.5, age)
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
        let s = size, t = frame.time, cx = s / 2, floor = s * 0.86
        let tint = pose.tint, light = pose.light, glow = min(light, 1.3), bloom = min(light, 1.6)
        // One colour gives three: a paler heart and a deeper tip. Yellows and oranges go hotter towards yellow
        // and deeper towards red, everything else towards violet; how warm a colour is varies smoothly, so a
        // tint on its way from one mood to another never flips its palette.
        let warm = Motion.smooth((tint.r - tint.b) / 0.3) * Motion.smooth((tint.g - tint.b) / 0.1 + 0.5)
        let hot = RGBA.mix(tint.shifted(hue: Motion.mix(-14, 12, warm)), .white, 0.62)
        let deep = tint.shifted(hue: Motion.mix(24, -15, warm), saturation: 1.15, brightness: Motion.mix(0.62, 0.9, warm))
        func stop(_ color: RGBA, _ alpha: Double, _ at: Double) -> GradientStop {
            GradientStop(RGBA(color.r, color.g, color.b, Motion.clamp(alpha)), at: at)
        }
        func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
        func oval(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double) -> VectorPath {
            VectorPath { $0.addEllipse(in: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2)) }
        }
        func dot(_ x: Double, _ y: Double, _ radius: Double, _ stops: [GradientStop]) -> (VectorPath, Paint) {
            (oval(x, y, radius, radius), .radial(stops, center: point(x, y), startRadius: 0, endRadius: radius))
        }

        // The flame: how it moves. Everything here runs on the clock; `slow` and `fast` say how much shows.
        let slow = pose.slow, fast = pose.fast, moving = slow > 0 || fast > 0
        let lick = slow * 0.045 * Motion.noise(t * 0.83, seed: 6) + fast * (0.085 * Motion.noise(t * 2.7, seed: 7) + 0.045 * Motion.noise(t * 5.9, seed: 8))
        let height = min(s * pose.height * (1 + lick), floor - s * 0.08)
        // A flame is always taller than it is wide: as it sinks it narrows. (In the island it is a little stouter.)
        let width = s * pose.width * (rich ? 1 : 1.14) * tanh(height / max(s * pose.width * 2.2, 1e-9))
        let alive = Motion.smooth(pose.height / 0.22)
        /// Where the middle of the flame is at `u` (0 at the base, 1 at the tip). Its drift travels up the flame, so
        /// the tip follows the body; and what is deeper inside moves `lead` seconds sooner, so the mantle follows the heart.
        func spine(_ u: Double, _ lead: Double = 0) -> CGPoint {
            var drift = pose.lean * pow(u, 1.7)
            if moving {
                let now = t + lead
                drift += pow(u, 1.5) * (slow * (0.5 * Motion.noise(now * 0.7 - u * 0.8, seed: 1) + 0.24 * Motion.noise(now * 1.3 - u * 1.3, seed: 2))
                                        + fast * (0.5 * Motion.noise(now * 2.3 - u * 1.5, seed: 3) + 0.25 * Motion.noise(now * 4.7 - u * 2.4, seed: 4)))
            }
            return point(cx + width * drift, floor - height * u)
        }
        /// Swellings that climb the flame.
        func bulge(_ u: Double, _ lead: Double = 0) -> Double {
            guard moving else { return 1 }
            let now = t + lead
            return 1 + Motion.smooth(u / 0.25) * (slow * 0.07 * Motion.noise(now * 0.9 - u * 1.4, seed: 5) + fast * 0.15 * Motion.noise(now * 3.1 - u * 2.2, seed: 10))
        }
        /// How wide a tongue is at `v` (0 at its base, 1 at its tip), as a share of its widest: round below,
        /// then drawn out through a slender neck to a point.
        func profile(_ v: Double) -> Double {
            let belly = 0.3
            if v < belly { return (1 - (1 - v / belly) * (1 - v / belly)).squareRoot() }
            let x = (v - belly) / (1 - belly)
            return pow(1 - x * x, rich ? 1.55 : 1.3)
        }
        /// A tongue of flame along the spine from `low` to `high`, `girth` of the flame's width.
        func tongue(_ low: Double, _ high: Double, _ girth: Double, lead: Double = 0) -> VectorPath {
            let steps = rich ? 12 : 8
            var left: [CGPoint] = [], right: [CGPoint] = []
            for j in 1..<steps {
                let v = pow(Double(j) / Double(steps), 1.6), u = low + (high - low) * v
                let c = spine(u, lead), half = width * girth * profile(v) * bulge(u, lead)
                left.append(point(Double(c.x) - half, Double(c.y))); right.append(point(Double(c.x) + half, Double(c.y)))
            }
            return smooth([spine(high, lead)] + left.reversed() + [spine(low, lead)] + right, corner: true)
        }

        canvas.with(blend: .plusLighter) { canvas in
            // The light it throws: on the floor under it, and on the dark around it.
            canvas.with(blur: s * 0.028) { canvas in
                canvas.fill(oval(cx, floor + s * 0.015, s * (0.16 + 0.14 * glow), s * 0.035), tint.opacity(Motion.clamp(0.2 * glow)))
                canvas.fill(oval(cx, floor + s * 0.005, s * 0.11 * glow, s * 0.022), hot.opacity(Motion.clamp(0.26 * glow)))
            }
            let haloY = floor - max(height, s * 0.12) * 0.42, halo = min(s * 0.42, s * 0.99 - haloY, haloY - s * 0.01)
            let (haloPath, haloPaint) = dot(cx, haloY, halo, [stop(tint, 0.24 * bloom, 0), stop(tint, 0.13 * bloom, 0.4), stop(deep, 0.05 * bloom, 0.72), stop(deep, 0, 1)])
            canvas.fill(haloPath, haloPaint)

            // The coal it burns on: a low bed of glow, hot at the heart.
            if pose.coal > 0.001 {
                let a = pose.coal * glow, rx = s * (rich ? 0.19 : 0.23) * (0.5 + 0.5 * pose.core)
                canvas.with(blur: s * 0.02) { canvas in
                    canvas.fill(oval(cx, floor - rx * 0.16, rx, rx * 0.3), .linear([stop(deep, 0.5 * a, 0), stop(tint, 0.85 * a, 0.6), stop(tint, 0.7 * a, 1)],
                                                                                    from: point(cx, floor - rx * 0.46), to: point(cx, floor + rx * 0.14)))
                }
                canvas.with(blur: s * 0.012) { canvas in
                    canvas.fill(oval(cx + rx * 0.06, floor - rx * 0.12, rx * 0.5, rx * 0.15), .linear([stop(hot, 0, 0), stop(hot, 0.85 * a, 0.3), stop(.white, 0.7 * a, 0.55), stop(hot, 0.85 * a, 0.75), stop(hot, 0, 1)],
                                                                                                     from: point(cx - rx * 0.44, floor), to: point(cx + rx * 0.56, floor)))
                }
            }

            // The flame: his colour, drawn out to a deeper tip, and paler and paler tongues within it,
            // soft enough to melt into one glow, white-hot low down.
            if alive > 0.001 {
                let a = alive * glow, outer = tongue(0, 1, 1)
                canvas.with(blur: s * 0.032) { canvas in canvas.fill(outer, tint.opacity(Motion.clamp(0.22 * a))) }
                canvas.with(blur: s * (rich ? 0.007 : 0.01)) { canvas in
                    canvas.fill(outer, .linear([stop(tint, 0.62 * a, 0), stop(tint, 0.66 * a, 0.3), stop(deep, 0.7 * a, 0.66), stop(deep, 0.5 * a, 1)], from: spine(0), to: spine(1)))
                }
                canvas.with(blur: s * 0.04) { canvas in
                    canvas.fill(tongue(0.02, 0.76, 0.66, lead: 0.05), .linear([stop(RGBA.mix(tint, hot, 0.6), 0.6 * a, 0), stop(RGBA.mix(tint, hot, 0.3), 0.36 * a, 0.5), stop(tint, 0, 1)],
                                                                           from: spine(0.02, 0.05), to: spine(0.76, 0.05)))
                }
                if rich {
                    canvas.stroke(outer, .linear([stop(hot, 0.4 * a, 0), stop(hot, 0.22 * a, 0.5), stop(hot, 0.05 * a, 1)], from: spine(0), to: spine(1)), width: max(s * 0.006, 0.5))
                }
                let top = 0.42 + 0.12 * pose.core
                canvas.with(blur: s * 0.026) { canvas in
                    canvas.fill(tongue(0.05, top, 0.44 * pose.core, lead: 0.09), .linear([stop(.white, a, 0), stop(hot, 0.8 * a, 0.5), stop(hot, 0, 1)],
                                                                                     from: spine(0.05, 0.09), to: spine(top, 0.09)))
                }
                // Light climbing the flame: soft strands that rise from the heart and run out at the tip.
                for (weight, rate, count) in [(slow, 0.24, 2), (fast, 0.85, rich ? 4 : 2)] where weight > 0.001 {
                    canvas.with(blur: s * 0.014) { canvas in
                        for k in 0..<count {
                            let turn = t * rate * (0.8 + 0.4 * Motion.hash(k, 31)) + Motion.hash(k, 32) + rate
                            let born = turn.rounded(.down), phase = turn - born
                            let lane = (Motion.hash(k, Int(born) &* 17 &+ 33) - 0.5) * 1.1
                            let head = phase * 1.3, tail = max(head - 0.45, 0), steps = rich ? 8 : 5
                            var line: [CGPoint] = [], half: [Double] = []
                            for j in 0...steps {
                                let f = Double(j) / Double(steps), u = min(tail + (head - tail) * f, 1), c = spine(u, 0.05)
                                line.append(point(Double(c.x) + lane * width * profile(u) * bulge(u, 0.05) * 0.7, Double(c.y)))
                                half.append(width * 0.2 * profile(u) * pow(sin(.pi * (0.06 + 0.9 * f)), 0.8) + s * 0.004)
                            }
                            let alpha = weight * a * Motion.swell(phase) * 0.5
                            canvas.fill(ribbon(line, half), .linear([stop(hot, 0, 0), stop(hot, 0.6 * alpha, 0.5), stop(.white, alpha, 1)], from: line[0], to: line[steps]))
                        }
                    }
                }
            }

            // Sparks that rise and die.
            if pose.sparks > 0.001 {
                for i in 0..<(rich ? 11 : 5) {
                    let life = 1.2 + 0.9 * Motion.hash(i, 11)
                    let turn = t / life + Motion.hash(i, 12)
                    let born = turn.rounded(.down), phase = turn - born, seed = Int(born) &* 31 &+ 13
                    let radius = s * (rich ? 0.014 : 0.042) * (0.7 + 0.6 * Motion.hash(i, 14)) * (1 - 0.4 * phase)
                    let x0 = cx + s * pose.width * 0.7 * (Motion.hash(i, seed) - 0.5)
                    let y0 = floor - s * pose.height * (0.7 + 0.3 * Motion.hash(i, seed &+ 1))
                    let drift = s * 0.16 * (Motion.hash(i, seed &+ 2) - 0.5) * phase + s * 0.02 * sin(phase * 7 + 6.28 * Motion.hash(i, seed &+ 3))
                    let x = Motion.clamp(x0 + drift, radius + s * 0.01, s - radius - s * 0.01)
                    let y = max(y0 - s * (0.3 + 0.2 * Motion.hash(i, seed &+ 4)) * Motion.easeOut(phase, power: 1.6), radius + s * 0.01)
                    let alpha = pose.sparks * glow * Motion.smooth(phase / 0.22) * (1 - Motion.smooth((phase - 0.45) / 0.55))
                    let (path, paint) = dot(x, y, radius, [stop(.white, alpha, 0), stop(hot, 0.6 * alpha, 0.5), stop(tint, 0, 1)])
                    canvas.fill(path, paint)
                }
            }
            // A burst: sparks sent up around the flame in a fan, hanging a moment, and going out.
            for burst in pose.bursts where burst.strength > 0.001 {
                let count = rich ? 10 : 6, pale = RGBA.mix(burst.color, .white, 0.55)
                for i in 0..<count {
                    let q = Motion.clamp((burst.progress - 0.1 * Motion.hash(i, 23)) / 0.9)
                    let side = i % 2 == 0 ? 1.0 : -1.0, lane = Motion.clamp((Double(i / 2) + 1.6 * Motion.hash(i, 21) - 0.3) / Double(count / 2))
                    let fromY = floor - s * (0.14 + 0.22 * Motion.hash(i, 25)), toY = s * (0.07 + 0.3 * lane * (0.55 + 0.45 * Motion.hash(i, 22)))
                    let radius = s * (rich ? 0.017 : 0.036) * (0.6 + 0.6 * Motion.hash(i, 24)) * (1 - 0.45 * q)
                    func at(_ q: Double) -> CGPoint {
                        let up = Motion.easeOut(q, power: 3)
                        return point(cx + side * s * Motion.mix(0.07, 0.1 + 0.3 * lane, up), Motion.mix(fromY, toY, up) + s * 0.05 * q * q)
                    }
                    let alpha = burst.strength * Motion.smooth(q / 0.05) * (1 - Motion.smooth((q - 0.3) / 0.6)), head = at(q)
                    if rich {
                        let trail = [at(max(q - 0.09, 0)), at(max(q - 0.06, 0)), at(max(q - 0.03, 0)), head]
                        canvas.fill(ribbon(trail, [0, radius * 0.25, radius * 0.45, radius * 0.55]), .linear([stop(burst.color, 0, 0), stop(pale, 0.5 * alpha, 1)], from: trail[0], to: head))
                    }
                    let (path, paint) = dot(Double(head.x), Double(head.y), radius, [stop(.white, alpha, 0), stop(pale, 0.6 * alpha, 0.45), stop(burst.color, 0, 1)])
                    canvas.fill(path, paint)
                }
            }
            // Ripples of light: a soft shell widening through the air, and its ring running out across the floor.
            for ripple in pose.ripples where ripple.strength > 0.001 {
                let out = Motion.easeOut(ripple.progress, power: 2.2), fade = ripple.strength * pow(1 - ripple.progress, 1.5)
                let pale = RGBA.mix(ripple.color, .white, 0.3)
                let (path, paint) = dot(cx, s * Motion.mix(0.6, 0.52, out), s * Motion.mix(0.16, 0.44, out), [stop(pale, 0, 0.1), stop(pale, 0.16 * fade, 0.4), stop(pale, (rich ? 0.3 : 0.6) * fade, 0.66), stop(pale, 0, 1)])
                canvas.fill(path, paint)
                canvas.with(blur: s * 0.008) { canvas in
                    canvas.stroke(oval(cx, floor + s * 0.01, s * Motion.mix(0.1, 0.44, out), s * Motion.mix(0.02, 0.07, out)), pale.opacity(Motion.clamp(0.55 * fade)), width: s * (rich ? 0.018 : 0.03))
                }
            }
            // A wisp of light leaving the coal.
            for wisp in pose.wisps where wisp.strength > 0.001 {
                let q = wisp.progress, steps = rich ? 12 : 7
                let bottom = floor - s * 0.1 - s * 0.12 * Motion.smoother(q), length = s * 0.42 * Motion.easeOut(q, power: 2)
                var line: [CGPoint] = [], half: [Double] = []
                for j in 0...steps {
                    let f = Double(j) / Double(steps)
                    line.append(point(cx + s * (0.045 * pow(f, 0.8) * sin(5.5 * f - 3.5 * q) + 0.03 * q * f), bottom - length * f))
                    half.append(s * (rich ? 0.011 : 0.02) * pow(sin(.pi * (0.04 + 0.92 * f)), 0.6))
                }
                let alpha = wisp.strength * Motion.smooth(q / 0.15) * (1 - Motion.smoother((q - 0.35) / 0.65))
                let pale = RGBA.mix(wisp.color, .white, 0.6)
                canvas.with(blur: s * 0.006) { canvas in
                    canvas.fill(ribbon(line, half), .linear([stop(wisp.color, 0, 0), stop(pale, 0.9 * alpha, 0.2), stop(pale, 0.5 * alpha, 0.65), stop(wisp.color, 0, 1)],
                                                          from: line[0], to: line[steps]))
                }
            }
        }
        return canvas
    }

    /// A closed curve running smoothly through `points` (Catmull-Rom); with `corner`, it comes to a point at the first.
    private static func smooth(_ points: [CGPoint], corner: Bool) -> VectorPath {
        var path = VectorPath()
        let n = points.count
        guard n > 2 else { return path }
        func at(_ i: Int) -> CGPoint { points[(i + n) % n] }
        func mid(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ sign: Double) -> CGPoint {
            CGPoint(x: Double(a.x) + sign * (Double(c.x) - Double(b.x)) / 6, y: Double(a.y) + sign * (Double(c.y) - Double(b.y)) / 6)
        }
        path.move(to: points[0])
        for i in 0..<n {
            let before = corner && i == 0 ? at(0) : at(i - 1), after = corner && i == n - 1 ? at(0) : at(i + 2)
            path.addCurve(to: at(i + 1), control1: mid(at(i), before, at(i + 1), 1), control2: mid(at(i + 1), at(i), after, -1))
        }
        path.closeSubpath()
        return path
    }

    /// A smooth ribbon along `line`, `half[i]` wide on each side of point i.
    private static func ribbon(_ line: [CGPoint], _ half: [Double]) -> VectorPath {
        var left: [CGPoint] = [], right: [CGPoint] = []
        for i in line.indices {
            let before = line[max(i - 1, 0)], after = line[min(i + 1, line.count - 1)]
            var tx = Double(after.x) - Double(before.x), ty = Double(after.y) - Double(before.y)
            let length = max((tx * tx + ty * ty).squareRoot(), 1e-9)
            tx /= length; ty /= length
            left.append(CGPoint(x: Double(line[i].x) - ty * half[i], y: Double(line[i].y) + tx * half[i]))
            right.append(CGPoint(x: Double(line[i].x) + ty * half[i], y: Double(line[i].y) - tx * half[i]))
        }
        return smooth(left + right.reversed(), corner: false)
    }

    static func icon(size: Double, accent: RGBA?) -> VectorCanvas {
        draw(MascotFrame(time: 2.35, mood: .working, moodStart: -30, stirred: 2, look: MascotLook(form: .ember, accent: accent)), style: .full, size: size)
    }
}
