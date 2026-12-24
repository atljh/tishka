import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Whirl: a glassy ball of energy. A whirl winds out of its heart, and streams race round it.
///
/// Whatever turns does so on the frame's own clock, always: a mood only decides how much of it shows
/// (and, in a one-shot, how far that clock is held back for a moment, which is a number like any other).
/// So nothing ever jumps when moods change, and when the weights are zero the picture is still.
enum WhirlForm {
    static let own = RGBA(hex: 0x4DB8FF)
    static let iconGradient: (top: RGBA, bottom: RGBA) = (RGBA(hex: 0x15234E), RGBA(hex: 0x05070F))
    /// How long one mood takes to give way to the next.
    static let blendTime = 0.45

    // MARK: Pose

    struct Ring { var progress: Double; var strength: Double; var color: RGBA }
    /// A highlight sliding along the rim: where it is (radians, clockwise from the right) and how bright.
    struct Glint { var angle: Double; var strength: Double }
    /// Sparks flung out all at once: how far through their flight they are.
    struct Burst { var progress: Double; var strength: Double }

    /// What the ball is doing, as numbers that mix.
    struct Pose {
        var radius = 1.0, light = 1.0, core = 1.0
        var tint = RGBA.white, hot = RGBA.white, edge = RGBA.white
        /// How much shows of the whirl: at rest, turning slowly, turning fast, and wound the other way, so that
        /// the same turning draws the eye in towards the heart.
        var calm = 0.0, slow = 0.0, fast = 0.0, inward = 0.0
        /// How much shows of the streams round the ball: the slow ones and the fast ones.
        var drift = 0.0, race = 0.0
        var sparks = 0.0
        /// Light drawn into the heart, and light let go.
        var gather = 0.0, bloom = 0.0
        /// Seconds the whirl's clock is held back, and how far its plane rocks (radians).
        var lag = 0.0, sway = 0.0
        /// Sinking, in ball radii.
        var drop = 0.0
        var rings: [Ring] = [], glints: [Glint] = [], bursts: [Burst] = []

        static func mix(_ parts: [(pose: Pose, weight: Double)]) -> Pose {
            func add(_ sum: inout RGBA, _ color: RGBA, _ w: Double) { sum = RGBA(sum.r + color.r * w, sum.g + color.g * w, sum.b + color.b * w, 1) }
            var out = Pose(radius: 0, light: 0, core: 0, tint: .clear, hot: .clear, edge: .clear)
            for (p, w) in parts {
                out.radius += p.radius * w; out.light += p.light * w; out.core += p.core * w
                add(&out.tint, p.tint, w); add(&out.hot, p.hot, w); add(&out.edge, p.edge, w)
                out.calm += p.calm * w; out.slow += p.slow * w; out.fast += p.fast * w; out.inward += p.inward * w
                out.drift += p.drift * w; out.race += p.race * w; out.sparks += p.sparks * w
                out.gather += p.gather * w; out.bloom += p.bloom * w
                out.lag += p.lag * w; out.sway += p.sway * w; out.drop += p.drop * w
                out.rings += p.rings.map { Ring(progress: $0.progress, strength: $0.strength * w, color: $0.color) }
                out.glints += p.glints.map { Glint(angle: $0.angle, strength: $0.strength * w) }
                out.bursts += p.bursts.map { Burst(progress: $0.progress, strength: $0.strength * w) }
            }
            // Two colours far apart would meet in mud. Light does not: on the way from one to the other it goes pale.
            func chroma(_ c: RGBA) -> Double { max(c.r, c.g, c.b) - min(c.r, c.g, c.b) }
            let pale = 0.6 * Motion.clamp(1.5 * (parts.reduce(0) { $0 + $1.weight * chroma($1.pose.tint) } - chroma(out.tint)))
            out.tint = RGBA.mix(out.tint, .white, pale); out.hot = RGBA.mix(out.hot, .white, pale); out.edge = RGBA.mix(out.edge, out.tint, pale)
            return out
        }
    }

    // MARK: Colour

