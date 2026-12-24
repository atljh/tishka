import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Horizon: an eclipse in each eye. A black sun of a pupil, one burning line round it, and nothing else but what
/// that line lights: the lids from within, and a corona of coals that is out before it reaches them.
///
/// At rest the line is a ring. At work it breaks open into an arc that turns round the sun, and the coals flare
/// where it passes. When he calls, the ring is drawn out into two needles, to the very corners of the eye, between
/// two guards. When something fails it snaps, and a piece of it falls behind the lower lid.
///
/// The arc turns on the frame's clock always, and closes into the ring before it gives way to the one that stands
/// still, so nothing ever jumps. Everything else is a number with a resting place.
enum HorizonForm {
    static let own = RGBA(hex: 0x9B5CFF)
    static let iconGradient: (top: RGBA, bottom: RGBA) = (RGBA(hex: 0x1A0D33), RGBA(hex: 0x050309))
    /// The glow of light that has no hue of its own.
    private static let cool = RGBA(hex: 0x33406E)
    static let blendTime = 0.45
    /// The lids close and open once in a while, slowly: (period, length) in seconds.
    static let blink = (period: 13.0, length: 0.58)
    /// When he is idle the light answers a blink; the two together take this long.
    static let glance = 1.7

    // MARK: Pose

    /// A light running along the ring: how far through its turn it is.
    struct Runner { var progress: Double; var strength: Double }
    /// Light running along the finer lines: how far from the sun it is, 0 at the ring and 1 in the corners of the eye.
    struct Wave { var place: Double; var strength: Double }

    struct Pose {
        /// How far apart this mood holds the lids, and how far a blink has shut them.
        var open = 0.5, shut = 0.0
        /// The light of the lines, and the light that floods the eye.
        var light = 1.0, flare = 0.0
        var tint = RGBA.white, hot = RGBA.white, deep = RGBA.white
        /// The black sun's size.
        var sun = 1.0
        /// How much of the light is in the ring that stands still.
        var held = 1.0
        /// That ring: how far it is drawn out into needles, how far its guards stand off it and have slipped
        /// round (radians), and how far it has broken: 0.4 just snapped, 1 the piece has come to lie.
        var pull = 0.0, ward = 0.0, slip = 0.0, crack = 0.0
        /// The rest of the light is in the arc: how far that has opened, and how far it has swung ahead of the clock (radians).
        var part = 0.0, spin = 0.0
        var runners: [Runner] = [], waves: [Wave] = []

        /// - Parameter blinks: the lids may close over a change of colour; otherwise the light only fades out and in again.
        static func mix(_ parts: [(pose: Pose, weight: Double)], blinks: Bool) -> Pose {
            func add(_ sum: inout RGBA, _ color: RGBA, _ w: Double) { sum = RGBA(sum.r + color.r * w, sum.g + color.g * w, sum.b + color.b * w, 1) }
            var out = Pose(open: 0, light: 0, tint: .clear, hot: .clear, deep: .clear, sun: 0, held: 0)
            var loose = 0.0, turn = (cos: 0.0, sin: 0.0)
            for (p, w) in parts {
                out.open += p.open * w; out.shut += p.shut * w; out.light += p.light * w; out.flare += p.flare * w; out.sun += p.sun * w
                // What a ring looks like counts for as much as there is of it.
                let held = p.held * w, free = (1 - p.held) * w
                out.held += held; loose += free
                out.pull += p.pull * held; out.ward += p.ward * held; out.crack += p.crack * held
                // Half a turn brings the guards back to what they were, so their angles are mixed as if a whole turn were
                // half of one: it does not matter which of the two is meant, and a swing that starts over never shows.
                turn.cos += cos(2 * p.slip) * p.ward * held; turn.sin += sin(2 * p.slip) * p.ward * held
                out.part += p.part * free; out.spin += p.spin * w
                out.runners += p.runners.map { Runner(progress: $0.progress, strength: $0.strength * w) }
                out.waves += p.waves.map { Wave(place: $0.place, strength: $0.strength * w) }
            }
            if out.held > 0 { out.pull /= out.held; out.ward /= out.held; out.crack /= out.held }
            out.slip = atan2(turn.sin, turn.cos) / 2
            if loose > 0 { out.part /= loose }
            // The ring breaks open, it does not dissolve: the arc takes over its light while it is still closed, and only
            // then opens. On the way back it closes first.
            let free = 1 - out.held
            out.part *= Motion.smooth((free - 0.35) / 0.65); out.held = 1 - Motion.smooth(free / 0.35)

            // Neighbours melt into one another, but two colours far apart would meet in mud. So over such a change the lids
            // close, he keeps the old colour until they are shut, and it gives way to the new one while the light is out.
            func chroma(_ c: RGBA) -> Double { max(c.r, c.g, c.b) - min(c.r, c.g, c.b) }
            var over = 0.0
            for (i, a) in parts.enumerated() {
                for b in parts.dropFirst(i + 1) {
                    let whole = (chroma(a.pose.tint) + chroma(b.pose.tint)) / 2, left = chroma(.mix(a.pose.tint, b.pose.tint, 0.5))
                    over = max(over, Motion.smooth((whole - 1.6 * left) / (0.6 * left + 0.001)) * Motion.smooth(a.weight * b.weight / 0.16))
                }
            }
            let sum = parts.reduce(0) { $0 + pow($1.weight, 8) }
            for (p, w) in parts {
                let quick = pow(w, 8) / sum, k = Motion.mix(w, quick, over)
                add(&out.tint, p.tint, k); add(&out.hot, p.hot, k); add(&out.deep, p.deep, k)
            }
            if blinks { out.shut = 1 - (1 - out.shut) * (1 - over) } else { out.light *= 1 - over }
            // The light goes out more slowly than the colour changes: gone and back within one frame, it would flicker.
            let most = (parts.map { pow($0.weight, 3) }.max() ?? 0) / parts.reduce(0) { $0 + pow($1.weight, 3) }
            out.light *= 1 - 0.9 * over * Motion.smooth((1 - most) * 2)
            return out
        }
    }

