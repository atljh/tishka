import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Gaze: two eyes in the dark, each iris a coal, black at its rim and burning round the pupil.
///
/// A ring of ink lies close round the pupil and holds the light in. When he is busy it splits into two arms that turn
/// like a storm seen from above, and the light pours out between them; when he calls, they wind into the pupil; when he
/// rests, they close again. A ring looks the same however it is turned, so the storm can turn on the frame's clock
/// all the time: closing the ring is what stops it, and nothing ever jumps.
enum GazeForm {
    static let own = RGBA(hex: 0xE5283C)
    static let iconGradient: (top: RGBA, bottom: RGBA) = (RGBA(hex: 0x4A1220), RGBA(hex: 0x0F0407))
    static let blendTime = 0.45
    /// How fast the storm turns, radians a second.
    static let turn = 2.6
    /// Now and then the lids close and open: slowly, with a breath of light, when he rests; quickly when he is at work.
    static let blink = (period: 9.5, slow: 1.9, quick: 0.42)

    // MARK: Colour

    /// What one colour gives as it heats up, from ink to the palest heart of the fire. `glow` is the light it throws.
    struct Ember {
        var ink = RGBA.black, deep = RGBA.black, body = RGBA.black, glow = RGBA.black, hot = RGBA.black, pale = RGBA.black

        init() {}

        /// The hotter, the nearer to gold (red mixed with white would turn pink); the deeper, the further from it.
        init(_ tint: RGBA) {
            let high = max(tint.r, tint.g, tint.b), span = high - min(tint.r, tint.g, tint.b)
            var hue = 0.0
            if span > 1e-9 {
                hue = high == tint.r ? (tint.g - tint.b) / span : high == tint.g ? (tint.b - tint.r) / span + 2 : (tint.r - tint.g) / span + 4
            }
            let way = (46 - hue * 60).remainder(dividingBy: 360)   // to gold, -180…180
            let near = Motion.clamp((180 - abs(way)) / 30)         // no turn at all for the colour opposite it, where the way flips over
            let up = 24 * Motion.clamp(way / 40, -1, 1) * near
            let down = (way > 0 ? Motion.mix(-28, -8, Motion.clamp(way / 40)) : Motion.mix(-28, 14, Motion.clamp(-way / 50))) * near
            let light = max(0.3 * tint.r + 0.59 * tint.g + 0.11 * tint.b, 0.1).squareRoot()   // a bright colour starts darker
            ink = tint.shifted(hue: down, saturation: 1.3, brightness: 0.03)
            deep = tint.shifted(hue: down, saturation: 1.3, brightness: 0.19 / light)
            body = tint.shifted(hue: 0.1 * up + 0.25 * down, saturation: 1.16, brightness: Motion.mix(0.6, 0.92, Motion.clamp(span / max(high, 0.01) / 0.3)))
            glow = tint.shifted(hue: 0.5 * up + 0.7 * down, saturation: 1.18, brightness: 1.25)
            hot = RGBA.mix(tint.shifted(hue: up, saturation: 1.08, brightness: 1.25), .white, 0.03 + 0.6 * max(0, light - 0.68))
            pale = RGBA.mix(tint.shifted(hue: 1.8 * up, saturation: 0.75, brightness: 1.3), .white, 0.15)
        }

        /// The colour of the coal at this heat: 0 is ink, 1 the heart of the fire.
        func at(_ heat: Double) -> RGBA {
            let h = Motion.clamp(heat)
            if h < 0.3 { return .mix(ink, deep, h / 0.3) }
            if h < 0.62 { return .mix(deep, body, (h - 0.3) / 0.32) }
            if h < 0.86 { return .mix(body, hot, (h - 0.62) / 0.24) }
            return .mix(hot, pale, (h - 0.86) / 0.14)
        }

        mutating func add(_ other: Ember, _ w: Double) {
            func sum(_ a: inout RGBA, _ b: RGBA) { a = RGBA(a.r + b.r * w, a.g + b.g * w, a.b + b.b * w) }
            sum(&ink, other.ink); sum(&deep, other.deep); sum(&body, other.body)
            sum(&glow, other.glow); sum(&hot, other.hot); sum(&pale, other.pale)
        }
    }

    // MARK: Pose

    struct Pose {
        /// How far the lids are apart, 0…1, and how far a blink has closed them again.
        var open = 0.8, blink = 0.0
        /// How far the upper lid presses down towards the nose: 0 calm, 1 hard.
        var stern = 0.5
        /// How hot the coal burns, and how much light floods the eye and leaves it.
        var heat = 0.8, flare = 0.0
        var ember = Ember()
        /// The pupil's radius, in box heights.
        var pupil = 0.08
        /// How far the ring has opened into arms, and how far those have wound into the pupil.
        var gap = 0.0, reach = 0.0
        /// How far the storm has run ahead of its clock, radians.
        var spin = 0.0
        /// The light running along the fibres: outwards, and in to the pupil.
        var run = 0.0, gather = 0.0
        /// A light running once round the ring: how far it is, and how bright.
        var lap = 0.0, lapLight = 0.0
        /// How far a shard of the broken eye has slipped, and the fire along the crack.
        var slip = 0.0, crack = 0.0
        var shake = 0.0

