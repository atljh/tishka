import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Gaze: two eyes in the dark, each iris a coal, black at its rim and burning round the pupil, and the pupil alive.
///
/// At rest it is round and deep. When there is something to do it draws together into an upright blade of darkness, and
/// the light it has squeezed out runs through the fibres: the narrower the blade, the hotter its edges. When something
/// fails it bursts wide open, and the light goes out from the middle.
///
/// The light in the fibres runs on the frame's clock always, and a mood only says how much of it shows; everything else
/// is a number with a resting place. So nothing ever jumps.
enum GazeForm {
    static let own = RGBA(hex: 0xE5283C)
    static let iconGradient: (top: RGBA, bottom: RGBA) = (RGBA(hex: 0x4A1220), RGBA(hex: 0x0F0407))
    /// How long the lids and the colour take from one mood to the next, and how long the pupil does: it is the quicker.
    static let blendTime = 0.45, quickTime = 0.24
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
            let down = (way > 0 ? Motion.mix(-28, -1, Motion.clamp(way / 40)) : Motion.mix(-28, 14, Motion.clamp(-way / 50))) * near
            let light = max(0.3 * tint.r + 0.59 * tint.g + 0.11 * tint.b, 0.1).squareRoot()   // a bright colour starts darker
            ink = tint.shifted(hue: down, saturation: 1.3, brightness: 0.03)
            deep = tint.shifted(hue: down, saturation: 1.3, brightness: 0.19 / light)
            let bright = Motion.clamp((light - 0.62) / 0.26)   // and has further to go: yellow comes up through amber
            body = tint.shifted(hue: 0.25 * up + (0.25 + 0.3 * bright) * down, saturation: 1.16, brightness: Motion.mix(0.6, 0.92 - 0.22 * bright, Motion.clamp(span / max(high, 0.01) / 0.3)))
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

    /// The hole in the iris: half its width and half its height, in box heights, and how much of a blade it is: 0 round,
    /// 1 sharp at both ends.
    struct Pupil { var width = 0.086, height = 0.098, blade = 0.12 }
    /// Light on its way from the pupil to the rim: how far it has come, 0…1, and how bright it is.
    struct Wave { var place: Double, strength: Double }

    struct Pose {
        /// How far the lids are apart, 0…1, and how far a blink has closed them again.
        var open = 0.8, blink = 0.0
        /// How far the upper lid presses down towards the nose: 0 calm, 1 hard.
        var stern = 0.5
        /// How hot the coal burns, and how much light floods the eye and leaves it.
        var heat = 0.8, flare = 0.0
        var ember = Ember()
        var pupil = Pupil()
        /// The light running along the fibres: outwards, and in to the pupil.
        var run = 0.0, gather = 0.0
        var waves: [Wave] = []
        /// How far the light has gone out, from the pupil outwards, and how much still glows on by itself.
        var gone = 0.0, relic = 0.0

        static func mix(_ parts: [(pose: Pose, weight: Double)], blinks: Bool) -> Pose {
            var out = Pose(open: 0, stern: 0, heat: 0, pupil: Pupil(width: 0, height: 0, blade: 0)), plain = Ember()
            let sum = parts.reduce(0) { $0 + pow($1.weight, 3) }
            for (p, w) in parts {
                out.open += p.open * w; out.blink += p.blink * w; out.stern += p.stern * w
                out.heat += p.heat * w; out.flare += p.flare * w
                out.pupil.width += p.pupil.width * w; out.pupil.height += p.pupil.height * w; out.pupil.blade += p.pupil.blade * w
                out.run += p.run * w; out.gather += p.gather * w
                out.waves += p.waves.map { Wave(place: $0.place, strength: $0.strength * w) }
                out.gone += p.gone * w; out.relic += p.relic * w
                out.ember.add(p.ember, pow(w, 3) / sum); plain.add(p.ember, w)
            }
            // Two colours far apart would meet in mud: the lids close over it, and he looks at you again in the new one.
            func chroma(_ c: RGBA) -> Double { max(c.r, c.g, c.b) - min(c.r, c.g, c.b) }
            let lost = parts.reduce(0) { $0 + $1.weight * chroma($1.pose.ember.body) } - chroma(plain.body)
            if blinks { out.blink = 1 - (1 - out.blink) * (1 - Motion.smooth(lost / 0.3)); out.heat *= 1 - 0.8 * Motion.smooth((lost - 0.1) / 0.3) }
            return out
        }
    }