    // MARK: Colour

    /// One colour gives three. `hot` is where the line burns: reds and yellows go towards orange-white, the rest only
    /// paler. `deep` is what the glow is made of: darker and purer, so that glows add up to more colour and not to pink.
    static func palette(_ tint: RGBA) -> (hot: RGBA, deep: RGBA) {
        let high = max(tint.r, tint.g, tint.b), span = high - min(tint.r, tint.g, tint.b)
        var hue = 0.0   // -180…180, red at 0
        if span > 1e-9 {
            hue = 60 * (high == tint.r ? (tint.g - tint.b) / span : high == tint.g ? (tint.b - tint.r) / span + 2 : (tint.r - tint.g) / span + 4)
            if hue > 180 { hue -= 360 }
        }
        // 1 from crimson to yellow, 0 from green to violet, smooth in between: a colour that changes never flips.
        let warm = Motion.smooth((hue + 40) / 25) * (1 - Motion.smooth((hue - 60) / 25))
        let hot = tint.shifted(hue: warm * (40 - hue) * 0.75, saturation: Motion.mix(0.4, 0.85, warm), brightness: 1.25)
        let deep = tint.shifted(hue: -warm * min(16, hue * 0.6), saturation: 1.3, brightness: 0.56)
        // A colour with no hue of its own glows cool.
        let pale = 1 - Motion.smooth((high > 0 ? span / high : 0) / 0.3)
        return (hot, RGBA.mix(deep, cool, pale))
    }

    // MARK: Moods

    /// When he needs you he calls in bursts, then waits. After a minute, only now and then.
    /// - Returns: seconds into the burst while one runs, and seconds until the next one starts (0 while one runs).
    static func call(_ age: Double) -> (local: Double?, next: Double) {
        let cycle = 2.6, length = 1.6
        func calls(_ n: Int) -> Bool { n < 23 || n % 4 == 0 }
        let n = Int((age / cycle).rounded(.down)), local = age - Double(n) * cycle
        if calls(n), local < length { return (local, 0) }
        var next = n + 1
        while !calls(next) { next += 1 }
        return (nil, Double(next) * cycle - age)
    }

    /// 0 → 1 → 0: up quickly over `rise`, down gently over `fall`, exactly nothing before and after.
    private static func surge(_ x: Double, rise: Double, fall: Double) -> Double {
        x <= 0 ? 0 : Motion.smooth(x / rise) * (1 - Motion.smoother((x - rise) / fall))
    }

    /// Light that runs along the finer lines wave after wave, each for `seconds`, two at a time.
    private static func flow(_ t: Double, seconds: Double, strength: Double, inward: Bool = false) -> [Wave] {
        strength <= 0 ? [] : [t / seconds, t / seconds + 0.5].map { beat in
            let u = beat - beat.rounded(.down), run = Motion.smooth(u)
            return Wave(place: inward ? 1 - run : run, strength: strength * Motion.swell(u))
        }
    }

