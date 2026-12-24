import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Pulse: one luminous ring.
///
/// The light that runs round the ring does so on the frame's own clock, always: a mood only decides how
/// much of it shows. So nothing jumps when moods change, and when its weight is zero the picture is still.
enum PulseForm {
    static let own = RGBA(hex: 0x5EA2FF)
    static let iconGradient: (top: RGBA, bottom: RGBA) = (RGBA(hex: 0x14275C), RGBA(hex: 0x060B1E))
    /// How long one mood takes to give way to the next.
    static let blendTime = 0.45

    // MARK: Pose

    /// A wave on its way out: radii in rest radii.
    struct Ripple { var progress: Double; var strength: Double; var color: RGBA; var from: Double; var to: Double }
    /// A stretch of the ring drawn by a light that ran along it: `heat` 1 is white-hot.
    struct Sweep { var from: Double; var span: Double; var strength: Double; var heat: Double }

    /// What the ring is doing, as numbers that mix.
    struct Pose {
        /// Where the outer edge settles (in rest radii) and how wide the line is (in rest widths): both land on the pixel grid.
        var radius = 1.0, width = 1.0
        /// What motion adds to the radius: never snapped.
        var swell = 0.0
        var light = 1.0
        var tint = RGBA.white
        /// How the ring is lit: from one side (in place, or drifting round), or evenly.
        var lit = 0.0, drift = 0.0, even = 0.0
        /// The light that runs round it: at speed, strolling, or held where it stopped.
        var run = 0.0, stroll = 0.0, hold = 0.0
        /// The second ring inside: always (the aperture) or only where there is room (the counter-light at work).
        var inner = 0.0, gyro = 0.0
        /// Where the inner ring settles (in rest radii), and what motion adds.
        var focus = 0.64, flutter = 0.0
        /// Light filling the ring.
        var haze = 0.0
        /// Half the angle of the break in the ring.
        var gap = 0.0
        var dash = 0.0
        var ripples: [Ripple] = []
        var sweeps: [Sweep] = []

        static func mix(_ parts: [(pose: Pose, weight: Double)]) -> Pose {
            var out = Pose(radius: 0, width: 0, light: 0, tint: .clear, focus: 0)
            for (p, w) in parts {
                out.radius += p.radius * w; out.width += p.width * w; out.swell += p.swell * w; out.light += p.light * w
                out.tint = RGBA(out.tint.r + p.tint.r * w, out.tint.g + p.tint.g * w, out.tint.b + p.tint.b * w, 1)
                out.lit += p.lit * w; out.drift += p.drift * w; out.even += p.even * w
                out.run += p.run * w; out.stroll += p.stroll * w; out.hold += p.hold * w
                out.inner += p.inner * w; out.gyro += p.gyro * w; out.focus += p.focus * w; out.flutter += p.flutter * w
                out.haze += p.haze * w; out.gap += p.gap * w; out.dash += p.dash * w
                out.ripples += p.ripples.map { Ripple(progress: $0.progress, strength: $0.strength * w, color: $0.color, from: $0.from, to: $0.to) }
                out.sweeps += p.sweeps.map { Sweep(from: $0.from, span: $0.span, strength: $0.strength * w, heat: $0.heat) }
            }
            return out
        }
    }

    // MARK: Clocks

    /// One lap of the running light, in seconds; strolling takes far longer.
    static let lap = 1.9, stroll = 9.0
    /// Where the held light stopped, as a moment of the lap: head at one o'clock, tail down the left side.
    static let held = 0.12 * lap

    /// Where the running light is: once round per lap, clockwise from the top, lingering there and fastest through the bottom.
    static func head(_ clock: Double, lap: Double) -> Double {
        let turn = 2 * Double.pi * clock / lap
        return turn - 0.42 * sin(turn) - .pi / 2
    }

    /// When he needs you he calls in bursts: two waves, then a patient pause. After a minute, only now and then.
    /// - Returns: seconds into the burst while one runs, and seconds until the next one starts (0 while one runs).
    static func call(_ age: Double) -> (local: Double?, next: Double) {
        let lead = 0.25, cycle = 2.6, length = 1.5
        guard age >= lead else { return (nil, lead - age) }
        func calls(_ n: Int) -> Bool { n < 23 || n % 4 == 0 }
        let n = Int(((age - lead) / cycle).rounded(.down)), local = age - lead - Double(n) * cycle
        if calls(n), local < length { return (local, 0) }
        var next = n + 1
        while !calls(next) { next += 1 }
        return (nil, lead + Double(next) * cycle - age)
    }

