import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Aurora: soft lights flowing through one another.
///
/// Three lobes of colour (the accent and a turn of the hue each way) and a pale heart, added together.
/// The lobes that move do so on the frame's own clock, always: a mood only decides how much of the
/// still set, the drifting set and the circulating set shows. So nothing jumps, and at rest nothing moves.
enum AuroraForm {
    static let own = RGBA(hex: 0x8A5CFF)
    static let iconGradient: (top: RGBA, bottom: RGBA) = (RGBA(hex: 0x2A1B5C), RGBA(hex: 0x0C0720))
    /// How long one mood takes to give way to the next.
    static let blendTime = 0.5

    // MARK: Colour

    private static func hueAndSaturation(_ c: RGBA) -> (hue: Double, saturation: Double) {
        let high = max(c.r, c.g, c.b), span = high - min(c.r, c.g, c.b)
        guard span > 1e-9 else { return (0, 0) }
        var h = high == c.r ? (c.g - c.b) / span : high == c.g ? (c.b - c.r) / span + 2 : (c.r - c.g) / span + 4
        if h < 0 { h += 6 }
        return (h * 60, span / high)
    }

    /// One colour gives seven: a lobe a turn of the hue one way, the colour itself, a lobe a turn the other way,
    /// a pale heart, a deep edge, and two pale glints from further round the wheel.
    static func palette(_ tint: RGBA, turns: (Double, Double) = (-48, 48)) -> [RGBA] {
        let (hue, saturation) = hueAndSaturation(tint)
        let acid = 62.0...108.0   // yellow-greens glow sourly: a neighbour stops at their border
        func neighbour(_ degrees: Double, _ pearl: RGBA) -> RGBA {
            var to = (hue + degrees).truncatingRemainder(dividingBy: 360)
            if to < 0 { to += 360 }
            if !acid.contains(hue), acid.contains(to) { to = degrees > 0 ? acid.lowerBound : acid.upperBound }
            // A colour with no hue of its own (white, grey) has no neighbours: it becomes a pearl.
            return RGBA.mix(pearl, tint.shifted(hue: to - hue), Motion.smooth(saturation / 0.3))
        }
        // Deep is towards violet, the short way round: yellows deepen through orange, greens through teal.
        let toViolet = (255 - hue + 540).truncatingRemainder(dividingBy: 360) - 180, warm = hue < 75 || hue > 345
        let edge = tint.shifted(hue: Motion.clamp(toViolet, -26, 26), saturation: 1.12, brightness: warm ? 0.74 : 0.6)
        let ice = RGBA(hex: 0x9FE3FF), rose = RGBA(hex: 0xFFB3E6)
        return [neighbour(turns.0, ice), tint, neighbour(turns.1, rose), RGBA.mix(tint, .white, 0.72), edge,
                RGBA.mix(neighbour(turns.0 * 1.5, ice), .white, 0.35), RGBA.mix(neighbour(turns.1 * 1.5, rose), .white, 0.35)]
    }

    // MARK: Pose

    /// A light passing through: where it is (in radii from the heart), how big and how strong.
    struct Passer { var x: Double; var y: Double; var size: Double; var strength: Double; var color: RGBA }
    /// A wave of light going out from the heart to the edge.
    struct Wave { var progress: Double; var strength: Double; var color: RGBA }

    /// What the lights are doing, as numbers that mix.
    struct Pose {
        var radius = 1.0, light = 1.0, heart = 1.0
        /// How far the lobes lean out from the heart, how far the light has sunk in its bound, and how far the bound's edge has melted.
        var spread = 1.0, sink = 0.0, haze = 0.0
        /// How much shows of the lobes at rest, of the drifting ones and of the circulating ones.
        var still = 1.0, slow = 0.0, fast = 0.0
        /// How much shows of the small pale lights that wander among the lobes.
        var glints = 1.0
        var colors: [RGBA]
        var passers: [Passer] = []
        var waves: [Wave] = []

        static func mix(_ parts: [(pose: Pose, weight: Double)]) -> Pose {
            var out = Pose(radius: 0, light: 0, heart: 0, spread: 0, still: 0, glints: 0, colors: Array(repeating: .clear, count: 7))
            for (p, w) in parts {
                out.radius += p.radius * w; out.light += p.light * w; out.heart += p.heart * w
                out.spread += p.spread * w; out.sink += p.sink * w; out.haze += p.haze * w
                out.still += p.still * w; out.slow += p.slow * w; out.fast += p.fast * w; out.glints += p.glints * w
                for i in out.colors.indices {
                    let (o, c) = (out.colors[i], p.colors[i])
                    out.colors[i] = RGBA(o.r + c.r * w, o.g + c.g * w, o.b + c.b * w, 1)
                }
                out.passers += p.passers.map { Passer(x: $0.x, y: $0.y, size: $0.size, strength: $0.strength * w, color: $0.color) }
                out.waves += p.waves.map { Wave(progress: $0.progress, strength: $0.strength * w, color: $0.color) }
            }
            return out
        }
    }