        static func mix(_ parts: [(pose: Pose, weight: Double)], blinks: Bool) -> Pose {
            var out = Pose(open: 0, stern: 0, heat: 0, pupil: 0), plain = Ember()
            let sum = parts.reduce(0) { $0 + pow($1.weight, 3) }
            for (p, w) in parts {
                out.open += p.open * w; out.blink += p.blink * w; out.stern += p.stern * w
                out.heat += p.heat * w; out.flare += p.flare * w; out.pupil += p.pupil * w
                out.gap += p.gap * w; out.reach += p.reach * w; out.spin += p.spin * w
                out.run += p.run * w; out.gather += p.gather * w
                out.lap += p.lap * w; out.lapLight += p.lapLight * w
                out.slip += p.slip * w; out.crack += p.crack * w; out.shake += p.shake * w
                out.ember.add(p.ember, pow(w, 3) / sum); plain.add(p.ember, w)
            }
            // Two colours far apart would meet in mud: the lids close over it, and he looks at you again in the new one.
            func chroma(_ c: RGBA) -> Double { max(c.r, c.g, c.b) - min(c.r, c.g, c.b) }
            let lost = parts.reduce(0) { $0 + $1.weight * chroma($1.pose.ember.body) } - chroma(plain.body)
            if blinks { out.blink = 1 - (1 - out.blink) * (1 - Motion.smooth(lost / 0.3)) }
            return out
        }
    }

    // MARK: Moods

    /// 0 → 1 → 0: up quickly over `rise`, down gently over `fall`, exactly nothing before and after.
    private static func surge(_ x: Double, rise: Double, fall: Double) -> Double {
        x <= 0 ? 0 : Motion.smooth(x / rise) * (1 - Motion.smoother((x - rise) / fall))
    }

    /// How far the lids are shut at `x` (0…1) of a blink: down faster than up.
    private static func lids(_ x: Double) -> Double { Motion.smoother(x / 0.4) * (1 - Motion.smoother((x - 0.46) / 0.54)) }

    /// When he needs you he calls in bursts, then waits. After a minute, only now and then.
    /// - Returns: seconds since the last burst began, and seconds until the next one begins (0 while one runs).
    private static func call(_ age: Double) -> (local: Double, next: Double) {
        let cycle = 2.5, length = 1.6
        func calls(_ n: Int) -> Bool { n < 23 || n % 4 == 0 }
        var n = Int((age / cycle).rounded(.down)), next = n + 1
        while !calls(n) { n -= 1 }
        while !calls(next) { next += 1 }
        let local = age - Double(n) * cycle
        return (local, local < length ? 0 : Double(next) * cycle - age)
    }

