import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A pattern of the user's own for the eyes of the Gaze: one third of it, in a box 300 wide with the pupil in the middle,
/// is set three times round.
public struct IrisPattern: Sendable, Equatable {
    /// At rest, and while there is work to do.
    let rest: VectorPath, awake: VectorPath

    /// nil when `rest` is not path data. When `awake` is not, the pattern stays as it is at rest.
    /// A pattern is a few hundred numbers; a whole drawing is not taken: it would be drawn six times in every frame.
    public init?(rest: String, awake: String = "") {
        guard rest.utf8.count + awake.utf8.count < 20_000, let first = VectorPath(svg: rest), !first.isEmpty else { return nil }
        let second = VectorPath(svg: awake) ?? first
        self.rest = first
        self.awake = second.isEmpty ? first : second
    }

    /// What lies on an iris of this radius, `k` of the way from rest to awake: one shape that flows from the one into the
    /// other where they are built alike, and otherwise the two of them, one fading as the other comes.
    func laid(_ k: Double, turn: Double, radius: Double) -> [(path: VectorPath, share: Double)] {
        let parts: [(VectorPath, Double)] = VectorPath.mix(rest, awake, k).map { [($0, 1)] } ?? [(rest, 1 - k), (awake, k)]
        let small = Affine.translation(-150, -150).then(.scale(radius / 150, radius / 150))
        return parts.filter { $0.1 > 0 }.map { part, share in
            let whole = VectorPath { path in
                for n in 0..<3 { path.addPath(part.applying(small.then(.rotation(turn + Double(n) * PatternedGaze.third)))) }
            }
            return (whole, share)
        }
    }
}

/// The Gaze in a pattern of the user's own. The iris keeps its colour whatever happens; what he has to say is in the light
/// round it.
///
/// The pattern looks the same after a third of a turn. So it may turn as long as it likes and still come to rest exactly as
/// it lay before: every movement here ends on a whole number of thirds.
enum PatternedGaze {
    static let own = RGBA(hex: 0xC30000)
    static let third = 2 * Double.pi / 3
    /// How fast it turns at work, radians a second.
    static let speed = 1.7
    static let blendTime = 0.45
    static let blink = (period: 9.5, slow: 1.9, quick: 0.42)

    // MARK: Pose

    struct Pose {
        /// How far the lids are apart, 0…1, and how far a blink has closed them again.
        var open = 1.0, blink = 0.0
        /// How much of the second pattern there is.
        var awake = 0.0
        var turn = 0.0
        /// How bright the iris is, 1 as drawn; and how much light breaks out of it.
        var heat = 1.0, flare = 0.0
        var pupil = 1.0
        /// How far its light has gone out, from the pupil outwards.
        var gone = 0.0
        /// The light round the iris: a colour times its strength.
        var aura = RGBA.black
    }

    static func pose(in frame: MascotFrame) -> Pose {
        let shows = frame.spans.map(\.shown)
        var out = Pose(open: 0, heat: 0, pupil: 0)
        for part in frame.blend(over: blendTime) {
            let p = pose(part.span, frame), w = part.weight
            out.open += p.open * w; out.blink += p.blink * w; out.awake += p.awake * w
            out.heat += p.heat * w; out.flare += p.flare * w; out.pupil += p.pupil * w; out.gone += p.gone * w
            out.aura = RGBA(out.aura.r + p.aura.r * w, out.aura.g + p.aura.g * w, out.aura.b + p.aura.b * w)
            // Turns are mixed as the short way between two pictures: each counted from the whole third nearest to where it
            // stood when the next mood began to show, or, if that came before its own turn was whole, when it did.
            let shown = part.span.shown, next = shows.first { $0 > shown } ?? frame.time
            let from = turn(part.span, frame, at: next - shown < blendTime ? shown : next)
            out.turn += (turn(part.span, frame, at: frame.time) - (from / third).rounded() * third) * w
        }
        return out
    }

    // MARK: Turning

