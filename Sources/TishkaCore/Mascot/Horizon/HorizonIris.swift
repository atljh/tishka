import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// What the line lights between the sun and the lids. All of it is dimmer than the line, and black at the rim.
extension HorizonForm.Eye {
    func drawIris(on canvas: inout VectorCanvas) {
        let deep = pose.deep, flare = pose.flare, light = pose.light
        canvas.with(clip: almond, blend: .plusLighter) { canvas in
            if rich {
                if flare > 0.001 { canvas.fill(disc(0.3), round([stop(pose.tint, 0.08 * flare, 0.3), stop(pose.tint, 0.025 * flare, 0.6), stop(pose.tint, 0, 1)], 0.3)) }
                drawCorona(on: &canvas)
            }
            // A soft light over it, most of it round the sun. In the island it has to do the corona's work, or a ring in the dark
            // would be one half of a pair of spectacles. A call and a flash are for the lines: the iris stays dark behind them.
            let floor = (rich ? 1 - 0.75 * drawn : 2.8 - 0.6 * loose - 1.3 * pose.held * pose.crack - 1.5 * drawn) * light, flood = (rich ? 0.2 : 0.35) * flare
            canvas.fill(almond, round([stop(deep, (0.55 + 0.35 * flood) * floor, 0.24), stop(deep, (0.30 + 0.4 * flood) * floor, 0.40),
                                       stop(deep, (0.08 + 0.3 * flood) * floor, 0.66), stop(deep, 0, 1)], 0.44, pool))
            if rich { drawLines(on: &canvas) } else {
                for wave in pose.waves where wave.strength > 0.001 {   // no room for lines: the light runs over the iris itself
                    let place = Motion.mix(0.30, 1, wave.place), k = Motion.clamp(wave.strength * light)
                    canvas.fill(almond, round([stop(pose.tint, 0, max(0, place - 0.22)), stop(pose.tint, 0.32 * k, place - 0.05), stop(pose.tint, 0, min(1, place + 0.12))], 0.45))
                }
            }
        }
        canvas.with(clip: almond) {   // the shadow the upper lid lays on all that
            $0.fill(almond, .linear([stop(.black, 0.85, 0), stop(.black, 0.4, 0.45), stop(.black, 0, 1)], from: top, to: CGPoint(x: Double(top.x), y: Double(top.y) + 0.16 * s)))
        }
    }

    /// The corona, a bed of coals: fibres that leave the sun straight and then bend along the lines beyond it, long beside
    /// the sun and short over and under it. It is brightest at the ring, and the light that turns blows through it.
    private func drawCorona(on canvas: inout VectorCanvas) {
        let fine = s >= 80, count = fine ? 140 : 70, wide = fine ? 0.0022 : 0.0044
        let parted = (1 - pose.held) * pose.part
        func point(_ a: Double, _ reach: Double, _ q: Double) -> CGPoint {   // a: from the eye's axis, on either side
            let r = sun * 0.96 + reach * q, c = cos(a), way = c < 0 ? -1.0 : 1.0
            let up = asin(sin(a)) * (1 - 0.75 * c * c * Motion.smooth((r - ring) / 0.16)) - way * 0.35 * parted * pow(max(0, r - sun) / 0.2, 1.3)
            return along(way * r * cos(up), r * sin(up))
        }
        let fibres = VectorPath { path in
            for i in 0..<count {
                let a = 2 * .pi * (Double(i) + 0.8 * Motion.hash(i, 40)) / Double(count), c = cos(a)
                let reach = 0.05 + 0.11 * pow(Motion.hash(i, 41), 1.5) + 0.10 * c * c * Motion.hash(i, 42)
                let root = point(a, reach, 0), mid = point(a, reach, 0.5), tip = point(a, reach, 1)
                // A blade: out along one side of a curve through the three, back along the other.
                let px = 2 * Double(mid.x) - Double(root.x + tip.x) / 2, py = 2 * Double(mid.y) - Double(root.y + tip.y) / 2
                let tx = Double(tip.x - root.x), ty = Double(tip.y - root.y), w = wide * (0.5 + Motion.hash(i, 43)) * s / max(hypot(tx, ty), 1e-9)
                path.move(to: root)
                path.addQuadCurve(to: tip, control: CGPoint(x: px - ty * w, y: py + tx * w))
                path.addQuadCurve(to: root, control: CGPoint(x: px + ty * w, y: py - tx * w))
                path.closeSubpath()
            }
        }
        // Coals are cooler than the line, and where his colour is pale it is the colour that has to tell them apart. In a call
        // they sink, so that the needles stay the brightest.
        let tint = pose.tint, coal = RGBA.mix(tint, pose.deep, 0.6 * Motion.smooth((0.2126 * tint.r + 0.7152 * tint.g + 0.0722 * tint.b - 0.45) / 0.5))
        let glow = pose.light * (1 + 0.2 * pose.flare) * (1 - 0.85 * drawn) * (1 - 0.35 * pose.held)
        func embers(_ strength: Double, fading depth: Double) -> Paint {
            round((0...10).map { n in
                let r = Motion.mix(sun, 0.36, Double(n) / 10), out = max(0, r - ring), near = Motion.smooth((r - sun) / (ring - sun))
                return stop(RGBA.mix(coal, pose.deep, Motion.mix(0.3, 1, Motion.smooth(out / 0.07))),
                            strength * Motion.mix(0.12, 1, near * near) * exp(-out / depth) * (1 - Motion.smooth((r - 0.24) / 0.12)), r / 0.36)
            }, 0.36)
        }
        canvas.fill(disc(0.36), embers(0.25 * glow, fading: 0.03))
        canvas.fill(fibres, embers(glow, fading: 0.05))
        if pose.crack > 0.001 {   // where the ring has broken they have gone out
            canvas.with(blend: .normal) {
                $0.fill(almond, .radial([stop(.black, 0.95 * pose.crack, 0), stop(.black, 0.76 * pose.crack, 0.5), stop(.black, 0, 1)], center: at(-0.16, 0.02), startRadius: 0, endRadius: 0.2 * s))
            }
        }
        if loose > 0.001 {
            func lit(_ u: Double) -> Double { pose.part * pow(u, 1.6) * (1 - Motion.smooth((u - 0.86) / 0.14)) }
            canvas.fill(fibres, sweep(Self.lead, Self.lead.length, at: ring) { u in RGBA.mix(coal, pose.hot, 0.35 * u * u).opacity(0.5 * lit(u)) })
            canvas.fill(fibres, sweep(Self.answer, Self.answer.length, at: ring) { u in coal.opacity(0.4 * lit(u)) })
            // The sweep lights a fibre up to its very tip; the rim has to stay black.
            canvas.with(blend: .normal) {
                $0.fill(almond, round([stop(.black, 0, 0), stop(.black, 0, 0.17 / 0.45), stop(.black, 0.9 * loose * pose.part, 0.6), stop(.black, loose * pose.part, 1)], 0.45))
            }
        }
    }

