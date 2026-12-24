import Foundation

/// Horizon: an eclipse in each eye. A black sun of a pupil, one burning line round it, and nothing else but what
/// that line lights: the lids from within, and a little of the iris.
///
/// At rest the line is a ring. At work it parts into arcs that glide against one another on radii of their own.
/// When he calls the arcs stop as two guards over and under the sun, and between them the ring is drawn out
/// into two needles, to the very corners of the eye.
///
/// The gliding arcs turn on the frame's clock always, and close into the ring before they give way to the one
/// that stands still, so nothing ever jumps. Everything else is a number with a resting place.
enum HorizonForm {
    static let own = RGBA(hex: 0x9B5CFF)
    static let iconGradient: (top: RGBA, bottom: RGBA) = (RGBA(hex: 0x24124A), RGBA(hex: 0x07040F))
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
        /// round (radians), and how far its halves have broken apart.
        var pull = 0.0, ward = 0.0, slip = 0.0, crack = 0.0
        /// The rest of the light: arcs, and how far they have parted.
        var part = 0.0
        var runners: [Runner] = [], waves: [Wave] = []

        static func mix(_ parts: [(pose: Pose, weight: Double)]) -> Pose {
            func add(_ sum: inout RGBA, _ color: RGBA, _ w: Double) { sum = RGBA(sum.r + color.r * w, sum.g + color.g * w, sum.b + color.b * w, 1) }
            var out = Pose(open: 0, light: 0, tint: .clear, hot: .clear, deep: .clear, sun: 0, held: 0)
            var loose = 0.0, turn = (cos: 0.0, sin: 0.0)
            for (p, w) in parts {
                out.open += p.open * w; out.shut += p.shut * w; out.light += p.light * w; out.flare += p.flare * w; out.sun += p.sun * w
                add(&out.tint, p.tint, w); add(&out.hot, p.hot, w); add(&out.deep, p.deep, w)
                // What a ring looks like counts for as much as there is of it.
                let held = p.held * w, free = (1 - p.held) * w
                out.held += held; loose += free
                out.pull += p.pull * held; out.ward += p.ward * held; out.crack += p.crack * held
                // Half a turn brings the guards back to what they were, so their angles are mixed as if a whole turn were
                // half of one: it does not matter which of the two is meant, and a swing that starts over never shows.
                turn.cos += cos(2 * p.slip) * p.ward * held; turn.sin += sin(2 * p.slip) * p.ward * held
                out.part += p.part * free
                out.runners += p.runners.map { Runner(progress: $0.progress, strength: $0.strength * w) }
                out.waves += p.waves.map { Wave(place: $0.place, strength: $0.strength * w) }
            }
            if out.held > 0 { out.pull /= out.held; out.ward /= out.held; out.crack /= out.held }
            out.slip = atan2(turn.sin, turn.cos) / 2
            if loose > 0 { out.part /= loose }
            // Two colours far apart would meet in mud. Light does not: between one and the other it burns silver and low.
            func chroma(_ c: RGBA) -> Double { max(c.r, c.g, c.b) - min(c.r, c.g, c.b) }
            let lost = Motion.clamp(1.6 * (parts.reduce(0) { $0 + $1.weight * chroma($1.pose.tint) } - chroma(out.tint)))
            out.tint = RGBA.mix(out.tint, .white, 0.75 * lost); out.hot = RGBA.mix(out.hot, .white, 0.85 * lost); out.deep = RGBA.mix(out.deep, cool, 0.75 * lost)
            out.light *= 1 - 0.35 * lost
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
            p.open = 0.7; p.shut = wink; p.sun = 1.12; p.light = 0.95
            p.waves = flow(t, seconds: 1.7, strength: still ? 0 : 0.8 * (1 - Motion.smoother((quiet - 5) / 2)), inward: true)
        case .working:
            let act = still ? 0 : 1 - Motion.smoother((quiet - 17) / 3)
            p.open = 0.64; p.shut = wink; p.light = 0.9 + 0.2 * act + 0.06 * act * Motion.noise(t * 2.6, seed: 2)
            p.sun = 0.94
            // The arcs close into one ring, and only then hand their light to the ring that stands still.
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
                let flash = surge(age - 0.1, rise: 0.12, fall: 0.9)
                p.flare = 0.5 * flash; p.light = 0.9 + 0.2 * flash
                p.open = 0.52 + 0.2 * flash - 0.3 * Motion.swell((age - 1.15) / 0.95)
                if age > 0.1, age < 1.1 { p.waves = [Wave(place: Motion.smooth(age - 0.1), strength: 0.8 * Motion.swell(age - 0.1))] }
                if age >= 0.15, age < 1.25 { p.runners.append(Runner(progress: (age - 0.15) / 1.1, strength: 1)) }
            }
        case .failed:
            tint = RGBA.mix(base, MoodColor.failed, 0.94)
            p.open = 0.5; p.light = 0.6; p.crack = 1
            if !still {
                // A flare; the ring breaks at its seams, the halves slip; the light gutters and sinks.
                let flare = surge(age, rise: 0.09, fall: 0.6), fall = Motion.smoother((age - 0.3) / 1.2)
                let gutter = Motion.swell((age - 0.55) / 0.22) + 0.7 * Motion.swell((age - 0.92) / 0.3)
                p.flare = 0.7 * flare; p.crack = Motion.smoother((age - 0.3) / 0.3) * 0.8 + 0.2 * fall
                p.light = Motion.mix(1, p.light, fall) + 0.2 * flare - 0.32 * gutter
                p.open = Motion.mix(0.74, p.open, fall)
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
                tint = base.shifted(hue: 55 * joy * sin(age * .pi))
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
        case .done: return until(2.1, age)
        case .failed: return until(1.5, age)
        case .sleep: return Motion.window(frame.time, period: 13, length: 3).next
        case .dance: return until(7.7, age)
        }
    }

    /// The mark itself, in his own colour, at the height of a call.
    static func icon(size: Double, accent: RGBA?) -> VectorCanvas {
        var mark = Pose(open: 0.85, flare: 0.5, tint: accent ?? own, pull: 1, ward: 1)
        (mark.hot, mark.deep) = palette(mark.tint)
        return draw(mark, time: 0, size: size)
    }
}
