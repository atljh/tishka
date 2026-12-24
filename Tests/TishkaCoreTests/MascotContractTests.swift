import Foundation
import Testing
import TishkaCore
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// What every form owes the island, whichever form it is.
@Suite struct MascotContractTests {
    static let t0 = 1000.0

    /// `mood` began at `t0` after a long idle; `quietFor` is how long ago something last happened
    /// (default: nothing since the mood began).
    static func frame(_ look: MascotLook, _ mood: Mood, after seconds: Double, quietFor: Double? = nil, reduced: Bool = false) -> MascotFrame {
        let time = t0 + seconds
        return MascotFrame(time: time, mood: mood, moodStart: t0, stirred: quietFor.map { time - $0 } ?? t0, reducedMotion: reduced, look: look)
    }

    /// Every form, and the Gaze in a pattern of the user's own.
    static let looks = MascotForm.allCases.map { MascotLook(form: $0) } + [MascotLook(form: .gaze, iris: IrisPattern(rest: PatternedGazeTests.wedge, awake: PatternedGazeTests.fang))]

    static func shapes(_ frame: MascotFrame, _ style: MascotStyle = .face, _ size: Double = 26) -> [VectorShape] {
        Mascot.draw(frame, style: style, size: size).shapes
    }

    @Test(arguments: looks) func sameFrameSamePicture(look: MascotLook) {
        for mood in Mood.allCases {
            for seconds in [0.0, 0.2, 1.1, 30] {
                let frame = Self.frame(look, mood, after: seconds)
                #expect(Self.shapes(frame) == Self.shapes(frame), "\(look.form) \(mood) +\(seconds)")
            }
        }
    }

    /// If he says nothing changes for a while, nothing does: that promise is what lets the shell stop drawing.
    @Test(arguments: looks) func stillMeansStill(look: MascotLook) {
        for mood in Mood.allCases {
            for reduced in [false, true] {
                let moments = (0..<360).map { Double($0) / 30 } + [30, 61, 75.3, 100, 400]
                for seconds in moments {
                    let frame = Self.frame(look, mood, after: seconds, reduced: reduced)
                    let still = Mascot.stillFor(frame)
                    #expect(still >= 0)
                    guard still > 0 else { continue }
                    var later = frame
                    later.time += min(still, 3) * 0.9
                    if Self.shapes(later) != Self.shapes(frame) {
                        Issue.record("\(look.form) \(mood) +\(seconds)\(reduced ? " (reduced motion)" : ""): said still for \(still) s, but the picture changed")
                        break
                    }
                }
            }
        }
    }

    /// At rest he costs next to nothing: a breath now and then, a call now and then, otherwise no drawing at all.
    @Test(arguments: looks) func restsWhenNothingHappens(look: MascotLook) {
        for (mood, limit) in [(Mood.idle, 0.25), (.sleep, 0.25), (.working, 0.05), (.listening, 0.05), (.needsYou, 0.25)] {
            let steps = 1800   // a minute, starting a minute after the mood began
            let moving = (0..<steps).filter { Mascot.stillFor(Self.frame(look, mood, after: 60 + Double($0) / 30)) == 0 }.count
            #expect(Double(moving) / Double(steps) <= limit, "\(look.form) \(mood): moving \(moving * 100 / steps)% of a quiet minute")
        }
    }

    @Test(arguments: looks) func oneShotsComeToRest(look: MascotLook) {
        for (mood, seconds) in [(Mood.done, 2.6), (.failed, 2.8), (.dance, 8.0)] {
            #expect(Mascot.stillFor(Self.frame(look, mood, after: seconds)) > 0, "\(look.form) \(mood) is still moving when the island moves on")
        }
    }

    @Test(arguments: looks) func reducedMotionOnlyCrossFades(look: MascotLook) {
        for mood in Mood.allCases {
            #expect(Mascot.stillFor(Self.frame(look, mood, after: 1, reduced: true)) > 0.5, "\(look.form) \(mood)")
        }
    }