    static func pose(_ span: MoodSpan, _ frame: MascotFrame) -> Pose {
        let t = frame.time, age = max(0, t - span.start), quiet = max(0, t - span.stirred)
        let base = frame.look.accent ?? own
        let still = frame.reducedMotion, lively = frame.lively && !still
        let wink = still ? 0 : Motion.window(t, period: blink.period, length: blink.length).progress.map(Motion.swell) ?? 0
        var p = Pose(), tint = base
        switch span.mood {
        case .idle:
            p.open = 0.5; p.shut = wink; p.light = 0.9
            // As the lids lift from a blink, a little light runs out over the lines.
            if !still, let u = Motion.window(t, period: blink.period, length: glance).progress, u > 0.18 {
                p.waves = [Wave(place: Motion.smooth((u - 0.18) / 0.82), strength: 0.6 * Motion.swell((u - 0.18) / 0.82))]
            }
        case .listening:
            // The lids lift, the sun widens, and light runs in along the lines from the corners of the eye: he takes you in.
            p.open = 0.62; p.shut = wink; p.sun = 1.12; p.light = 0.95
            p.waves = flow(t, seconds: 1.7, strength: still ? 0 : 0.8 * (1 - Motion.smoother((quiet - 5) / 2)), inward: true)
        case .working:
            // Every stir goes through him as a surge: the light flares and runs out along the lines, the arc swings ahead.
            let act = still ? 0 : 1 - Motion.smoother((quiet - 17) / 3), push = act * surge(quiet, rise: 0.14, fall: 0.9)
            p.open = 0.6 + 0.055 * act; p.shut = wink; p.sun = 0.94
            p.light = 0.9 + 0.2 * act + 0.06 * act * Motion.noise(t * 2.6, seed: 2) + 0.25 * push; p.flare = 0.3 * push
            p.spin = 0.6 * act * surge(quiet, rise: 0.4, fall: 1.5)
            if push > 0 { p.waves = [Wave(place: Motion.easeOut(quiet, power: 2), strength: push)] }
            // The arc closes into a ring, and only then hands its light to the ring that stands still.
            p.held = 1 - Motion.smooth(act / 0.25); p.part = act
        case .needsYou:
            tint = RGBA.mix(base, MoodColor.needsYou, 0.94)
            p.open = 0.76; p.light = 1; p.sun = 0.94; p.pull = 1; p.ward = 1; p.flare = 0.12
            if !still, let local = call(age).local {
                // The needles draw in, the guards swing half a turn, stop, and the light breaks out between them; then once more.
                let first = local - 0.4, second = local - 0.86
                // The first time there is nothing to draw in yet: the ring is round, and the guards come off it.
                let drawn = (age < 1 ? 1 : Motion.smoother(local / 0.24)) * (1 - Motion.spring(first, frequency: 2.6, damping: 0.5))
                p.ward = Motion.smooth(age / 0.35)
                let flash = surge(first, rise: 0.07, fall: 0.75) + 0.75 * surge(second, rise: 0.08, fall: 0.65)
                p.pull = 1 - 0.94 * drawn + 0.05 * surge(second, rise: 0.08, fall: 0.5)
                p.slip = local < 0.42 ? .pi * Motion.smoother(local / 0.42) : 0
                p.flare = 0.12 + flash; p.light = 1 + 0.15 * flash; p.open = 0.76 + 0.06 * flash
                for shot in [first, second] where shot > 0 && shot < 0.7 {
                    p.waves.append(Wave(place: Motion.easeOut(shot / 0.7, power: 2), strength: Motion.swell(shot / 0.7)))
                }
            }
        case .done:
            tint = RGBA.mix(base, MoodColor.done, 0.92)
            p.open = 0.52; p.light = 0.9
            if !still {
                // The ring closes, one light runs round it, and the lids rest a moment.
                let lit = age - 0.28, flash = surge(lit, rise: 0.14, fall: 0.9)
                p.flare = 0.5 * flash; p.light = 0.9 + 0.2 * flash
                p.open = 0.52 + 0.13 * flash - 0.3 * Motion.swell((lit - 1.05) / 0.95)
                if lit > 0, lit < 1.1 {
                    p.waves = [Wave(place: Motion.smooth(lit), strength: 0.8 * Motion.swell(lit))]
                    p.runners.append(Runner(progress: lit / 1.1, strength: 1))
                }
            }
        case .failed:
            tint = RGBA.mix(base, MoodColor.failed, 0.94)
            p.open = 0.5; p.light = 0.6; p.crack = 1
            if !still {
                // A flare; then all at once the ring breaks, and the lids wince; the light gutters and sinks.
                let flare = surge(age, rise: 0.09, fall: 0.6), fall = Motion.smoother((age - 0.5) / 1.1)
                let gutter = Motion.swell((age - 0.6) / 0.22) + 0.7 * Motion.swell((age - 0.95) / 0.3)
                p.flare = 0.7 * flare; p.crack = 0.4 * Motion.smooth((age - 0.45) / 0.07) + 0.6 * Motion.smooth((age - 0.5) / 0.8)
                p.shut = 0.3 * surge(age - 0.44, rise: 0.06, fall: 0.3)
                p.light = Motion.mix(1, p.light, fall) + 0.2 * flare - 0.25 * gutter
                p.open = Motion.mix(0.66, p.open, fall)
            }
        case .sleep:
            let breath = still ? 0 : Motion.window(t, period: lively ? 5 : 13, length: lively ? 5 : 3).progress.map(Motion.swell) ?? 0
            p.open = 0; p.light = 0.7 + 0.3 * breath
        case .dance:
            p.open = 0.74; p.light = 0.95; p.ward = 1; p.pull = 0.3
            if !still {
                // On each beat the needles strike out and draw in, and then, round a round ring, the guards swing half a turn.
                let joy = Motion.smooth(age / 0.3) * (1 - Motion.smoother((age - 6.9) / 0.8))
                let beat = (age / 0.5).truncatingRemainder(dividingBy: 1) * 0.5
                let kick = joy * Motion.smooth(beat / 0.07) * (1 - Motion.smoother((beat - 0.07) / 0.2))
                if age >= 0.5, age < 6.5 { p.slip = .pi * Motion.smooth((beat - 0.22) / 0.26) }
                p.pull = 0.3 * (1 - joy) + kick; p.flare = 0.5 * kick; p.light = 0.95 + 0.15 * kick
                p.waves = [Wave(place: beat / 0.5, strength: joy * Motion.swell(beat / 0.5))]
            }
        }
        if lively { p.waves += flow(t, seconds: 6, strength: 0.45) }
        if frame.speaking, !still {
            // The light follows the voice, and runs out with it.
            let voice = Motion.clamp(0.5 + 0.7 * Motion.noise(t * 6, seed: 9))
            p.light += 0.15 * voice; p.flare += 0.5 * voice; p.pull += 0.3 * voice * voice
            p.waves += flow(t, seconds: 0.9, strength: 0.4 + 0.6 * voice)
        }
        p.tint = tint
        (p.hot, p.deep) = palette(tint)
        return p
    }