    /// When he needs you he gathers into amber, then breathes out in bursts: two, then a patient pause.
    /// After a minute, only now and then.
    /// - Returns: seconds into the burst while one runs, and seconds until the next one starts (0 while one runs).
    static func call(_ age: Double) -> (local: Double?, next: Double) {
        let lead = 0.45, cycle = 2.8, length = 1.7
        guard age >= lead else { return (nil, lead - age) }
        func calls(_ n: Int) -> Bool { n < 22 || n % 4 == 0 }
        let n = Int(((age - lead) / cycle).rounded(.down)), local = age - lead - Double(n) * cycle
        if calls(n), local < length { return (local, 0) }
        var next = n + 1
        while !calls(next) { next += 1 }
        return (nil, lead + Double(next) * cycle - age)
    }

    /// One breath out, `x` seconds in: a small gathering first (below zero), then the release and a long settling.
    private static func exhale(_ x: Double) -> Double {
        Motion.smooth((x - 0.16) / 0.2) * (1 - Motion.smoother((x - 0.36) / 0.75)) - 0.3 * Motion.swell(x / 0.34)
    }

    static func pose(_ span: MoodSpan, _ frame: MascotFrame) -> Pose {
        let t = frame.time, age = max(0, t - span.start), quiet = max(0, t - span.stirred)
        let base = frame.look.accent ?? own
        let still = frame.reducedMotion, lively = frame.lively && !still
        var p = Pose(colors: palette(base))
        /// Whatever is not circulating rests, or drifts when he is asked to stay lively.
        func settle(_ moving: Double) { p.fast = moving; p.slow = lively ? 1 - moving : 0; p.still = 1 - p.fast - p.slow }
        switch span.mood {
        case .idle:
            let breath = still ? 0 : Motion.window(t, period: 12, length: 2.8).progress.map(Motion.swell) ?? 0
            p.radius = 0.88 + 0.045 * breath; p.light = 0.78 + 0.14 * breath; p.heart = 0.8 + 0.2 * breath
            p.spread = 0.86 + 0.12 * breath; p.haze = 0.3 * breath; p.glints = 0.7 + 0.3 * breath
            settle(0)
        case .listening:
            let awake = still ? 0 : 1 - Motion.smoother((quiet - 5) / 2)
            p.colors = palette(RGBA.mix(base, .white, 0.12))
            p.radius = 1.12 + 0.015 * awake * sin(t * 2.1); p.light = 0.95; p.heart = 1.1 + 0.08 * awake * sin(t * 2.1 + 1)
            p.spread = 1.12; p.haze = 0.1
            p.slow = max(awake, lively ? 1 : 0); p.still = 1 - p.slow
        case .working:
            let act = still ? 0 : 1 - Motion.smoother((quiet - 17) / 3)
            p.light = 0.94 + 0.06 * act; p.heart = 1 + 0.1 * act * Motion.noise(t * 2.3, seed: 3); p.spread = 1.05; p.glints = 1.15
            settle(act)
        case .needsYou:
            // Amber: the attention yellow with orange on both sides of it, never lemon.
            p.colors = palette(RGBA.mix(base, MoodColor.needsYou, 0.92), turns: (-30, -14))
            p.radius = 0.94; p.light = 1.1; p.heart = 1.15; p.spread = 0.75; p.glints = 0.8
            if !still, let local = call(age).local {
                let out = exhale(local) + 0.7 * exhale(local - 0.55)
                p.radius = 0.94 + 0.26 * out; p.light = 1.1 + 0.22 * out; p.heart = 1.15 + 0.45 * out
                p.spread = 0.75 + 0.3 * out; p.haze = 0.9 * max(out, 0)
                for (delay, strength) in [(0.1, 1.0), (0.65, 0.7)] where local >= delay && local < delay + 0.7 {
                    p.waves.append(Wave(progress: (local - delay) / 0.7, strength: strength, color: RGBA.mix(p.colors[1], .white, 0.45)))
                }
            }
        case .done:
            p.colors = palette(RGBA.mix(base, MoodColor.done, 0.9), turns: (-27, 40))
            p.radius = 0.96; p.light = 0.9
            if !still {
                let gather = Motion.swell(age / 0.5)
                let bloom = Motion.smooth((age - 0.3) / 0.3) * (1 - Motion.smoother((age - 0.6) / 1.3))
                let flash = Motion.smooth((age - 0.3) / 0.2) * (1 - Motion.smoother((age - 0.5) / 0.9))
                p.radius = 0.96 - 0.07 * gather + 0.24 * bloom; p.light = 0.9 + 0.35 * flash; p.heart = 1 + 0.4 * flash
                p.spread = 1 - 0.35 * gather + 0.3 * bloom; p.haze = 0.8 * bloom
                settle(1 - Motion.smoother(age / 1.1))
                if age < 0.8 {
                    let u = Motion.smoother(age / 0.8)
                    p.passers.append(Passer(x: Motion.mix(-1.5, 1.4, u), y: Motion.mix(1.2, -1.1, u), size: 1.3,
                                            strength: Motion.swell(age / 0.8), color: RGBA.mix(p.colors[1], .white, 0.35)))
                }
            }
        case .failed:
            p.colors = palette(RGBA.mix(base, MoodColor.failed, 0.92), turns: (-18, 18))
            p.radius = 0.86; p.light = 0.5; p.heart = 0.45; p.spread = 0.7; p.sink = 0.4
            if !still {
                let fall = Motion.smoother((age - 0.25) / 1.35)
                let flare = Motion.smooth(age / 0.1) * (1 - Motion.smoother((age - 0.1) / 0.8))
                let sag = 0.5 * Motion.swell((age - 0.45) / 0.4) + 0.35 * Motion.swell((age - 0.95) / 0.45)
                p.radius = Motion.mix(1.02, 0.86, fall) + 0.06 * flare
                p.light = (Motion.mix(1, 0.5, fall) + 0.4 * flare) * (1 - 0.55 * sag)
                p.heart = Motion.mix(1, 0.45, fall) * (1 - 0.6 * sag)
                p.spread = Motion.mix(1, 0.7, fall); p.sink = 0.4 * fall
                settle(1 - Motion.smoother(age / 0.9))
            }
        case .sleep:
            let breath = still ? 0 : Motion.window(t, period: 13, length: 3).progress.map(Motion.swell) ?? 0
            let dusk = RGBA.mix(base, RGBA(0.36, 0.4, 0.8), 0.5)
            p.colors = [dusk, dusk, dusk, RGBA.mix(dusk, .white, 0.4), dusk, dusk, dusk]
            p.radius = 0.62 + 0.04 * breath; p.light = 0.32 + 0.1 * breath; p.heart = 0.3; p.spread = 0; p.glints = 0
        case .dance:
            p.light = 0.95
            if !still {
                let joy = Motion.smooth(age / 0.4) * (1 - Motion.smoother((age - 6.8) / 0.9))
                let beat = (age / 0.5).truncatingRemainder(dividingBy: 1) * 0.5
                let kick = Motion.smooth(beat / 0.06) * exp(-beat * 7) * (1 - Motion.smooth((beat - 0.4) / 0.1))
                p.radius = 1 + 0.12 * joy * kick; p.light = 0.95 + 0.25 * joy * kick; p.heart = 1 + 0.3 * joy * kick
                p.spread = 1 + 0.25 * joy * kick; p.haze = 0.4 * joy * kick
                let swing = 70 * joy * sin(age * .pi)
                p.colors = p.colors.map { $0.shifted(hue: swing) }
                settle(joy)
            }
        }
        if frame.speaking, !still {
            let voice = 0.5 + 0.5 * Motion.noise(t * 7, seed: 9)
            p.heart += 0.3 * voice; p.light += 0.08 * voice; p.spread += 0.1 * voice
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
        case .idle: return Motion.window(frame.time, period: 12, length: 2.8).next
        case .listening: return until(7, quiet)
        case .working: return until(20, quiet)
        case .needsYou: return call(age).next
        case .done: return until(1.9, age)
        case .failed: return until(1.6, age)
        case .sleep: return Motion.window(frame.time, period: 13, length: 3).next
        case .dance: return until(7.7, age)
        }
    }