    /// Glow included: a blurred shape reaches about two radii past its outline.
    @Test(arguments: looks) func staysInsideTheBox(look: MascotLook) {
        for (style, size) in [(MascotStyle.face, 22.0), (.face, 26), (.face, 30), (.full, 52), (.full, 128)] {
            let slack = size * 0.02 + 0.5
            for mood in Mood.allCases {
                for seconds in [0.1, 0.3, 0.6, 1.0, 1.6, 2.4, 4, 30] {
                    for quiet in [nil, 0.4] as [Double?] {
                        for shape in Self.shapes(Self.frame(look, mood, after: seconds, quietFor: quiet), style, size) {
                            let reach = (shape.stroke?.width ?? 0) / 2 + shape.blur * 2
                            // Measured as if the box were square: x is brought back by the extra width.
                            let extra = size * (look.form.aspect - 1)
                            var low = Double.infinity, high = -Double.infinity
                            func take(_ p: CGPoint) {
                                low = min(low, Double(p.x), Double(p.y)); high = max(high, Double(p.x) - extra, Double(p.y))
                            }
                            for element in shape.path.elements {
                                switch element {
                                case .move(let p), .line(let p): take(p)
                                case .quad(let p, let c): take(p); take(c)
                                case .cubic(let p, let c1, let c2): take(p); take(c1); take(c2)
                                case .close: break
                                }
                            }
                            if low - reach < -slack || high + reach > size + slack {
                                Issue.record("\(look.form) \(mood) +\(seconds) at \(size) pt: reaches \(low - reach)…\(high + reach)")
                                return
                            }
                        }
                    }
                }
            }
        }
    }

    @Test(arguments: looks) func modestNumberOfShapes(look: MascotLook) {
        for mood in Mood.allCases {
            for seconds in [0.3, 1.0, 2.0] {
                #expect(Self.shapes(Self.frame(look, mood, after: seconds, quietFor: 0.3), .full, 128).count <= 80, "\(look.form) \(mood)")
            }
        }
    }

    @Test func wholeChainOfMoodsNeverJumps() {
        // Three moods in a quarter of a second: at each change the mix is exactly what it was the instant before.
        let before = [MoodSpan(mood: .idle, start: 0), MoodSpan(mood: .listening, start: 100)]
        let justBefore = MascotFrame(time: 100.1, mood: .working, moodStart: 100.05, before: before)
        let justAfter = MascotFrame(time: 100.1, mood: .needsYou, moodStart: 100.1, before: before + [MoodSpan(mood: .working, start: 100.05)])
        let old = justBefore.blend(over: 0.45), new = justAfter.blend(over: 0.45)
        #expect(abs(old.reduce(0) { $0 + $1.weight } - 1) < 1e-9)
        for part in old {
            let same = new.first { $0.span.mood == part.span.mood }?.weight ?? 0
            #expect(abs(same - part.weight) < 1e-9, "\(part.span.mood)")
        }
        #expect(new.allSatisfy { $0.span.mood != .needsYou })   // the newest mood has not begun to show yet
        let settled = MascotFrame(time: 200, mood: .needsYou, moodStart: 100.1, before: before)
        #expect(settled.blend(over: 0.45).map(\.span.mood) == [.needsYou])
    }

    /// A change of mood or a stir shows nothing at the instant it happens, in any form: the picture goes on
    /// from what it was. A form that looks at the frame's mood or stir directly, past the blend, fails here.
    @Test(arguments: looks) func nothingJumpsWhenSomethingHappens(look: MascotLook) {
        for (mood, quiet) in [(Mood.working, 40.0), (.working, 3), (.listening, 30), (.idle, 50), (.needsYou, 7.3), (.sleep, 100)] {
            var trail = MascotTrail(at: 0)
            trail.note(mood: mood, since: 1000, stirred: 1000)
            let now = 1000 + quiet
            let was = Self.shapes(trail.frame(at: now, look: look))
            var stirred = trail
            stirred.note(mood: mood, since: 1000, stirred: now)
            #expect(Self.shapes(stirred.frame(at: now, look: look)) == was, "\(look.form) \(mood): a stir after \(quiet) s shows at once")
            #expect(Mascot.stillFor(stirred.frame(at: now + 0.2, look: look)) == 0, "\(look.form) \(mood): the blend to a stir is not drawn")
            for next in Mood.allCases where next != mood {
                var changed = trail
                changed.note(mood: next, since: now, stirred: now)
                if Self.shapes(changed.frame(at: now, look: look)) != was {
                    Issue.record("\(look.form) \(mood) to \(next) after \(quiet) s shows at once")
                }
            }
        }
    }

