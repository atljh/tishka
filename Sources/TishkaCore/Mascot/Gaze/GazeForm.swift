import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Gaze: two eyes in the dark. Nothing is drawn but what glows: two irises, cut by lids you never see.
///
/// Each iris carries a dark ring round the pupil. When he is busy the ring breaks into two arms that turn,
/// like a storm seen from above; when he rests they close into the ring again. A ring looks the same however
/// it is turned, so the arms can turn on the frame's clock always: closing them is what stops them,
/// and nothing ever jumps.
enum GazeForm {
    static let own = RGBA(hex: 0x9B5CFF)
    static let iconGradient: (top: RGBA, bottom: RGBA) = (RGBA(hex: 0x24124A), RGBA(hex: 0x07040F))
    static let blendTime = 0.45
    /// The lids close and open once in a while: (period, length) in seconds.
    static let blink = (period: 8.5, length: 0.36)
    /// How fast the arms turn, radians a second.
    static let turns = (slow: 0.9, fast: 3.9)

    // MARK: Pose

    struct Sweep { var progress: Double; var strength: Double }

    struct Pose {
        /// How far the lids are apart, 0…1.
        var open = 0.5
        var light = 1.0, flare = 0.0
        var tint = RGBA.white
        /// The pupil's radius, as a share of the iris.
        var pupil = 0.27
        /// The pattern is always one ring in all: how much of it turns slowly, turns fast, or does not turn,
        /// and how far each of those has opened into arms.
        var slow = 0.0, slowGap = 0.0, fast = 0.0, fastGap = 0.0, fixed = 0.0, fixedGap = 0.0
        /// Arms grown long, their tails winding in to the pupil.
        var reach = 0.0
        /// The fibres of the iris wound up.
        var wind = 0.0
        /// The pieces of a broken ring sagging.
        var droop = 0.0
        var shake = 0.0
        var sweeps: [Sweep] = []

        static func mix(_ parts: [(pose: Pose, weight: Double)]) -> Pose {
            var out = Pose(open: 0, light: 0, tint: .clear, pupil: 0)
            for (p, w) in parts {
                out.open += p.open * w; out.light += p.light * w; out.flare += p.flare * w; out.pupil += p.pupil * w
                out.tint = RGBA(out.tint.r + p.tint.r * w, out.tint.g + p.tint.g * w, out.tint.b + p.tint.b * w, 1)
                out.slow += p.slow * w; out.slowGap += p.slowGap * w; out.fast += p.fast * w; out.fastGap += p.fastGap * w
                out.fixed += p.fixed * w; out.fixedGap += p.fixedGap * w
                out.reach += p.reach * w; out.wind += p.wind * w; out.droop += p.droop * w; out.shake += p.shake * w
                out.sweeps += p.sweeps.map { Sweep(progress: $0.progress, strength: $0.strength * w) }
            }
            return out
        }
    }