    /// One colour gives three: a paler heart and a deeper edge. Reds, oranges and yellows deepen towards red and
    /// everything else towards violet, never towards green; a colour with no hue of its own gets a cool edge.
    static func palette(_ tint: RGBA) -> (hot: RGBA, edge: RGBA) {
        let high = max(tint.r, tint.g, tint.b), span = high - min(tint.r, tint.g, tint.b)
        var hue = 0.0
        if span > 1e-9 {
            hue = high == tint.r ? (tint.g - tint.b) / span : high == tint.g ? (tint.b - tint.r) / span + 2 : (tint.r - tint.g) / span + 4
            hue *= 60
            if hue < 0 { hue += 360 }
        }
        // 1 from red to yellow, 0 from green to violet, and smooth in between, so a colour that changes never flips.
        let warm = hue < 180 ? 1 - Motion.smooth((hue - 55) / 30) : Motion.smooth((hue - 315) / 30)
        let pastRed = hue < 180 ? hue : 0
        let hot = RGBA.mix(tint.shifted(hue: Motion.mix(-14, 8, warm)), .white, 0.62)
        let turn = Motion.mix(26, -6 - 18 * Motion.smooth(pastRed / 40), warm)
        let edge = tint.shifted(hue: turn, saturation: 1.1, brightness: Motion.mix(0.55, 0.7, warm))
        let pale = 1 - Motion.smooth((high > 0 ? span / high : 0) / 0.3)
        return (hot, RGBA.mix(edge, RGBA(hex: 0x4A5FB8), 0.8 * pale))
    }

    // MARK: Curves

    /// 0 → 1 → 0: up quickly over `rise`, down gently over `fall`, exactly nothing before and after.
    private static func surge(_ x: Double, rise: Double, fall: Double) -> Double {
        x <= 0 ? 0 : Motion.easeOut(x / rise) * (1 - Motion.smoother((x - rise) / fall))
    }

    /// 0 → 1 → 0, eased at every end.
    private static func hump(_ x: Double, rise: Double, fall: Double) -> Double {
        Motion.smooth(x / rise) * (1 - Motion.smooth((x - rise) / fall))
    }

    /// How much of a `Motion.swell` has gone by at `x`: 0 → 0.5.
    private static func swept(_ x: Double) -> Double {
        let t = Motion.clamp(x)
        return t / 2 - sin(2 * .pi * t) / (4 * .pi)
    }

    // MARK: Moods

    /// The two ripples of one call: when each leaves, and how strong it is.
    private static let ripples: [(at: Double, strength: Double)] = [(0.22, 1), (0.66, 0.7)]
    private static let rippleLife = 1.15

    /// When he needs you he calls in bursts: two ripples, then a patient pause. After a minute, only now and then.
    /// - Returns: seconds into the burst while one runs, and seconds until the next one starts (0 while one runs).
    static func call(_ age: Double) -> (local: Double?, next: Double) {
        // The first call waits until the amber has arrived.
        let cycle = 2.6, length = ripples[1].at + rippleLife, since = age - 0.25
        guard since >= 0 else { return (nil, -since) }
        func rings(_ n: Int) -> Bool { n < 23 || n % 4 == 0 }
        let n = Int((since / cycle).rounded(.down)), local = since - Double(n) * cycle
        if rings(n), local < length { return (local, 0) }
        var next = n + 1
        while !rings(next) { next += 1 }
        return (nil, Double(next) * cycle - since)
    }