    @Test func aStirContinuesTheMood() {
        var trail = MascotTrail(at: 0)
        #expect(trail.spans.count == 1 && trail.frame(at: 5).mood == .idle && trail.frame(at: 5).blend(over: 0.45).count == 1)
        trail.note(mood: .working, since: 100, stirred: 100)
        trail.note(mood: .working, since: 100, stirred: 100.3)   // too close to the mood's start: the same stir
        #expect(trail.spans.count == 2 && trail.frame(at: 101).stirred == 100)
        trail.note(mood: .working, since: 100, stirred: 130)     // a stir long after: a span of the same mood, the same age
        trail.note(mood: .working, since: 100, stirred: 130)
        #expect(trail.spans.count == 3)
        let frame = trail.frame(at: 130.1)
        #expect(frame.mood == .working && frame.moodStart == 100 && frame.stirred == 130 && frame.before.count == 2)
        let mix = frame.blend(over: 0.45)
        #expect(mix.count == 2 && mix[0].span.stirred == 100 && mix[1].span.stirred == 130)
        #expect(abs(mix[0].weight + mix[1].weight - 1) < 1e-9 && mix[1].weight > 0.05 && mix[1].weight < 0.5)
        #expect(trail.frame(at: 131).blend(over: 0.45).map(\.span.stirred) == [130])
        // A one-shot asked for again is a new mood, not a stir: it starts over.
        trail.note(mood: .done, since: 140, stirred: 140)
        trail.note(mood: .done, since: 150, stirred: 150)
        #expect(trail.spans.suffix(2).map(\.start) == [140, 150] && trail.frame(at: 150.1).blend(over: 0.45).count == 2)
        for step in 0..<40 { trail.note(mood: .working, since: 200, stirred: 200 + Double(step)) }
        #expect(trail.spans.count == 6)
    }

    @Test func motionCurvesAreExactAtTheirEnds() {
        #expect(Motion.swell(0) == 0 && Motion.swell(1) == 0 && Motion.swell(1.7) == 0 && Motion.swell(0.5) == 1)
        #expect(Motion.smooth(-1) == 0 && Motion.smooth(2) == 1 && Motion.smoother(1) == 1)
        #expect(Motion.window(12.5, period: 5, length: 1).progress == nil && abs(Motion.window(12.5, period: 5, length: 1).next - 2.5) < 1e-9)
        #expect(Motion.window(10.5, period: 5, length: 1).progress == 0.5 && Motion.window(10.5, period: 5, length: 1).next == 0)
        #expect((0..<200).allSatisfy { (0..<1).contains(Motion.hash($0, 7)) && abs(Motion.noise(Double($0) * 0.37, seed: 3)) <= 1 })
    }

    @Test func looksComeFromSettings() {
        var settings = Settings()
        #expect(settings.look == MascotLook())
        settings.form = "no such form"; settings.accent = "pink"
        #expect(settings.look.form == MascotLook().form && settings.look.accent == RGBA(hex: 0xFF6BA8))
        #expect(AccentPreset.color("#0a84ff") == RGBA(hex: 0x0A84FF) && AccentPreset.color("0A84FF") == RGBA(hex: 0x0A84FF))
        #expect(AccentPreset.color("") == nil && AccentPreset.color("#12345") == nil && AccentPreset.color("zzzzzz") == nil)
        #expect(AccentPreset.setting(for: RGBA(hex: 0x0A84FF)) == "#0A84FF")
        #expect(settings.reducesMotion(system: true) && !settings.reducesMotion(system: false) && !settings.isLively(system: false))
        settings.motion = "lively"
        #expect(settings.isLively(system: false) && !settings.isLively(system: true))
        let turned = RGBA(hex: 0x0A84FF).shifted(hue: 0)
        #expect(abs(turned.r - 0x0A / 255.0) < 1e-6 && abs(turned.g - 0x84 / 255.0) < 1e-6 && abs(turned.b - 1) < 1e-6)
    }

    @Test func anAccentChangesHisLight() {
        for look in Self.looks {
            var pink = look
            pink.accent = RGBA(hex: 0xFF6BA8)
            #expect(Self.shapes(Self.frame(pink, .idle, after: 30)) != Self.shapes(Self.frame(look, .idle, after: 30)))
        }
    }

    @Test func aStirWakesTheWhirl() {
        let stirred = Self.frame(MascotLook(), .working, after: 300, quietFor: 0.5)
        #expect(Mascot.stillFor(stirred) == 0)
        var next = stirred
        next.time += 0.1
        #expect(Self.shapes(next) != Self.shapes(stirred))
        #expect(Mascot.stillFor(Self.frame(MascotLook(), .working, after: 300)) == .infinity)
    }
}