    /// When he needs you he calls in bursts, then waits. After a minute, only now and then.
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
        let lids = still ? 1 : 1 - (Motion.window(t, period: blink.period, length: blink.length).progress.map(Motion.swell) ?? 0)
        var p = Pose(tint: base)
        switch span.mood {
        case .idle:
            p.open = 0.5 * lids; p.light = 0.9
            p.slow = 1; p.slowGap = lively ? 0.6 : 0
        case .listening:
            // The lids lift, the pupil widens, the ring opens and turns slowly: he is all attention.
            let awake = still ? 0 : (1 - Motion.smoother((quiet - 5) / 2)) * Motion.smoother(age / 0.5)
            p.open = 0.84 * lids; p.pupil = 0.34; p.tint = RGBA.mix(base, .white, 0.12)
            p.slow = 1; p.slowGap = max(0.8 * awake, lively ? 0.6 : 0); p.wind = 0.3 * awake
        case .working:
            let act = still ? 0 : (1 - Motion.smoother((quiet - 17) / 3)) * Motion.smoother(age / 0.6)
            p.open = 0.6 * lids; p.pupil = 0.23
            p.light = 0.96 + 0.05 * act + 0.04 * act * Motion.noise(t * 2.6, seed: 2)
            p.fast = lively ? act : 1; p.fastGap = act; p.wind = act
            p.slow = lively ? 1 - act : 0; p.slowGap = lively ? 0.6 * (1 - act) : 0
        case .needsYou:
            p.tint = RGBA.mix(base, MoodColor.needsYou, 0.92); p.open = 0.94; p.light = 1.05; p.pupil = 0.2; p.fast = 1
            if !still, let local = call(age).local {
                // The ring opens into the storm, its arms reach the pupil, the light swells twice, and it closes.
                let surge = Motion.smoother(local / 0.3) * (1 - Motion.smoother((local - 0.95) / 0.6))
                let pulse = max(Motion.swell(local / 0.6), 0.7 * Motion.swell((local - 0.4) / 0.6))
                p.fastGap = surge; p.reach = surge; p.wind = surge
                p.light = 1.05 + 0.2 * pulse; p.flare = pulse; p.pupil = 0.2 - 0.04 * surge
            }
        case .done:
            p.tint = RGBA.mix(base, MoodColor.done, 0.9); p.open = 0.54; p.light = 0.95; p.fast = 1
            if !still {
                // The arms close into the ring (the blend does that), a light runs once round it, the lids rest a moment.
                let flash = Motion.easeOut(age / 0.1) * (1 - Motion.smoother((age - 0.1) / 0.8))
                p.light = 0.95 + 0.3 * flash; p.flare = 0.8 * flash
                p.open = 0.54 + 0.26 * flash - 0.42 * Motion.swell((age - 0.85) / 1.05)
                if age >= 0.2, age < 1.15 { p.sweeps.append(Sweep(progress: (age - 0.2) / 0.95, strength: 1)) }
            }
        case .failed:
            p.tint = RGBA.mix(base, MoodColor.failed, 0.92)
            p.open = 0.3; p.light = 0.5; p.pupil = 0.3; p.fixed = 1; p.fixedGap = 1; p.droop = 1
            if !still {
                let flare = Motion.easeOut(age / 0.07) * (1 - Motion.smoother((age - 0.07) / 0.8))
                let fall = Motion.smoother(age / 1.4)
                p.light = Motion.mix(1, 0.5, fall) + 0.4 * flare; p.flare = flare
                p.open = Motion.mix(0.86, 0.3, fall)
                // The ring is whole while the blend closes it; only then does it crack, so the crack starts from a ring.
                if age < 0.5 { p.fast = 1; p.fixed = 0; p.fixedGap = 0; p.droop = 0 } else {
                    let crack = Motion.smoother((age - 0.5) / 0.75)
                    p.fixedGap = crack; p.droop = crack
                }
                p.shake = (1 - Motion.smoother((age - 0.6) / 0.6)) * sin(age * 2 * .pi * 8) * exp(-age * 3)
            }
        case .sleep:
            let breath = still ? 0 : Motion.window(t, period: 13, length: 3).progress.map(Motion.swell) ?? 0
            p.open = 0; p.light = 0.4 + 0.16 * breath; p.slow = 1
            p.tint = RGBA.mix(base, RGBA(0.45, 0.45, 0.72), 0.35)
        case .dance:
            p.open = 0.72; p.light = 0.95; p.fast = 1
            if !still {
                let joy = Motion.smooth(age / 0.3) * (1 - Motion.smoother((age - 6.9) / 0.8))
                let beat = (age / 0.5).truncatingRemainder(dividingBy: 1) * 0.5
                let kick = Motion.smooth(beat / 0.05) * exp(-beat * 7) * (1 - Motion.smooth((beat - 0.4) / 0.1))
                p.fastGap = joy; p.reach = 0.7 * joy * kick; p.wind = joy
                p.open = 0.72 - 0.12 * joy * kick; p.light = 0.95 + 0.2 * joy * kick
                p.tint = RGBA.mix(base, RGBA(hex: 0xFF6BA8), joy * (0.5 - 0.5 * cos(age * .pi)))
            }
        }
        if frame.speaking, !still {
            let voice = 0.5 + 0.5 * Motion.noise(t * 7, seed: 9)
            p.light += 0.14 * voice; p.pupil += 0.03 * voice
        }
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
        case .idle: return nextBlink
        case .listening: return until(7, quiet, then: nextBlink)
        case .working: return until(20, quiet, then: nextBlink)
        case .needsYou: return call(age).next
        case .done: return until(1.9, age)
        case .failed: return until(1.4, age)
        case .sleep: return Motion.window(frame.time, period: 13, length: 3).next
        case .dance: return until(7.7, age)
        }
    }

    // MARK: Drawing

    static func draw(_ frame: MascotFrame, style: MascotStyle, size: Double) -> VectorCanvas {
        var canvas = VectorCanvas()
        guard size > 1 else { return canvas }
        let pose = Pose.mix(frame.blend(over: blendTime).map { (Self.pose($0.span, frame), $0.weight) })
        for side in [-1.0, 1.0] {
            eye(&canvas, pose, time: frame.time, center: CGPoint(x: size * (1 + side * 0.53) + pose.shake * size * 0.02, y: size * 0.5),
                side: side, s: size, rich: style == .full && size >= 48)
        }
        return canvas
    }

    private static func hue(_ c: RGBA) -> Double? {
        let high = max(c.r, c.g, c.b), span = high - min(c.r, c.g, c.b)
        guard span > 0.05 else { return nil }
        let h = (high == c.r ? (c.g - c.b) / span : high == c.g ? (c.b - c.r) / span + 2 : (c.r - c.g) / span + 4) * 60
        return h < 0 ? h + 360 : h
    }

    /// One eye. `side` is -1 for the left one and 1 for the right: they mirror each other, the turning included.
    private static func eye(_ canvas: inout VectorCanvas, _ pose: Pose, time: Double, center: CGPoint, side: Double, s: Double, rich: Bool) {
        let cx = Double(center.x), cy = Double(center.y)
        let tint = pose.tint, light = pose.light, glow = min(light, 1.3), open = Motion.clamp(pose.open)
        // One colour gives three: reds and yellows deepen towards red, the rest towards violet; the pattern is a near-black of it.
        let angle = hue(tint), warm = angle.map { $0 < 75 || $0 > 325 } ?? false
        let turn = warm ? (angle! > 180 ? min(360 - angle!, 14) * 0.6 : -min(angle!, 14) * 0.6) : 22
        let hot = RGBA.mix(RGBA.mix(tint, RGBA(hex: 0xFFB070), warm ? 0.28 : 0), .white, warm ? 0.2 : 0.4)
        let deep = tint.shifted(hue: turn, saturation: 1.15, brightness: 0.5)
        let ink = RGBA.mix(.black, deep, 0.14)
        func stop(_ color: RGBA, _ alpha: Double, _ at: Double) -> GradientStop {
            GradientStop(RGBA(color.r, color.g, color.b, Motion.clamp(alpha)), at: at)
        }
        func disc(_ c: CGPoint, _ radius: Double) -> VectorPath { VectorPath { $0.addCircle(center: c, radius: radius) } }
        func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

        // The lids. The corner by the nose sits lower than the outer one; the upper lid is the heavy one.
        let ri = s * 0.35, half = s * 0.455
        let iris = center
        let inner = point(cx - side * half, cy + s * 0.075), outer = point(cx + side * half, cy + s * 0.005)
        func chord(_ x: Double) -> Double {
            Double(inner.y) + (Double(outer.y) - Double(inner.y)) * (x - Double(inner.x)) / (Double(outer.x) - Double(inner.x))
        }
        let topX = cx - side * s * 0.05, bottomX = cx + side * s * 0.07
        let top = point(topX, chord(topX) - s * Motion.mix(-0.05, 0.40, open))
        let bottom = point(bottomX, chord(bottomX) + s * Motion.mix(0.05, 0.33, pow(open, 0.7)))
        // An arch from corner to corner through its apex, flat at the apex and pointed at the corners.
        func arch(_ path: inout VectorPath, from a: CGPoint, over apex: CGPoint, to b: CGPoint) {
            let ax = Double(a.x), ay = Double(a.y), px = Double(apex.x), py = Double(apex.y), bx = Double(b.x), by = Double(b.y)
            path.addCurve(to: apex, control1: point(ax + (px - ax) * 0.42, ay + (py - ay) * 0.62), control2: point(px - (px - ax) * 0.5, py))
            path.addCurve(to: b, control1: point(px + (bx - px) * 0.5, py), control2: point(bx - (bx - px) * 0.42, by - (by - py) * 0.62))
        }
        var upper = VectorPath(), lower = VectorPath(), almond = VectorPath()
        upper.move(to: inner); arch(&upper, from: inner, over: top, to: outer)
        lower.move(to: outer); arch(&lower, from: outer, over: bottom, to: inner)
        almond.move(to: inner); arch(&almond, from: inner, over: top, to: outer); arch(&almond, from: outer, over: bottom, to: inner)
        almond.closeSubpath()

        // The light the eye throws round itself.
        canvas.with(blend: .plusLighter) { canvas in
            let reach = s * 0.46
            canvas.fill(disc(iris, reach), .radial([stop(tint, (0.1 + 0.2 * pose.flare) * glow * (0.3 + 0.7 * open), 0.3), stop(tint, 0, 1)],
                                                  center: iris, startRadius: 0, endRadius: reach))
        }
        if open > 0.004 {
            canvas.with(clip: almond, blend: .plusLighter) { canvas in
                // What the iris lights of the eye round it, then the iris: hot at the pupil, his colour, deep at the edge.
                canvas.fill(almond, .radial([stop(tint, (0.2 + 0.25 * pose.flare) * glow, 0), stop(deep, 0, 1)],
                                            center: iris, startRadius: ri * 0.9, endRadius: half * 1.05))
                canvas.fill(disc(iris, ri), .radial([stop(hot, 0.9 * light, 0), stop(hot, 0.95 * light, min(pose.pupil + 0.04, 0.45)), stop(tint, light, 0.55),
                                                     stop(RGBA.mix(tint, deep, 0.65), 0.96 * light, 0.82), stop(deep, 0.9 * light, 0.96), stop(deep, 0, 1)],
                                                    center: iris, startRadius: 0, endRadius: ri))
            }
            if rich {   // the fibres of the iris, light ones and dark ones; they wind up when he works
                var bright = VectorPath(), dark = VectorPath()
                for i in 0..<64 {
                    let start = Double(i) / 64 * 2 * .pi + 0.09 * Motion.hash(i, 3)
                    let from = ri * (pose.pupil + 0.07 + 0.05 * Motion.hash(i, 5)), to = ri * (0.7 + 0.24 * Motion.hash(i, 4))
                    var line: [CGPoint] = []
                    for j in 0...4 {
                        let u = Double(j) / 4, radius = from + (to - from) * u
                        let a = start + side * pose.wind * 0.75 * pow(u, 1.3)
                        line.append(point(cx + radius * cos(a), cy + radius * sin(a)))
                    }
                    if i % 2 == 0 { bright.addLines(line) } else { dark.addLines(line) }
                }
                canvas.with(clip: almond) { canvas in
                    canvas.stroke(dark, ink.opacity(0.3), width: max(ri * 0.03, 0.5))
                    canvas.with(blend: .plusLighter) { $0.stroke(bright, hot.opacity(Motion.clamp(0.2 * glow)), width: max(ri * 0.022, 0.5)) }
                }
            }
            canvas.with(clip: almond) { canvas in
                // The dark rim of the iris.
                canvas.stroke(disc(iris, ri * 0.945), ink.opacity(0.4), width: ri * 0.07)
                // The pattern: a ring that opens into two arms, or (when it has failed) cracks into pieces.
                let track = ri * 0.62, thick = ri * (rich ? 0.075 : 0.115)
                func arm(head: Double, span: Double, direction: Double, sharp: Double, reach: Double, sag: Double) -> VectorPath {
                    var line: [CGPoint] = [], halfWidth: [Double] = []
                    let steps = rich ? 22 : 12
                    for j in 0...steps {
                        let u = Double(j) / Double(steps), a = head - direction * span * (1 - u)
                        let radius = track * (1 - 0.56 * reach * pow(1 - u, 1.7))
                        line.append(point(cx + radius * cos(a), cy + radius * sin(a) + sag))
                        let belly = pow(sin(.pi * pow(u, 1 - 0.3 * reach)), 0.75)
                        halfWidth.append(thick / 2 * ((1 - sharp) + sharp * 2.3 * belly))
                    }
                    return ribbon(line, halfWidth)
                }
                for (weight, gap, speed) in [(pose.slow, pose.slowGap, turns.slow), (pose.fast, pose.fastGap, turns.fast)] where weight > 0.001 {
                    let color = ink.opacity(Motion.clamp(0.95 * weight))
                    guard gap > 0.001 else {
                        canvas.stroke(disc(iris, track), color, width: thick)
                        continue
                    }
                    let opened = min(gap / weight, 1), reach = min(pose.reach, 1) * opened
                    for k in 0..<2 {
                        canvas.fill(arm(head: time * speed * side + Double(k) * .pi, span: .pi * (1 - 0.3 * opened + 0.42 * reach),
                                        direction: side, sharp: opened, reach: reach, sag: 0), color)
                    }
                }
                if pose.fixed > 0.001 {
                    let color = ink.opacity(Motion.clamp(0.95 * pose.fixed))
                    if pose.fixedGap > 0.001 {
                        let opened = min(pose.fixedGap / pose.fixed, 1)
                        // Three unequal pieces: (where it ends, its share of the circle, how far it sags).
                        for (end, share, sag) in [(0.36, 0.4, 0.05), (0.72, 0.33, 0.15), (1.0, 0.27, 0.09)] {
                            canvas.fill(arm(head: 0.7 + end * 2 * .pi, span: share * 2 * .pi * (1 - 0.3 * opened), direction: 1, sharp: 0.35 * opened,
                                            reach: 0, sag: pose.droop * ri * sag), color)
                        }
                    } else {
                        canvas.stroke(disc(iris, track), color, width: thick)
                    }
                }
                // The pupil.
                let pupil = ri * pose.pupil
                canvas.fill(disc(iris, pupil), .radial([stop(.black, 0.97, 0), stop(.black, 0.97, 0.8), stop(.black, 0, 1)], center: iris, startRadius: 0, endRadius: pupil))
                // The shadow the upper lid lays on the eye.
                let depth = s * (0.1 + 0.12 * (1 - open))
                canvas.fill(almond, .linear([stop(.black, 0.62, 0), stop(.black, 0, 1)], from: top, to: point(Double(top.x) - side * depth * 0.14, Double(top.y) + depth)))
            }
            canvas.with(clip: almond, blend: .plusLighter) { canvas in
                // Done: a light runs once round the ring.
                for sweep in pose.sweeps where sweep.strength > 0.001 {
                    let alpha = sweep.strength * Motion.swell(sweep.progress) * 0.95
                    let head = -Double.pi / 2 + side * 2 * .pi * Motion.smoother(sweep.progress)
                    canvas.with(blur: ri * 0.045) { canvas in
                        canvas.stroke(disc(iris, ri * 0.62), .angular([stop(.white, 0, 0), stop(.white, 0, 0.7), stop(.white, alpha, 1)], center: iris, angle: head),
                                      width: ri * 0.2)
                    }
                }
            }
        }
        // A line of light along each lid, bright over the iris and gone at the corners: all that is left when the eyes are shut.
        canvas.with(blend: .plusLighter) { canvas in
            let line = RGBA.mix(tint, .white, 0.25), shut = 1 - open
            func along(_ alpha: Double) -> Paint {
                .linear([stop(line, 0, 0), stop(line, alpha, 0.3), stop(line, alpha, 0.66), stop(line, 0, 1)], from: inner, to: outer)
            }
            canvas.stroke(upper, along((0.34 + 0.4 * shut) * glow), width: max(s * 0.026, 0.7))
            canvas.stroke(lower, along((0.1 + 0.3 * shut) * glow), width: max(s * 0.02, 0.6))
        }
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
        draw(MascotFrame(time: 2.35, mood: .working, moodStart: -30, stirred: 2, look: MascotLook(form: .gaze, accent: accent)), style: .full, size: size)
    }
}