    static func pose(_ span: MoodSpan, _ frame: MascotFrame) -> Pose {
        let t = frame.time, age = max(0, t - span.start), quiet = max(0, t - span.stirred)
        let base = frame.look.accent ?? own
        let still = frame.reducedMotion, lively = frame.lively && !still
        var p = Pose(), tint = base
        switch span.mood {
        case .idle:
            // A breath now and then: he swells, the light inside stirs and a glint slides along the glass.
            let breath = still ? nil : Motion.window(t, period: 12, length: 2.8).progress
            let swell = breath.map(Motion.swell) ?? 0
            p.radius = 0.92 + 0.045 * swell; p.light = 0.78 + 0.14 * swell; p.core = 0.9 + 0.1 * swell
            p.slow = lively ? 0.6 : 0.55 * swell
            p.drift = lively ? 0.5 : 0
            if let breath, !lively { p.glints.append(Glint(angle: -2.5 + 3 * Motion.smoother(breath), strength: swell)) }
        case .listening:
            // He draws his light in, opens towards you, and waits: the whirl now winds inwards.
            let awake = still ? 0 : 1 - Motion.smoother((quiet - 5) / 2)
            let arrive = still ? 0 : Motion.swell(age / 0.9)
            tint = RGBA.mix(base, .white, 0.22)
            p.radius = 1.06 + 0.035 * arrive; p.light = 0.96; p.core = 1.25 + 0.08 * awake * sin(t * 2.4)
            p.gather = still ? 0 : 0.7 * hump(age, rise: 0.22, fall: 0.35)
            p.inward = max(awake, lively ? 0.6 : 0)
        case .working:
            let act = still ? 0 : 1 - Motion.smoother((quiet - 17) / 3)
            p.radius = 1 + 0.025 * act * Motion.noise(t * 1.7, seed: 1)
            p.light = 0.9 + 0.1 * act + 0.06 * act * Motion.noise(t * 3.1, seed: 2)
            p.core = 1 + 0.12 * act * Motion.noise(t * 4.3, seed: 3)
            p.fast = act; p.race = act; p.sparks = 0.9 * act
            if lively { p.slow = 0.6 * (1 - act); p.drift = 0.5 * (1 - act) }
        case .needsYou:
            // Each ripple is a call of the whole ball: its light gathers into the heart, then lets go.
            tint = RGBA.mix(base, MoodColor.needsYou, 0.9)
            p.light = 1.1; p.core = 1.1
            if lively { p.slow = 0.5 }
            if !still, let local = call(age).local {
                var gather = 0.0, release = 0.0
                for ripple in ripples {
                    let since = local - ripple.at
                    gather += ripple.strength * hump(since + 0.22, rise: 0.22, fall: 0.09)
                    release += ripple.strength * surge(since, rise: 0.1, fall: 0.55)
                    if since >= 0, since < rippleLife { p.rings.append(Ring(progress: since / rippleLife, strength: ripple.strength, color: tint)) }
                }
                p.radius = 1 - 0.05 * gather + 0.08 * release
                p.light = 1.1 - 0.12 * gather + 0.2 * release
                p.core = 1.1 + 0.2 * gather + 0.3 * release
                p.gather = gather; p.bloom = release
                p.fast = 0.5 * release
            }
        case .done:
            tint = RGBA.mix(base, MoodColor.done, 0.88)
            p.radius = 0.96; p.light = 0.92
            if !still {
                // Anticipation: he draws in and the whirl winds back. Release: a burst. Then a long settle.
                let gather = hump(age, rise: 0.3, fall: 0.1)
                let release = surge(age - 0.3, rise: 0.12, fall: 1.2), flash = surge(age - 0.3, rise: 0.08, fall: 0.7)
                p.radius = 0.96 - 0.08 * gather + 0.22 * release - 0.015 * Motion.swell((age - 1.1) / 1.0)
                p.light = 0.92 - 0.1 * gather + 0.5 * flash
                p.core = 1 + 0.35 * gather + 0.6 * flash
                p.gather = gather; p.bloom = flash
                p.lag = 0.22 * (Motion.smooth((age - 0.3) / 0.15) - Motion.smooth(age / 0.3))
                p.fast = 1 - Motion.smoother((age - 0.4) / 0.9)
                p.slow = Motion.smoother((age - 0.5) / 0.6) * (1 - Motion.smoother((age - 1.2) / 0.9))
                p.race = p.fast; p.drift = 0.8 * p.slow
                for (delay, life, strength) in [(0.31, 1.0, 1.0), (0.6, 1.1, 0.55)] where age >= delay && age < delay + life {
                    p.rings.append(Ring(progress: (age - delay) / life, strength: strength, color: tint))
                }
                if age >= 0.3, age < 1.3 { p.bursts.append(Burst(progress: age - 0.3, strength: 1)) }
                let polish = (age - 1.35) / 0.85
                if polish > 0, polish < 1 { p.glints.append(Glint(angle: -2.5 + 3 * Motion.smoother(polish), strength: Motion.swell(polish))) }
            }
        case .failed:
            tint = RGBA.mix(base, MoodColor.failed, 0.92)
            p.radius = 0.8; p.light = 0.55; p.core = 0.6
            if !still {
                // A flare, then he falters twice: the light sags, the whirl loses its pace, he dips and is caught.
                let fall = Motion.smoother((age - 0.3) / 1.3)
                let flare = surge(age - 0.12, rise: 0.16, fall: 0.6)
                let first = (age - 0.45) / 0.5, second = (age - 1.0) / 0.6
                let sag = Motion.swell(first), sagAgain = Motion.swell(second)
                p.radius = Motion.mix(1, 0.8, fall) + 0.06 * flare - 0.03 * sag
                p.light = Motion.mix(1, 0.55, fall) + 0.45 * flare - 0.22 * sag - 0.1 * sagAgain
                p.core = Motion.mix(1, 0.6, fall) + 0.35 * flare - 0.2 * sag - 0.08 * sagAgain
                p.drop = 0.1 * sag + 0.05 * sagAgain
                p.lag = -(0.85 * 0.5 * swept(first) + 0.7 * 0.6 * swept(second)) * (1 - Motion.smooth((age - 1.9) / 0.3))
                p.fast = 1 - Motion.smoother((age - 0.35) / 0.5)
                p.slow = Motion.smoother((age - 0.4) / 0.4) * (1 - Motion.smoother((age - 1.1) / 0.8))
                p.race = p.fast; p.drift = p.slow
            }
        case .sleep:
            let breath = still ? 0 : Motion.window(t, period: 13, length: 3).progress.map(Motion.swell) ?? 0
            tint = RGBA.mix(base, RGBA(0.42, 0.48, 0.86), 0.5)
            p.radius = 0.62 + 0.04 * breath; p.light = 0.34 + 0.1 * breath; p.core = 0.55 + 0.08 * breath
            if lively { p.slow = 0.3 }
        case .dance:
            p.light = 0.95
            if !still {
                let joy = Motion.smooth(age / 0.3) * (1 - Motion.smoother((age - 6.9) / 0.8))
                let beat = (age / 0.5).truncatingRemainder(dividingBy: 1) * 0.5
                let kick = Motion.smooth(beat / 0.05) * exp(-beat * 7) * (1 - Motion.smooth((beat - 0.4) / 0.1))
                p.radius = 1 + 0.1 * joy * kick; p.light = 0.95 + 0.2 * joy * kick; p.core = 1 + 0.2 * joy * kick
                p.bloom = 0.5 * joy * kick
                tint = base.shifted(hue: 75 * joy * sin(age * .pi))
                p.sway = 0.5 * joy * sin(age * .pi)
                p.fast = joy; p.race = joy; p.sparks = 0.8 * joy
            }
        }
        if frame.speaking, !still {
            let voice = 0.5 + 0.5 * Motion.noise(t * 7, seed: 9)
            p.core += 0.25 * voice; p.light += 0.08 * voice
        }
        p.calm = max(0, 1 - p.slow - p.fast - p.inward)
        p.tint = tint
        (p.hot, p.edge) = palette(tint)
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
        case .listening: return age < 0.9 ? 0 : until(7, quiet)
        case .working: return until(20, quiet)
        case .needsYou: return call(age).next
        case .done: return until(2.3, age)
        case .failed: return until(2.2, age)
        case .sleep: return Motion.window(frame.time, period: 13, length: 3).next
        case .dance: return until(7.7, age)
        }
    }

    static func icon(size: Double, accent: RGBA?) -> VectorCanvas {
        draw(MascotFrame(time: 2.35, mood: .working, moodStart: -30, stirred: 2, look: MascotLook(form: .whirl, accent: accent)), style: .full, size: size)
    }
}