    /// What shows in this frame. The pupil and the light it lets go are quicker than the lids and the colour.
    static func pose(in frame: MascotFrame) -> Pose {
        func mixed(_ seconds: Double) -> Pose { .mix(frame.blend(over: seconds).map { (pose($0.span, frame), $0.weight) }, blinks: !frame.reducedMotion) }
        var out = mixed(blendTime)
        if !frame.reducedMotion {
            let quick = mixed(quickTime)
            out.pupil = quick.pupil; out.flare = quick.flare; out.waves = quick.waves
        }
        return out
    }

    // MARK: Moods

    /// 0 → 1 → 0: up quickly over `rise`, down gently over `fall`, exactly nothing before and after.
    private static func surge(_ x: Double, rise: Double, fall: Double) -> Double {
        x <= 0 ? 0 : Motion.smooth(x / rise) * (1 - Motion.smoother((x - rise) / fall))
    }

    /// Light let go at 0 that runs out to the rim and past it in `seconds`.
    private static func wave(_ x: Double, seconds: Double, strength: Double = 1) -> [Wave] {
        x <= 0 || x >= seconds ? [] : [Wave(place: 1.25 * Motion.easeOut(x / seconds, power: 1.8), strength: strength * Motion.smooth(x / 0.07) * (1 - Motion.smooth((x / seconds - 0.25) / 0.75)))]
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
            // Behind the lids of a slow blink the pupil widens, and draws in again as the light comes back.
            let breath = still ? nil : Motion.window(t, period: blink.period, length: blink.slow).progress
            p.open = 0.66; p.stern = 0.6; p.heat = 0.84 + 0.1 * (breath.map(Motion.swell) ?? 0)
            p.blink = breath.map { lids(($0 - 0.2) / 0.6) } ?? 0
            let wide = breath.map { Motion.smooth(($0 - 0.2) / 0.3) * (1 - Motion.smoother(($0 - 0.55) / 0.45)) } ?? 0
            p.pupil.width += 0.02 * wide; p.pupil.height += 0.014 * wide
        case .listening:
            // The lids lift, the pupil grows wide and round and the light runs in to it: he is all attention.
            let awake = still ? 0 : (1 - Motion.smoother((quiet - 5) / 2)) * Motion.smoother(age / 0.5)
            let breath = 0.006 * awake * sin(t * 2.6)
            p.open = 0.84; p.stern = 0.35; p.blink = quickBlink(); p.heat = 0.88
            p.pupil = Pupil(width: 0.125 + breath, height: 0.128 + breath, blade: 0); p.gather = still ? 0.5 : awake
        case .working:
            // A blade from the first moment. Every stir makes it thinner still, and light goes out from it.
            let act = still ? 1 : 1 - Motion.smoother((quiet - 17) / 3)
            let push = still ? 0 : surge(quiet, rise: 0.16, fall: 0.9)
            p.open = 0.76 + 0.09 * act; p.stern = 0.85; p.blink = quickBlink()
            p.heat = 0.86 + 0.06 * act + 0.06 * push; p.flare = 0.55 * push
            p.pupil = Pupil(width: Motion.mix(0.045, 0.0165 + (still ? 0 : 0.003 * sin(t * 1.9)) - 0.007 * push, act), height: Motion.mix(0.15, 0.205, act), blade: Motion.mix(0.6, 1, act))
            p.run = act; p.gather = 0.4 * act   // light runs out along the fibres, and some of it back
            if !still { p.waves = wave(quiet, seconds: 0.9) }
        case .needsYou:
            tint = MoodColor.needsYou
            p.open = 0.84; p.stern = 1; p.heat = 0.9
            p.pupil = Pupil(width: 0.017, height: 0.21, blade: 1)
            if still { p.open = 1; p.flare = 0.6 } else {
                // The blade snaps thin, the lids fly up and light breaks out to the corners of the eye; then once more.
                let local = call(age).local, first = local - 0.3, second = local - 0.76
                let burst = max(surge(first, rise: 0.1, fall: 0.62), 0.85 * surge(second, rise: 0.1, fall: 0.7))
                let wide = Motion.smoother(local / 0.3) * (1 - Motion.smoother((local - 0.95) / 0.65))
                p.open = 0.84 + 0.16 * wide; p.heat = 0.9 + 0.12 * burst; p.flare = burst
                p.pupil.width = 0.017 - 0.008 * wide
                p.waves = wave(first, seconds: 0.7) + wave(second, seconds: 0.7)
            }
        case .done:
            // The blade lets go, light washes out of it, and the lids rest a moment: satisfied.
            tint = MoodColor.done
            p.open = 0.72; p.stern = 0.4; p.heat = 0.82
            if !still {
                let since = age - 0.42, ease = Motion.smoother(since / 0.55), flash = surge(since, rise: 0.14, fall: 0.85)
                p.pupil = Pupil(width: Motion.mix(0.0165, 0.086, ease), height: Motion.mix(0.205, 0.098, ease), blade: Motion.mix(1, 0.12, ease))
                p.heat = 0.82 + 0.18 * flash; p.flare = 0.8 * flash; p.waves = wave(since, seconds: 0.9)
                p.blink = 0.5 * Motion.swell((age - 1.1) / 1)
            }
        case .failed:
            // The blade clenches and the light flares; then it bursts wide open, and the light goes out from the middle.
            tint = MoodColor.failed
            p.open = 0.74; p.stern = 0.7; p.heat = 0.8; p.gone = 1; p.relic = 1
            p.pupil = Pupil(width: 0.185, height: 0.185, blade: 0)
            if !still {
                let since = age - 0.48, fall = Motion.smoother(since / 1.4), snap = Motion.smooth(since / 0.08), sag = Motion.swell(since / 0.5)
                p.open = Motion.mix(1, 0.74, fall); p.stern = Motion.mix(1, 0.7, fall)
                p.pupil = Pupil(width: Motion.mix(0.01, 0.185, snap) + 0.016 * sag, height: Motion.mix(0.205, 0.185, snap) + 0.016 * sag, blade: 1 - snap)
                p.flare = 0.8 * Motion.smooth(age / 0.4) * (1 - Motion.smooth(since / 0.3))
                p.heat = 0.92 - 0.12 * fall
                p.gone = Motion.smooth(since / 0.5)
                p.relic = Motion.smooth(since / 0.3) * (1 - 0.45 * Motion.swell((since - 0.5) / 0.4) - 0.3 * Motion.swell((since - 0.95) / 0.35))
            }
        case .sleep:
            let breath = still ? 0 : Motion.window(t, period: 13, length: 3).progress.map(Motion.swell) ?? 0
            p.open = 0; p.heat = 0.62 + 0.25 * breath
        case .dance:
            p.heat = 0.88; p.open = 0.8
            if !still {
                // On every beat the blade snaps shut and the light burns up, and between them it lets go.
                let joy = Motion.smooth(age / 0.3) * (1 - Motion.smoother((age - 6.9) / 0.8))
                let beat = (age / 0.5).truncatingRemainder(dividingBy: 1)
                let hit = joy * Motion.smooth(beat / 0.14) * (1 - Motion.smoother((beat - 0.2) / 0.75))
                p.open = 0.8 + 0.15 * joy - 0.08 * hit; p.heat = 0.88 + 0.1 * hit; p.flare = 0.7 * hit
                p.pupil = Pupil(width: Motion.mix(0.086, 0.014, hit), height: Motion.mix(0.098, 0.2, hit), blade: Motion.mix(0.12, 1, hit))
                p.run = joy
                tint = tint.shifted(hue: 1.5 * joy * (1 - cos(age * .pi)))
            }
        }
        if frame.lively, !still {   // never quite at rest
            p.run = max(p.run, 0.45); p.heat += 0.04 * Motion.noise(t * 0.7, seed: 4); p.pupil.width *= 1 + 0.06 * Motion.noise(t * 0.5, seed: 5)
        }
        if frame.speaking, !still {   // the light follows his voice
            let voice = 0.5 + 0.5 * Motion.noise(t * 7, seed: 9)
            p.heat += 0.14 * voice; p.flare += 0.6 * voice; p.run = max(p.run, 0.7)
        }
        p.ember = Ember(tint)
        return p
    }

    static func stillFor(_ frame: MascotFrame) -> TimeInterval {
        if frame.look.iris != nil { return PatternedGaze.stillFor(frame) }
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