    /// Turning on the frame's clock until `stop`, then braking for three seconds to a whole third.
    private static func wheel(_ t: Double, stop: Double) -> Double {
        guard t > stop else { return speed * t }
        let length = 3.0, reach = speed * length, from = speed * stop
        let to = ((from + reach / 2) / third).rounded() * third
        let u = min((t - stop) / length, 1), v = u * u
        return from + reach * (u - 2 * v + v * u) + (to - from) * (3 * v - 2 * v * u)
    }

    /// How far a mood has turned the pattern by `t`. It counts on and never starts over, or two moods could not be mixed.
    private static func turn(_ span: MoodSpan, _ frame: MascotFrame, at t: Double) -> Double {
        if frame.reducedMotion { return 0 }
        let age = max(0, t - span.start), quiet = max(0, t - span.stirred)
        let idle = frame.lively ? 0.35 * t : 0
        switch span.mood {
        case .listening: return idle
        case .idle:
            // With every slow breath a third of a turn, behind the lids.
            let breath = (t / blink.period).rounded(.down)
            return idle + third * (breath + Motion.smoother((t - breath * blink.period) / blink.slow))
        case .working:
            // Every stir throws it on by a third; the first moment by two.
            return wheel(t, stop: frame.lively ? .infinity : span.stirred + 17) + third * Motion.smoother(quiet / 0.9) + third * Motion.smoother(age / 1.1)
        case .needsYou:
            let call = call(age)
            return idle + 2 * third * (Double(call.number) + Motion.smoother(call.local / 1.5))
        case .done: return idle + 2 * third * Motion.easeOut(age / 1.8)
        case .failed: return -third * Motion.easeOut(age / 1.6)
        case .sleep: return 0
        case .dance:
            let beat = min(age, 7.5) / 0.5, whole = beat.rounded(.down)
            return third * (whole + Motion.smoother((beat - whole) / 0.7))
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
    /// - Returns: which burst was the last, seconds since it began, and seconds until the next one begins (0 while one runs).
    private static func call(_ age: Double) -> (number: Int, local: Double, next: Double) {
        let cycle = 2.5, length = 1.6
        func calls(_ n: Int) -> Bool { n < 23 || n % 4 == 0 }
        var n = Int((age / cycle).rounded(.down)), next = n + 1
        while !calls(n) { n -= 1 }
        while !calls(next) { next += 1 }
        let local = age - Double(n) * cycle
        return (n, local, local < length ? 0 : Double(next) * cycle - age)
    }

    private static func pose(_ span: MoodSpan, _ frame: MascotFrame) -> Pose {
        let t = frame.time, age = max(0, t - span.start), quiet = max(0, t - span.stirred), still = frame.reducedMotion
        var p = Pose(), light = frame.look.accent ?? own, glow = 0.5
        func quickBlink() -> Double { still ? 0 : Motion.window(t, period: blink.period, length: blink.quick).progress.map(lids) ?? 0 }
        switch span.mood {
        case .idle:
            let breath = still ? nil : Motion.window(t, period: blink.period, length: blink.slow).progress
            p.open = 0.84; p.blink = breath.map { lids(($0 - 0.2) / 0.6) } ?? 0
        case .listening:
            let awake = still ? 0 : (1 - Motion.smoother((quiet - 5) / 2)) * Motion.smoother(age / 0.5)
            p.open = 0.92; p.pupil = 1.25 + 0.08 * awake * sin(t * 2.6); p.blink = quickBlink(); glow = 0.6
        case .working:
            let act = still ? 1 : 1 - Motion.smoother((quiet - 17) / 3), push = still ? 0 : surge(quiet, rise: 0.16, fall: 0.9)
            p.awake = 1; p.open = 0.86 + 0.06 * act + 0.08 * push; p.blink = quickBlink()
            p.heat = 1.06 + 0.06 * act + 0.2 * push; p.flare = 0.6 * push; glow = 0.55 + 0.15 * act + 0.3 * push
        case .needsYou:
            light = MoodColor.needsYou; p.awake = 1; p.open = 0.95; p.heat = 1.08; glow = 0.85
            if still { p.open = 1; p.flare = 0.5; glow = 1 } else {
                let local = call(age).local, burst = max(surge(local - 0.15, rise: 0.12, fall: 0.62), 0.85 * surge(local - 0.7, rise: 0.12, fall: 0.75))
                p.open = 0.95 + 0.05 * burst; p.heat = 1.08 + 0.25 * burst; p.flare = burst; glow = 0.85 + 0.15 * burst
            }
        case .done:
            light = MoodColor.done; p.open = 0.8; glow = 0.8
            if !still {
                let flash = surge(age - 0.2, rise: 0.16, fall: 0.9)
                p.awake = 1 - Motion.smoother((age - 0.1) / 0.9); p.heat = 1 + 0.2 * flash; p.flare = 0.7 * flash; glow = 0.8 + 0.2 * flash
                p.blink = 0.5 * Motion.swell((age - 1.1) / 1)
            }
        case .failed:
            light = MoodColor.failed; p.open = 0.74; p.heat = 0.95; p.gone = 1; glow = 0.45
            if !still {
                let since = age - 0.4
                p.awake = 1 - Motion.smoother(since / 0.9); p.open = Motion.mix(1, 0.74, Motion.smoother(since / 1.4))
                p.gone = Motion.smooth(since / 0.6); p.flare = Motion.smooth(age / 0.3) * (1 - Motion.smooth(since / 0.3))
                p.heat = 1.2 - 0.25 * Motion.smooth(since / 0.6); glow = Motion.mix(0.9, 0.45, Motion.smooth(since / 0.7))
            }
        case .sleep:
            let breath = still ? 0 : Motion.window(t, period: 13, length: 3).progress.map(Motion.swell) ?? 0
            p.open = 0; p.heat = 0.7 + 0.4 * breath; glow = 0.5
        case .dance:
            p.awake = 1; p.open = 0.95
            if !still {
                // On every beat it jumps on by a third, and from one pattern to the other.
                let joy = Motion.smooth(age / 0.3) * (1 - Motion.smoother((age - 6.9) / 0.6)), beat = min(age, 7.5) / 0.5
                let whole = beat.rounded(.down), part = Motion.smoother((beat - whole) / 0.7), odd = Int(whole) % 2 == 1
                p.awake = Motion.mix(1, odd ? 1 - part : part, joy)
                let hit = joy * surge((beat - whole) * 0.5, rise: 0.08, fall: 0.36)
                p.heat = 1 + 0.25 * hit; p.flare = 0.8 * hit; glow = 0.6 + 0.4 * hit
            }
        }
        if frame.speaking, !still {   // the light follows his voice
            let voice = 0.5 + 0.5 * Motion.noise(t * 7, seed: 9)
            p.heat += 0.2 * voice; p.flare += 0.6 * voice; glow += 0.3 * voice
        }
        p.aura = RGBA(light.r * glow, light.g * glow, light.b * glow)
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

    // MARK: Drawing

    static func draw(_ frame: MascotFrame, _ pattern: IrisPattern, size: Double) -> VectorCanvas {
        var canvas = VectorCanvas()
        guard size > 1 else { return canvas }
        let pose = pose(in: frame), tint = frame.look.accent ?? own
        for side in [-1.0, 1.0] {
            let place = Affine.translation((size * (1 + side * 0.5)).rounded(), (size * 0.5).rounded())
            canvas.with(transform: Affine.scale(size, size).then(place)) { eye(&$0, pose, pattern, tint, side: side, size: size) }
        }
        return canvas
    }

    static func icon(size: Double, accent: RGBA?, _ pattern: IrisPattern) -> VectorCanvas {
        var canvas = VectorCanvas(), pose = Pose()
        let tint = accent ?? own
        pose.awake = 1; pose.heat = 1.2; pose.flare = 0.5; pose.aura = RGBA(tint.r, tint.g, tint.b)
        canvas.with(transform: Affine.scale(size, size).then(.translation(0.5 * size, 0.5 * size))) { eye(&$0, pose, pattern, tint, side: 1, size: 24) }
        return canvas
    }

    /// The opening between the lids: `roomy` 0 in the island, where nothing but the iris fits, and 1 where there is room for
    /// a whole eye. `side` is -1 for the one whose nose is to its right.
    private static func opening(_ open: Double, _ roomy: Double, side: Double) -> VectorPath {
        let low = Motion.mix(0.76, 0.41, roomy) * open, (w, inner, outer) = corners(roomy), upper = upperLid(open, roomy)
        return VectorPath { path in
            path.move(to: CGPoint(x: -side * w, y: inner))
            path.addCurve(to: CGPoint(x: side * w, y: outer), control1: CGPoint(x: -0.5 * side * w, y: upper.near), control2: CGPoint(x: 0.42 * side * w, y: upper.far))
            path.addCurve(to: CGPoint(x: -side * w, y: inner), control1: CGPoint(x: 0.5 * side * w, y: seam(0.5, roomy) + low),
                          control2: CGPoint(x: -0.42 * side * w, y: seam(-0.42, roomy) + low))
            path.closeSubpath()
        }
    }

    /// How high the upper lid is drawn, towards the nose and away from it: lower at the nose, which makes him stern.
    private static func upperLid(_ open: Double, _ roomy: Double) -> (near: Double, far: Double) {
        let high = Motion.mix(0.78, 0.47, roomy) * open
        return (seam(-0.5, roomy) - 0.72 * high, seam(0.42, roomy) - 1.12 * high)
    }

    /// Where the upper lid is over the middle of the eye.
    private static func lidMiddle(_ open: Double, _ roomy: Double) -> Double {
        let (near, far) = upperLid(open, roomy), (_, inner, outer) = corners(roomy)
        return 0.125 * (inner + outer) + 0.375 * (near + far)
    }

    /// How far the corners of the eye are from its middle, and how high: the one at the nose and the other one.
    private static func corners(_ roomy: Double) -> (w: Double, inner: Double, outer: Double) {
        (Motion.mix(0.64, 0.49, roomy), Motion.mix(0.14, 0.13, roomy), Motion.mix(-0.08, -0.05, roomy))
    }

    /// Where the lids meet, `x` from -1 at the nose to 1.
    private static func seam(_ x: Double, _ roomy: Double) -> Double {
        let (_, inner, outer) = corners(roomy)
        return Motion.mix(inner, outer, (x + 1) / 2)
    }

    private static func disc(_ radius: Double) -> VectorPath { VectorPath { $0.addCircle(center: CGPoint(x: 0, y: 0), radius: radius) } }

    private static func round(_ stops: [GradientStop], to radius: Double, from: Double = 0) -> Paint {
        .radial(stops, center: CGPoint(x: 0, y: 0), startRadius: from, endRadius: radius)
    }

    private static func eye(_ canvas: inout VectorCanvas, _ pose: Pose, _ pattern: IrisPattern, _ tint: RGBA, side: Double, size: Double) {
        let roomy = Motion.smooth((size - 30) / 20), open = pose.open * (1 - pose.blink), px = 1 / size
        let radius = Motion.mix(0.435, 0.30, roomy), strength = max(pose.aura.r, pose.aura.g, pose.aura.b)
        let aura = strength > 0 ? RGBA(pose.aura.r / strength, pose.aura.g / strength, pose.aura.b / strength) : tint
        func shade(_ k: Double) -> RGBA { RGBA(min(tint.r * k, 1), min(tint.g * k, 1), min(tint.b * k, 1)) }

        // The light he throws on the dark round him.
        let reach = 0.5, thrown = Motion.clamp(strength * (0.42 + 0.58 * pose.flare)) * Motion.smooth(open * 1.6) * roomy
        if thrown > 0 {
            let start = radius / reach
            let dark = [GradientStop(aura.opacity(0), at: 0.72 * start), GradientStop(aura.opacity(0.35 * thrown), at: 0.9 * start)]
            canvas.fill(disc(reach), round(dark + (0...5).map { n in
                let u = Double(n) / 5
                return GradientStop(aura.opacity(thrown * pow(1 - u, 1.7)), at: start + (1 - start) * u)
            }, to: reach))
        }
        if open > 0.01 {
            canvas.with(clip: opening(open, roomy, side: side)) { canvas in
                if roomy > 0 {   // the white of the eye, as dark as the night it looks out of
                    let near = shade(0.55 * pose.heat * (1 - 0.7 * pose.gone))
                    canvas.fill(disc(0.5), round([GradientStop(near.opacity(roomy), at: 0.5), GradientStop(near.opacity(0.35 * roomy), at: 0.8), GradientStop(near.opacity(0.12 * roomy), at: 1)], to: 0.5))
                }
                iris(&canvas, pose, pattern, tint, radius: radius, aura: aura, strength: strength, px: px)
                if roomy > 0 {   // in the shadow of the lid
                    let top = lidMiddle(open, roomy), dark = RGBA.black
                    canvas.fill(disc(0.5), .linear([GradientStop(dark.opacity(0.75 * roomy), at: 0), GradientStop(dark.opacity(0.28 * roomy), at: 0.4), GradientStop(dark.opacity(0), at: 1)],
                                                   from: CGPoint(x: 0, y: top), to: CGPoint(x: 0.03 * side, y: top + 0.17)))
                }
            }
        }
        // Shut, he is one line of light.
        let shut = Motion.smooth(1 - 3 * open)
        if shut > 0 {
            let w = Motion.mix(0.40, 0.42, roomy), (_, inner, outer) = corners(roomy)
            let line = VectorPath { path in
                path.move(to: CGPoint(x: -side * w, y: 0.8 * inner))
                path.addQuadCurve(to: CGPoint(x: side * w, y: 0.8 * outer), control: CGPoint(x: 0, y: Motion.mix(0.08, 0.03, roomy)))
            }
            let color = shade(1.15 * pose.heat).opacity(shut), ends = CGPoint(x: -side * w, y: 0), other = CGPoint(x: side * w, y: 0)
            let paint = Paint.linear([GradientStop(color.opacity(0), at: 0), GradientStop(color, at: 0.3), GradientStop(color, at: 0.7), GradientStop(color.opacity(0), at: 1)], from: ends, to: other)
            canvas.with(blur: max(0.025, px), blend: .plusLighter) { $0.stroke(line, paint, width: max(0.05, 2 * px)) }
            canvas.stroke(line, paint, width: max(0.022, px))
        }
    }

    private static func iris(_ canvas: inout VectorCanvas, _ pose: Pose, _ pattern: IrisPattern, _ tint: RGBA, radius: Double, aura: RGBA, strength: Double, px: Double) {
        let red = radius * 0.94
        func shade(_ k: Double) -> RGBA { RGBA(min(tint.r * k, 1), min(tint.g * k, 1), min(tint.b * k, 1)) }
        // What is left of the light at this distance from the pupil, 0…1.
        func left(_ u: Double) -> Double { 1 - pose.gone * (0.88 - 0.42 * Motion.smooth((u - 0.45) / 0.55)) }
        // The ring of light he speaks with, just outside the black rim.
        canvas.with(blur: max(0.012, 0.4 * px), blend: .plusLighter) { $0.stroke(disc(radius), aura.opacity(Motion.clamp(strength)), width: max(0.03, 1.5 * px)) }
        canvas.fill(disc(radius), .black)
        let stops = [(0.0, 0.52), (0.28, 0.76), (0.5, 1.0), (0.75, 0.93), (1.0, 0.82)]
        canvas.fill(disc(red), round(stops.map { GradientStop(shade($0.1 * pose.heat * left($0.0)), at: $0.0) }, to: red))
        if pose.flare > 0 {   // it burns
            let hot = tint.shifted(hue: 14, saturation: 0.95, brightness: 1.35)
            canvas.with(blend: .plusLighter) {
                $0.fill(disc(red), round([GradientStop(hot.opacity(0), at: 0.15), GradientStop(hot.opacity(0.5 * Motion.clamp(pose.flare)), at: 0.55), GradientStop(hot.opacity(0.15 * Motion.clamp(pose.flare)), at: 1)], to: red))
            }
        }
        for (path, share) in pattern.laid(pose.awake, turn: pose.turn, radius: radius) { canvas.fill(path, RGBA.black.opacity(share)) }
        canvas.fill(disc(radius * 0.19 * pose.pupil), .black)
    }
}