    static func stillFor(_ frame: MascotFrame) -> TimeInterval {
        let age = frame.time - frame.moodStart, quiet = frame.time - frame.stirred
        if age < blendTime { return 0 }
        if frame.reducedMotion { return .infinity }
        if frame.lively || frame.speaking { return 0 }
        let nextBlink = Motion.window(frame.time, period: blink.period, length: blink.length).next
        func until(_ end: Double, _ value: Double, then rest: TimeInterval = .infinity) -> TimeInterval { value < end ? 0 : rest }
        switch frame.mood {
        case .idle: return Motion.window(frame.time, period: blink.period, length: glance).next
        case .listening: return until(7, quiet, then: nextBlink)
        case .working: return until(20, quiet, then: nextBlink)
        case .needsYou: return call(age).next
        case .done: return until(2.3, age)
        case .failed: return until(1.6, age)
        case .sleep: return Motion.window(frame.time, period: 13, length: 3).next
        case .dance: return until(7.7, age)
        }
    }

    /// The mark: one eye, in his own colour, at the height of a call.
    static func icon(size: Double, accent: RGBA?) -> VectorCanvas {
        var canvas = VectorCanvas(), mark = Pose(open: 0.8, flare: 0.5, tint: accent ?? own, pull: 1, ward: 1)
        (mark.hot, mark.deep) = palette(mark.tint)
        Eye(mark, time: 0, side: 1, center: CGPoint(x: size / 2, y: size / 2), size: size * 0.9).draw(on: &canvas)
        return canvas
    }
}