    /// The beat he dances to: how far through it the clock is (0…1) and how many have passed.
    static func beat(_ time: Double) -> (count: Double, phase: Double) {
        let beats = time / 0.5, count = beats.rounded(.down)
        return (count, beats - count)
    }

    /// A kick on every beat: up at once, gone before the next.
    static func kick(_ phase: Double) -> Double {
        Motion.smooth(phase / 0.1) * exp(-phase * 3.5) * (1 - Motion.smooth((phase - 0.8) / 0.2))
    }

    static let closes = 0.62

    static func pose(_ span: MoodSpan, _ frame: MascotFrame) -> Pose {
        let t = frame.time, age = max(0, t - span.start), quiet = max(0, t - span.stirred)
        let base = frame.look.accent ?? own
        let still = frame.reducedMotion, lively = frame.lively && !still
        var p = Pose(tint: base)
        switch span.mood {
        case .idle:
            let breath = still ? 0 : Motion.window(t, period: 12, length: 2.6).progress.map(Motion.swell) ?? 0
            p.swell = 0.065 * breath; p.light = 0.84 + 0.16 * breath; p.lit = 1
        case .listening:
            let awake = still ? 0 : 1 - Motion.smoother((quiet - 5) / 2)
            let opened = still ? 1 : Motion.easeOut(age / 0.6)
            p.radius = 1.12; p.tint = RGBA.mix(base, .white, 0.22)
            p.even = 0.75; p.lit = 0.35
            p.inner = 0.7; p.flutter = -0.22 * (1 - opened) + 0.05 * awake * Motion.noise(t * 2.1, seed: 4)
        case .working:
            let act = still ? 0 : 1 - Motion.smoother((quiet - 17) / 3)
            p.light = 0.94 + 0.06 * act
            p.lit = 0.34; p.run = act; p.gyro = 1
            if lively { p.stroll = 1 - act } else { p.hold = 1 - act }
        case .needsYou:
            let amber = RGBA.mix(base, MoodColor.needsYou, 0.9)
            p.tint = amber; p.width = 1.34; p.light = 1.12; p.lit = 1; p.even = 0.25
            if still {
                p.ripples.append(Ripple(progress: 0.5, strength: 0.6, color: amber, from: 1, to: 1.45))
            } else if let local = call(age).local {
                let ping = Motion.swell(local / 0.55) + 0.7 * Motion.swell((local - 0.38) / 0.6)
                p.swell = 0.07 * ping; p.light += 0.22 * ping; p.haze = 0.8 * ping
                for (delay, strength) in [(0.0, 1.0), (0.38, 0.7)] where local >= delay && local < delay + 1.1 {
                    p.ripples.append(Ripple(progress: (local - delay) / 1.1, strength: strength, color: amber, from: 1, to: 1.45))
                }
            }
        case .done:
            let green = RGBA.mix(base, MoodColor.done, 0.88)
            p.tint = green; p.light = 0.95; p.lit = 1
            if !still {
                // The light runs one last lap from where it was, faster and faster, and the ring closes behind it.
                let turn = 2 * Double.pi * span.start / lap
                let pace = (1 - 0.42 * cos(turn)) * closes / lap
                let x = age / closes, after = age - closes
                let lapped = pace * Motion.clamp(x) + (1 - pace) * Motion.smoother(x)
                let glow = 1 - Motion.smoother(after / 0.55)
                if glow > 0 {
                    p.sweeps.append(Sweep(from: head(span.start, lap: lap), span: 2 * .pi * lapped, strength: glow, heat: Motion.smooth((x - 0.55) / 0.45) * glow))
                }
                let flash = Motion.easeOut(after / 0.1) * (1 - Motion.smoother((after - 0.1) / 0.8))
                let bloom = Motion.easeOut(after / 0.14) * (1 - Motion.smoother((after - 0.14) / 0.9))
                p.lit = 1 - glow; p.even = 0.22 * glow
                p.swell = -0.045 * Motion.smooth(x) * (1 - Motion.smooth(after / 0.1)) + 0.15 * bloom
                p.light = 0.95 + 0.5 * flash; p.haze = 0.55 * flash
                for (delay, life, strength) in [(0.02, 1.0, 1.0), (0.3, 1.1, 0.55)] where after >= delay && after < delay + life {
                    p.ripples.append(Ripple(progress: (after - delay) / life, strength: strength, color: green, from: 1, to: 1.45))
                }
            }
        case .failed:
            p.tint = RGBA.mix(base, MoodColor.failed, 0.92); p.radius = 0.9; p.light = 0.5; p.lit = 1; p.gap = 0.42
            if !still {
                let fall = Motion.smoother(age / 1.4)
                let flare = Motion.easeOut((age - 0.12) / 0.16) * (1 - Motion.smoother((age - 0.28) / 0.8))
                let falter = 0.5 * Motion.swell((age - 0.62) / 0.34) + 0.36 * Motion.swell((age - 1.0) / 0.44) + 0.2 * Motion.swell((age - 1.5) / 0.5)
                p.swell = 0.09 * (1 - fall)
                p.light = (Motion.mix(1, 0.5, fall) + 0.55 * flare) * (1 - falter)
                p.gap = 0.42 * (Motion.easeOut((age - 0.2) / 0.55) + 0.16 * Motion.swell((age - 0.3) / 1.0))
                p.haze = 0.3 * flare
            }
        case .sleep:
            let breath = still ? 0 : Motion.window(t, period: 13, length: 3).progress.map(Motion.swell) ?? 0
            p.tint = RGBA.mix(base, RGBA(0.42, 0.48, 0.86), 0.5)
            p.radius = 0.62; p.width = 0.67; p.swell = 0.04 * breath; p.light = 0.4 + 0.12 * breath; p.lit = 1
        case .dance:
            p.light = 0.95; p.lit = 1
            if !still {
                let joy = Motion.smooth(age / 0.3) * (1 - Motion.smoother((age - 6.9) / 0.8))
                let hit = kick(beat(t).phase)
                p.swell = 0.08 * joy * hit; p.light = 0.95 + 0.2 * joy * hit
                p.tint = RGBA.mix(base, RGBA(hex: 0xFF6BA8), joy * (0.5 - 0.5 * cos(age * .pi)))
                p.dash = joy; p.lit = 1 - joy; p.even = 0.16 * joy; p.haze = 0.25 * joy * hit
            }
        }
        if lively {
            p.drift = p.lit; p.lit = 0
            p.swell += 0.02 * sin(t * 0.9); p.light *= 1 + 0.05 * sin(t * 0.9 - 0.6)
        }
        if frame.speaking, !still {
            let voice = 0.5 + 0.5 * Motion.noise(t * 7, seed: 9)
            p.swell += 0.05 * voice; p.light += 0.12 * voice; p.haze += 0.35 * voice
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
        case .listening: return age < 0.6 ? 0 : until(7, quiet)
        case .working: return until(20, quiet)
        case .needsYou: return call(age).next
        case .done: return until(closes + 1.4, age)
        case .failed: return until(2.0, age)
        case .sleep: return Motion.window(frame.time, period: 13, length: 3).next
        case .dance: return until(7.7, age)
        }
    }