    static func pose(_ span: MoodSpan, _ frame: MascotFrame) -> Pose {
        let t = frame.time, age = max(0, t - span.start), quiet = max(0, t - span.stirred), still = frame.reducedMotion
        var p = Pose(), tint = frame.look.accent ?? own
        func quickBlink() -> Double {
            still ? 0 : Motion.window(t, period: blink.period, length: blink.quick).progress.map(lids) ?? 0
        }
        switch span.mood {
        case .idle:
            let breath = still ? nil : Motion.window(t, period: blink.period, length: blink.slow).progress
            p.open = 0.68; p.stern = 0.55; p.heat = 0.8 + 0.1 * (breath.map(Motion.swell) ?? 0)
            p.blink = breath.map { lids(($0 - 0.2) / 0.6) } ?? 0
        case .listening:
            // The lids lift, the pupil widens and the light runs in to it: he is all attention.
            let awake = still ? 0 : (1 - Motion.smoother((quiet - 5) / 2)) * Motion.smoother(age / 0.5)
            p.open = 0.86; p.stern = 0.3; p.blink = quickBlink(); p.heat = 0.9
            p.pupil = 0.1 + 0.007 * awake * sin(t * 2.6); p.gather = awake
        case .working:
            // The ring splits and the storm turns while there is something to do. Every stir goes through it as a surge.
            let act = still ? 1 : (1 - Motion.smoother((quiet - 17) / 3)) * Motion.smoother(age / 0.7)
            let push = still ? 0 : act * surge(quiet, rise: 0.16, fall: 0.9)
            p.open = 0.8 + 0.16 * act; p.stern = 0.85; p.blink = quickBlink(); p.pupil = 0.075
            p.heat = 0.84 + 0.1 * act + 0.1 * push; p.flare = 0.5 * push
            p.gap = act; p.reach = 0.4 * act
            p.spin = still ? 0 : -0.8 * (1 - Motion.smoother(age / 1.1))
        case .needsYou:
            tint = MoodColor.needsYou
            p.open = 0.78; p.stern = 1; p.pupil = 0.072; p.heat = 0.82
            if still { p.open = 1; p.gap = 1; p.reach = 1 } else {
                // The lids fly up, the storm breaks out and winds into the pupil, light floods the eye twice, and it closes again.
                let local = call(age).local
                let storm = Motion.smoother(local / 0.32) * (1 - Motion.smoother((local - 1) / 0.6))
                let pulse = max(Motion.swell(local / 0.62), 0.8 * Motion.swell((local - 0.46) / 0.66))
                p.open = 0.78 + 0.22 * storm; p.gap = storm; p.reach = storm
                p.heat = 0.82 + 0.16 * pulse; p.flare = pulse; p.pupil = 0.072 - 0.008 * storm
                // It lags, then whirls ahead of its clock, and is taken back while the ring is closed and nobody can see it.
                p.spin = 2 * Motion.smoother((local - 0.05) / 1.45) * (1 - Motion.smoother((local - 1.6) / 0.9)) - 1
            }
        case .done:
            // The storm shuts, a light runs once round the ring, and the lids rest a moment: satisfied.
            tint = MoodColor.done
            p.open = 0.74; p.stern = 0.3; p.heat = 0.82
            if !still {
                let flash = surge(age - 0.22, rise: 0.14, fall: 0.9)
                p.heat = 0.82 + 0.26 * flash; p.flare = flash
                p.lap = Motion.smoother((age - 0.3) / 0.95); p.lapLight = Motion.swell((age - 0.3) / 0.95)
                p.blink = 0.45 * Motion.swell((age - 1.05) / 1.05)
            }
        case .failed:
            // A flare, then something breaks: a shard of the eye slips, and the fire sinks.
            tint = MoodColor.failed
            p.open = 0.76; p.stern = 0.8; p.heat = 0.58; p.slip = 1; p.crack = 0.7
            if !still {
                let since = age - 0.5, fall = Motion.smoother(since / 1.5)
                p.open = Motion.mix(1, 0.76, fall); p.stern = Motion.mix(1, 0.8, fall)
                p.heat = Motion.mix(0.95, 0.58, fall) + 0.2 * surge(age - 0.1, rise: 0.2, fall: 0.6) - 0.14 * Motion.swell((since - 0.35) / 0.4)
                p.flare = 0.9 * surge(age - 0.3, rise: 0.2, fall: 0.6)
                p.slip = Motion.smooth(since / 0.09) + 0.25 * Motion.swell(since / 0.4)
                p.crack = Motion.smooth(since / 0.06) * Motion.mix(1.3, 0.7, fall)
                p.shake = since > 0 ? sin(since * 2 * .pi * 9) * exp(-since * 7) * (1 - Motion.smooth((since - 0.5) / 0.3)) : 0
            }
        case .sleep:
            let breath = still ? 0 : Motion.window(t, period: 13, length: 3).progress.map(Motion.swell) ?? 0
            p.open = 0; p.heat = 0.62 + 0.25 * breath
        case .dance:
            p.heat = 0.88
            if !still {
                // On every beat the storm jumps on, the light burns up and the lids nod to it.
                let joy = Motion.smooth(age / 0.3) * (1 - Motion.smoother((age - 6.9) / 0.8))
                let beat = (age / 0.5).truncatingRemainder(dividingBy: 1)
                let hit = joy * Motion.smooth(beat / 0.12) * (1 - Motion.smoother((beat - 0.12) / 0.7))
                p.open = 0.8 + 0.15 * joy - 0.1 * hit; p.heat = 0.88 + 0.14 * hit; p.flare = 0.7 * hit
                p.gap = joy; p.reach = 0.35 * hit
                p.spin = joy * turn * 0.5 * (Motion.easeOut(beat / 0.75) - beat)
            }
        }
        p.run = p.gap
        if frame.lively, !still {   // never quite at rest
            p.run = max(p.run, 0.45); p.heat += 0.04 * Motion.noise(t * 0.7, seed: 4); p.pupil += 0.004 * Motion.noise(t * 0.5, seed: 5)
        }
        if frame.speaking, !still {   // the light follows his voice
            let voice = 0.5 + 0.5 * Motion.noise(t * 7, seed: 9)
            p.heat += 0.18 * voice; p.flare += 0.7 * voice; p.pupil += 0.01 * voice
        }
        p.ember = Ember(tint)
        return p
    }

    static func stillFor(_ frame: MascotFrame) -> TimeInterval {
        let age = frame.time - frame.moodStart, quiet = frame.time - frame.stirred
        if age < blendTime { return 0 }
        if frame.reducedMotion { return .infinity }
        if frame.lively || frame.speaking { return 0 }
        func nextBlink(_ length: Double) -> TimeInterval { Motion.window(frame.time, period: blink.period, length: length).next }
        switch frame.mood {
        case .idle: return nextBlink(blink.slow)
        case .listening: return quiet < 7 ? 0 : nextBlink(blink.quick)
        case .working: return quiet < 20 ? 0 : nextBlink(blink.quick)
        case .needsYou: return call(age).next
        case .done: return age < 2.1 ? 0 : .infinity
        case .failed: return age < 2 ? 0 : .infinity
        case .sleep: return Motion.window(frame.time, period: 13, length: 3).next
        case .dance: return age < 7.7 ? 0 : .infinity
        }
    }
}