    // MARK: Drawing

    /// Where a light is: its direction from the heart, how far out (in radii) and how wide it reaches.
    private typealias Lobe = (angle: Double, far: Double, reach: Double)

    /// The composed gradient he rests in: the three lobes, and the two glints.
    private static let restLobes: [Lobe] = [(-2.3, 0.7, 1.05), (2.0, 0.62, 1.12), (-0.17, 0.68, 1.0)]
    private static let restGlints: [Lobe] = [(-2.75, 0.62, 0.6), (0.62, 0.6, 0.58)]

    /// A lobe on the clock: the three go round together at `turn`, and each sways about its place and leans in and out as it goes.
    private static func lobe(_ i: Int, _ time: Double, turn: Double, pace: Double, sway: Double) -> Lobe {
        let home = Double(i) * 2 * .pi / 3, u = time * pace
        return (home + time * turn + sway * sin(u * [1, 1.31, 0.77][i] + home * 1.7),
                0.7 + 0.08 * sin(u * [0.83, 0.61, 1.13][i] + home * 2.3),
                1.02 + 0.08 * sin(u * [0.57, 0.91, 0.71][i] + home))
    }

    /// A glint on the clock: it goes round against the lobes, through them.
    private static func glint(_ j: Int, _ time: Double, turn: Double, pace: Double) -> Lobe {
        let home = 0.9 + Double(j) * .pi, u = time * pace
        return (home - time * turn * 0.6 + 0.7 * sin(u * [0.71, 0.93][j] + home), 0.56 + 0.16 * sin(u * [0.67, 0.49][j] + home * 2), 0.6 + 0.08 * sin(u * 0.53 + home))
    }