    // MARK: Drawing

    /// Where the ring is brightest when it is lit from one side, and where it breaks.
    private static let glint = -2.36, breach = -0.87

    static func draw(_ frame: MascotFrame, style: MascotStyle, size: Double) -> VectorCanvas {
        var canvas = VectorCanvas()
        guard size > 1 else { return canvas }
        let rich = style == .full && size >= 48
        let half = size / 2, c = CGPoint(x: half, y: half), time = frame.time
        // At rest the outer edge lies on a whole point and the line is whole halves wide: a crisp circle on a 1x display.
        let rest = (size * 0.864).rounded() - half
        let line = rich ? 1 + size * 0.019 : max(1, (size * 0.136).rounded() / 2)
        func snapped(_ radius: Double) -> Double { ((half + rest * radius).rounded() - half) / rest }
        let pose = Pose.mix(frame.blend(over: blendTime).map { part in
            var p = Self.pose(part.span, frame)
            p.radius = snapped(p.radius); p.focus = snapped(p.focus)
            p.width = max(1, (line * p.width * 2).rounded()) / 2 / line
            return (p, part.weight)
        })
        // A breath has to show at 22 pixels too: motion is measured in radii no smaller than 11 pt.
        let reach = max(rest, 11)
        let width = line * pose.width
        let out = min(rest * pose.radius + reach * pose.swell, half - 1), r = out - width / 2
        let tint = pose.tint, light = pose.light
        // One colour gives four: a paler, warmer heart, a deeper hue for the far side of the ring and a darker one for the glow's edge.
        // (Yellows and oranges deepen towards red, everything else towards violet: never towards green.)
        let warm = tint.r >= tint.b && tint.g >= tint.b && tint.r > tint.b + 0.15
        let hot = RGBA.mix(tint.shifted(hue: warm ? -5 : -14), .white, 0.62)
        let deep = tint.shifted(hue: warm ? -24 : 22, saturation: 1.15, brightness: warm ? 0.92 : 0.82)
        let edge = tint.shifted(hue: warm ? -34 : 26, saturation: 1.15, brightness: warm ? 0.8 : 0.55)
        func stop(_ color: RGBA, _ alpha: Double, _ at: Double) -> GradientStop {
            GradientStop(RGBA(color.r, color.g, color.b, Motion.clamp(alpha)), at: Motion.clamp(at))
        }
        func disc(_ center: CGPoint, _ radius: Double) -> VectorPath { VectorPath { $0.addCircle(center: center, radius: radius) } }
        func polar(_ radius: Double, _ angle: Double) -> CGPoint { CGPoint(x: half + radius * cos(angle), y: half + radius * sin(angle)) }
        /// The ring itself, broken at `breach` when the pose says so.
        func ring(_ radius: Double) -> VectorPath {
            pose.gap < 0.001 ? disc(c, radius)
                : VectorPath { $0.addArc(center: c, radius: radius, startAngle: breach + pose.gap, endAngle: breach + 2 * .pi - pose.gap) }
        }
        let bloom = min(rich ? rest * 0.34 : 3, half - out), soft = rest * 0.05

        canvas.with(blend: .plusLighter) { canvas in
            /// A soft bead of light: the bloom where the ring is brightest. `core` 1 is a point of light, 0 only its glow.
            func bead(_ at: CGPoint, _ alpha: Double, core: Double) {
                let radius = bloom + width / 2
                guard alpha > 0.001, radius > 0 else { return }
                canvas.fill(disc(at, radius), .radial([stop(.white, (0.4 + 0.45 * core) * alpha, 0), stop(hot, (0.3 + 0.12 * core) * alpha, 0.22),
                                                       stop(tint, 0.16 * alpha, 0.5), stop(deep, 0.05 * alpha, 0.78), stop(deep, 0, 1)],
                                                      center: at, startRadius: 0, endRadius: radius))
            }

            // The glow the ring throws on the dark: tight against the line, fainter a long way out, and inwards as far as the haze fills it.
            let far = min(out + (rich ? rest * 0.42 : 3), half), haze = Motion.clamp(pose.haze)
            let presence = pose.lit + pose.drift + pose.even + pose.dash + 0.45 * (pose.run + pose.stroll + pose.hold) + pose.sweeps.reduce(0) { $0 + $1.strength }
            let glow = 0.4 * light * min(presence, 1.3)
            let tight = rich ? rest * 0.085 : 1.3, outward = min(tight, (far - r) / 3.6)
            let inward = tight * (1 + 1.6 * haze)
            canvas.fill(disc(c, far), .radial([stop(edge, 0, (r - 4.4 * inward) / far), stop(edge, 0.07 * glow, (r - 3.2 * inward) / far),
                                               stop(deep, 0.2 * glow, (r - 2.2 * inward) / far), stop(tint, 0.45 * glow, (r - inward) / far),
                                               stop(tint, glow, r / far), stop(tint, 0.45 * glow, (r + outward) / far),
                                               stop(deep, 0.2 * glow, (r + 2.2 * outward) / far), stop(edge, 0.07 * glow, (r + 3.2 * outward) / far),
                                               stop(edge, 0, 1)], center: c, startRadius: 0, endRadius: far))

            // Lit evenly.
            if pose.even > 0.001 {
                let k = pose.even * light
                let color = pose.even < 0.5 ? RGBA.mix(deep, tint, pose.even * 2) : RGBA.mix(tint, hot, min(pose.even - 0.5, 0.6))
                canvas.stroke(ring(r), color.opacity(Motion.clamp(k)), width: width)
                if rich { canvas.stroke(ring(r), RGBA.white.opacity(Motion.clamp(0.55 * k * pose.even)), width: width * 0.3) }
            }
            // Lit from one side: white-hot where the light falls, a deeper hue on the far side.
            for (weight, angle) in [(pose.lit, glint), (pose.drift, time * 0.5)] where weight > 0.001 {
                let k = weight * light
                canvas.stroke(ring(r), .angular([stop(.white, k, 0), stop(hot, 0.95 * k, 0.06), stop(tint, 0.9 * k, 0.17), stop(deep, 0.78 * k, 0.36),
                                                 stop(deep, 0.7 * k, 0.5), stop(deep, 0.78 * k, 0.64), stop(tint, 0.9 * k, 0.83), stop(hot, 0.95 * k, 0.94),
                                                 stop(.white, k, 1)], center: c, angle: angle), width: width)
                if rich {
                    canvas.with(blur: soft) { canvas in
                        canvas.stroke(ring(r), .angular([stop(.white, 0.5 * k, 0), stop(hot, 0.3 * k, 0.1), stop(tint, 0, 0.27), stop(tint, 0, 0.73),
                                                         stop(hot, 0.3 * k, 0.9), stop(.white, 0.5 * k, 1)], center: c, angle: angle), width: width * 2.2)
                    }
                    canvas.stroke(ring(r), .angular([stop(.white, 0.9 * k, 0), stop(.white, 0.5 * k, 0.14), stop(.white, 0.1 * k, 0.4), stop(.white, 0.1 * k, 0.6),
                                                     stop(.white, 0.5 * k, 0.86), stop(.white, 0.9 * k, 1)], center: c, angle: angle), width: width * 0.3)
                    // Glass: the light comes back off the inside of the far rim.
                    canvas.stroke(ring(r - width * 0.3), .angular([stop(hot, 0, 0.3), stop(hot, 0.55 * k, 0.5), stop(hot, 0, 0.7)], center: c, angle: angle), width: width * 0.22)
                }
                bead(polar(r, angle), 0.8 * k, core: 0)
            }
            // The second ring: the aperture, or the track of the counter-light.
            let second = 0.7 * pose.inner + (rich ? 0.22 * pose.gyro : 0)
            let innerWidth = rich ? line * 0.6 : max(1, (line * 1.34).rounded() / 2), innerRadius = rest * pose.focus + reach * pose.flutter - innerWidth / 2
            if second > 0.001, innerRadius > innerWidth {
                canvas.stroke(disc(c, innerRadius), RGBA.mix(tint, hot, 0.3).opacity(Motion.clamp(second * light)), width: innerWidth)
            }

            /// A light on its way round a circle: a ribbon that grows from nothing at the tail into a round head, and its bloom.
            func comet(_ clock: Double, lap: Double, way: Double, on radius: Double, width: Double, _ strength: Double) {
                let k = strength * light
                guard k > 0.001, radius > width else { return }
                let steps = rich ? 40 : 24, lag = lap * 0.6
                func angle(_ u: Double) -> Double { way * head(clock - lag * (1 - u), lap: lap) }
                var outer: [CGPoint] = [], inner: [CGPoint] = []
                for j in 0...steps {
                    let u = Double(j) / Double(steps), a = angle(u)
                    let h = width / 2 * (0.12 + 0.88 * Motion.smooth(u / 0.8)) * (1 + 0.2 * Motion.smooth((u - 0.7) / 0.3))
                    outer.append(polar(radius + h, a)); inner.append(polar(radius - h, a))
                }
                let tip = angle(1), nose = width * 0.6
                var path = VectorPath()
                path.addLines(outer)
                path.addArc(center: polar(radius, tip), radius: nose, startAngle: tip, endAngle: tip + way * .pi)
                for point in inner.reversed() { path.addLine(to: point) }
                path.closeSubpath()
                var marks: [(Double, RGBA, Double)] = [(angle(0), deep, 0), (angle(0.25), deep, 0.14), (angle(0.5), tint, 0.4), (angle(0.72), tint, 0.75),
                                                       (angle(0.88), hot, 0.95), (angle(0.96), .white, 1), (tip + way * nose / radius * 1.3, .white, 1),
                                                       (tip + way * nose / radius * 2, .white, 0)]
                if way < 0 { marks.reverse() }
                let first = marks[0].0
                func paint(_ scale: Double) -> Paint {
                    .angular(marks.map { stop($0.1, $0.2 * k * scale, ($0.0 - first) / (2 * .pi)) } + [stop(deep, 0, 1)], center: c, angle: first)
                }
                if rich {
                    canvas.with(blur: soft) { canvas in
                        canvas.stroke(VectorPath { $0.addArc(center: c, radius: radius, startAngle: angle(0.3), endAngle: tip) }, paint(0.45), width: width * 2.2, cap: .butt)
                    }
                }
                canvas.fill(path, paint(1))
                bead(polar(radius, tip), k, core: 1)
            }
            for (weight, clock, lap) in [(pose.run, time, lap), (pose.stroll, time, stroll), (pose.hold, held, lap)] {
                comet(clock, lap: lap, way: 1, on: r, width: width, weight)
                if rich { comet(clock * 0.73 + 0.4, lap: lap, way: -1, on: innerRadius, width: innerWidth, weight * pose.gyro * 0.8) }
            }

            // The stretch of ring a passing light has drawn.
            for sweep in pose.sweeps where sweep.strength > 0.001 {
                let k = sweep.strength * light, color = RGBA.mix(tint, .white, sweep.heat).opacity(Motion.clamp(k))
                if sweep.span >= 2 * .pi - 0.001 {
                    canvas.stroke(disc(c, r), color, width: width)
                } else {
                    canvas.stroke(VectorPath { $0.addArc(center: c, radius: r, startAngle: sweep.from, endAngle: sweep.from + sweep.span) }, color, width: width)
                    bead(polar(r, sweep.from + sweep.span), k, core: 1)
                }
            }

            // Dashes turning on the beat: a step and a half each time, so they land where the gaps were.
            if pose.dash > 0.001 {
                let count = rich ? 12 : 6, (beats, phase) = beat(time)
                let step = Motion.mix(Motion.spring(phase * 0.5, frequency: 3.2, damping: 0.5), 1, Motion.smooth((phase - 0.7) / 0.3))
                let period = 2 * Double.pi / Double(count), turn = period * 1.5 * (beats.truncatingRemainder(dividingBy: Double(count) * 2) + step)
                let filled = period * (0.42 + 0.3 * kick(phase))
                var path = VectorPath()
                for n in 0..<count {
                    let from = turn + period * Double(n)
                    path.move(to: polar(r, from))
                    path.addArc(center: c, radius: r, startAngle: from, endAngle: from + filled)
                }
                let k = pose.dash * light, pink = RGBA(hex: 0xFF6BA8)
                canvas.stroke(path, .angular([stop(.white, k, 0), stop(hot, k, 0.15), stop(tint, k, 0.4), stop(RGBA.mix(tint, pink, 0.6), k, 0.7), stop(hot, k, 0.9), stop(.white, k, 1)],
                                             center: c, angle: time * 1.9), width: width)
            }

            // Waves: a bright front and a soft wake.
            for ripple in pose.ripples where ripple.strength > 0.001 {
                let front = max(0.75, rest * 0.05), wake = rest * 0.3
                let at = min(rest * Motion.mix(ripple.from, ripple.to, Motion.easeOut(ripple.progress, power: 2)), half - front)
                let alpha = ripple.strength * Motion.smooth(ripple.progress / 0.12) * pow(1 - ripple.progress, 1.4) * 0.9
                let pale = RGBA.mix(ripple.color, .white, 0.35), outer = at + front
                canvas.fill(disc(c, outer), .radial([stop(edge, 0, (at - wake) / outer), stop(deep, 0.3 * alpha, (at - wake * 0.4) / outer),
                                                     stop(pale, alpha, at / outer), stop(pale, 0, 1)], center: c, startRadius: 0, endRadius: outer))
            }
        }
        return canvas
    }

    static func icon(size: Double, accent: RGBA?) -> VectorCanvas {
        draw(MascotFrame(time: 0.62, mood: .working, moodStart: -30, stirred: 0.3, look: MascotLook(form: .pulse, accent: accent)), style: .full, size: size)
    }
}