    /// Finer lines beyond the ring, all but dark: light bends round the sun, from one corner of the eye to the other. As many
    /// as there are pixels for, and all of them above the lower lid. They are lit beside the sun and dim over and under it:
    /// they run to the corners, and must not close into ripples round the pupil.
    private func drawLines(on canvas: inout VectorCanvas) {
        // Small, there are two, a whole pixel wide, and they end before they run together.
        let light = pose.light, fine = s >= 80, count = fine ? min(6, Int(s / 20)) : 2, end = fine ? 0.44 : 0.36, wide = fine ? 0.0035 * s : 1
        let room = fall(pose.open) - 0.014 - ring
        var lines = VectorPath()
        for k in 1...count {
            let u = Double(k) / Double(count), h = ring + room * u * (0.75 + 0.25 * u), w = ring * (1 + 0.96 * u)
            for m in [-1.0, 1.0] {
                lines.addLines((-16...16).map { j in let x = Double(j) / 16 * 0.45; return along(x, m * h * exp(-pow(abs(x) / w, 2.2))) })
            }
        }
        /// Paint by how far along the eye's axis they have come from the sun, the same on both sides but for the arc's light.
        func beside(_ stops: [(x: Double, color: RGBA, alpha: Double)], lean: Double = 0) -> Paint {
            .linear(stops.reversed().map { stop($0.color, $0.alpha * (1 - lean), 0.5 - $0.x / 0.9) } + stops.map { stop($0.color, $0.alpha * (1 + lean), 0.5 + $0.x / 0.9) },
                    from: along(-0.45, 0), to: along(0.45, 0))
        }
        let bright = (0.6 + 0.4 * pose.flare) * light * (fine ? 1 : 0.6)
        canvas.stroke(lines, beside([(0, pose.deep, 0.14 * light), (0.12, pose.deep, 0.2 * light), (0.21, pose.tint, bright), (0.68 * end, pose.deep, bright), (end, pose.deep, 0)], lean: lean),
                      width: wide, cap: .butt)
        for wave in pose.waves where wave.strength > 0.001 {   // light running along them
            let x = 0.45 * (Motion.mix(0.30, 1, wave.place) - 0.05), k = Motion.clamp(wave.strength * light)
            canvas.stroke(lines, beside([(max(0, x - 0.09), pose.tint, 0), (x, ember(0.5 + 0.12 * k * k), k * (fine ? 1 : 0.7 * (1 - Motion.smooth((x - 0.24) / 0.14)))), (min(0.45, x + 0.07), pose.tint, 0)]),
                          width: fine ? 0.0055 * s : 1, cap: .butt)
        }
    }
}