    static func draw(_ frame: MascotFrame, style: MascotStyle, size: Double) -> VectorCanvas {
        var canvas = VectorCanvas()
        guard size > 1 else { return canvas }
        let pose = Pose.mix(frame.blend(over: blendTime).map { (Self.pose($0.span, frame), $0.weight) })
        let rich = style == .full && size >= 48
        // Every light is drawn inside one round bound, and the blur melts the bound's edge: that is all the outline he has.
        let soft = size * ((rich ? 0.016 : 0.022) + 0.03 * Motion.clamp(pose.haze)), unit = size * 0.33
        let r = min(unit * pose.radius, size / 2 - 2 * soft)
        let cx = size / 2, cy = size / 2, c = CGPoint(x: cx, y: cy)
        let glow = min(pose.light, 1.3), hot = Motion.clamp(pose.light - 1)
        let tint = pose.colors[1], pale = pose.colors[3], edge = pose.colors[4]
        func stop(_ color: RGBA, _ alpha: Double, _ at: Double) -> GradientStop {
            GradientStop(RGBA(color.r, color.g, color.b, Motion.clamp(alpha)), at: at)
        }
        /// A light with no edge: brightest in the middle, fading like a bell to nothing.
        func bell(_ color: RGBA, _ alpha: Double) -> [GradientStop] {
            (0...6).map { i in
                let x = Double(i) / 6, k = 1 - x * x
                return stop(color, alpha * k * k, x)
            }
        }
        func disc(_ center: CGPoint, _ radius: Double) -> VectorPath { VectorPath { $0.addCircle(center: center, radius: radius) } }
        func point(_ angle: Double, _ far: Double) -> CGPoint { CGPoint(x: cx + far * r * cos(angle), y: cy + (far * sin(angle) + pose.sink) * r) }
        let bound = disc(c, r)

        canvas.with(blend: .plusLighter) { canvas in
            // The glow he throws on the dark around him.
            let halo = min(r * 1.5, size / 2)
            canvas.fill(disc(c, halo), .radial(bell(tint, (0.2 + 0.25 * pose.haze) * glow), center: c, startRadius: 0, endRadius: halo))
            canvas.with(blur: soft) { canvas in
                // His own colour, deeper towards the edge: what the lobes float in.
                canvas.fill(bound, .radial([stop(tint, 0.3 * glow, 0), stop(RGBA.mix(tint, edge, 0.5), 0.42 * glow, 0.6), stop(edge, 0.62 * glow, 1)],
                                           center: c, startRadius: 0, endRadius: r))
                let sets: [(weight: Double, lobe: (Int) -> Lobe, glint: (Int) -> Lobe, arcs: (from: Double, phase: Double))] = [
                    (pose.still, { restLobes[$0] }, { restGlints[$0] }, (1.8, 0.3)),
                    (pose.slow, { lobe($0, frame.time, turn: 0.1, pace: 0.6, sway: 0.55) }, { glint($0, frame.time, turn: 0.1, pace: 0.6) },
                     (1.8 + 0.5 * sin(frame.time * 0.19), frame.time * 0.05)),
                    (pose.fast, { lobe($0, frame.time, turn: 1.4, pace: 2, sway: 0.5) }, { glint($0, frame.time, turn: 1.4, pace: 2) },
                     (1.8 + 0.5 * sin(frame.time * 0.63), frame.time * 0.22)),
                ]
                for (weight, lobe, glint, arcs) in sets where weight > 0.001 {
                    for i in 0..<3 {
                        let (angle, far, reach) = lobe(i)
                        // Each lobe's own bound leans a little its way, so his edge is not one circle but lights overlapping.
                        let lean = disc(CGPoint(x: cx + 0.07 * r * cos(angle), y: cy + 0.07 * r * sin(angle)), r * 0.95)
                        canvas.fill(lean, .radial(bell(RGBA.mix(pose.colors[i], .white, 0.3 * hot), 0.62 * glow * weight),
                                                  center: point(angle, pose.spread * far), startRadius: 0, endRadius: reach * r))
                    }
                    for j in 0..<2 where weight * pose.glints > 0.001 {
                        let (angle, far, reach) = glint(j)
                        canvas.fill(bound, .radial(bell(pose.colors[5 + j], 0.36 * glow * weight * pose.glints),
                                                   center: point(angle, pose.spread * far), startRadius: 0, endRadius: reach * r))
                    }
                    // Where there is room to see them: arcs of light rising through him one after another, as an aurora's do.
                    if rich {
                        let middle = 2.4, lip = 0.3, veil = 0.75
                        for k in 0..<3 {
                            var p = (Double(k) / 3 + arcs.phase).truncatingRemainder(dividingBy: 1)
                            if p < 0 { p += 1 }
                            let alpha = 0.28 * glow * weight * pose.glints * Motion.swell(p), curl = middle - 1.1 + 2.2 * p
                            guard alpha > 0.001 else { continue }
                            // Crisp below, fading upwards: a curtain.
                            let stops = [(-lip, 0.0), (-lip / 2, 0.5), (0, 1), (veil * 0.25, 0.72), (veil * 0.5, 0.36), (veil * 0.75, 0.1), (veil, 0)]
                                .map { stop(pose.colors[k], alpha * $0.1, (curl + $0.0) / (curl + veil)) }
                            canvas.fill(bound, .radial(stops, center: point(arcs.from, middle), startRadius: 0, endRadius: (curl + veil) * r))
                        }
                    }
                }
                for passer in pose.passers where passer.strength > 0.001 {
                    let at = CGPoint(x: cx + passer.x * r, y: cy + passer.y * r)
                    canvas.fill(bound, .radial(bell(passer.color, 0.9 * passer.strength), center: at, startRadius: 0, endRadius: passer.size * r))
                }
                for wave in pose.waves where wave.strength > 0.001 {
                    let crest = 0.4 + 0.85 * Motion.easeOut(wave.progress, power: 1.6), half = 0.4
                    let alpha = 0.34 * wave.strength * Motion.smooth(wave.progress / 0.15) * (1 - Motion.smooth((wave.progress - 0.5) / 0.5))
                    let stops = (0...6).map { i in stop(wave.color, alpha * Motion.swell(Double(i) / 6), (crest - half + half * Double(i) / 3) / (crest + half)) }
                    canvas.fill(bound, .radial(stops, center: point(0, 0), startRadius: 0, endRadius: (crest + half) * r))
                }
            }
            // The heart: a pale glow with a white-hot middle.
            let core = r * 0.62 * (0.55 + 0.45 * pose.heart), at = point(0, 0), beat = Motion.clamp(pose.heart) * glow
            let stops = [0, 0.04, 0.09, 0.15, 0.22, 0.3, 0.45, 0.6, 0.8, 1].map { x -> GradientStop in
                let wide = 0.28 * pow(1 - x * x, 2), white = x < 0.45 ? 0.75 * pow(1 - x / 0.45, 2.2) : 0
                return stop(RGBA.mix(pale, .white, white / max(wide + white, 1e-9)), (wide + white) * beat, x)
            }
            canvas.fill(disc(at, core), .radial(stops, center: at, startRadius: 0, endRadius: core))
        }
        return canvas
    }

    static func icon(size: Double, accent: RGBA?) -> VectorCanvas {
        draw(MascotFrame(time: 2.35, mood: .working, moodStart: -30, stirred: 2, look: MascotLook(form: .aurora, accent: accent)), style: .full, size: size)
    }
}
