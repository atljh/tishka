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
    static func frame(_ form: MascotForm, _ mood: Mood, after seconds: Double, quietFor: Double? = nil, reduced: Bool = false,
                      accent: RGBA? = nil) -> MascotFrame {
        let time = t0 + seconds
        return MascotFrame(time: time, mood: mood, moodStart: t0, stirred: quietFor.map { time - $0 } ?? t0, reducedMotion: reduced,
                           look: MascotLook(form: form, accent: accent))
    }

    static func shapes(_ frame: MascotFrame, _ style: MascotStyle = .face, _ size: Double = 26) -> [VectorShape] {
        Mascot.draw(frame, style: style, size: size).shapes
    }

    @Test(arguments: MascotForm.allCases) func sameFrameSamePicture(form: MascotForm) {
        for mood in Mood.allCases {
            for seconds in [0.0, 0.2, 1.1, 30] {
                let frame = Self.frame(form, mood, after: seconds)
                #expect(Self.shapes(frame) == Self.shapes(frame), "\(form) \(mood) +\(seconds)")
            }
        }
    }

    /// If he says nothing changes for a while, nothing does: that promise is what lets the shell stop drawing.
    @Test(arguments: MascotForm.allCases) func stillMeansStill(form: MascotForm) {
        for mood in Mood.allCases {
            for reduced in [false, true] {
                let moments = (0..<360).map { Double($0) / 30 } + [30, 61, 75.3, 100, 400]
                for seconds in moments {
                    let frame = Self.frame(form, mood, after: seconds, reduced: reduced)
                    let still = Mascot.stillFor(frame)
                    #expect(still >= 0)
                    guard still > 0 else { continue }
                    var later = frame
                    later.time += min(still, 3) * 0.9
                    if Self.shapes(later) != Self.shapes(frame) {
                        Issue.record("\(form) \(mood) +\(seconds)\(reduced ? " (reduced motion)" : ""): said still for \(still) s, but the picture changed")
                        break
                    }
                }
            }
        }
    }

    /// At rest he costs next to nothing: a breath now and then, a call now and then, otherwise no drawing at all.
    @Test(arguments: MascotForm.allCases) func restsWhenNothingHappens(form: MascotForm) {
        for (mood, limit) in [(Mood.idle, 0.25), (.sleep, 0.25), (.working, 0.05), (.listening, 0.05), (.needsYou, 0.25)] {
            let steps = 1800   // a minute, starting a minute after the mood began
            let moving = (0..<steps).filter { Mascot.stillFor(Self.frame(form, mood, after: 60 + Double($0) / 30)) == 0 }.count
            #expect(Double(moving) / Double(steps) <= limit, "\(form) \(mood): moving \(moving * 100 / steps)% of a quiet minute")
        }
    }

    @Test(arguments: MascotForm.allCases) func oneShotsComeToRest(form: MascotForm) {
        for (mood, seconds) in [(Mood.done, 2.6), (.failed, 2.8), (.dance, 8.0)] {
            #expect(Mascot.stillFor(Self.frame(form, mood, after: seconds)) > 0, "\(form) \(mood) is still moving when the island moves on")
        }
    }

    @Test(arguments: MascotForm.allCases) func reducedMotionOnlyCrossFades(form: MascotForm) {
        for mood in Mood.allCases {
            #expect(Mascot.stillFor(Self.frame(form, mood, after: 1, reduced: true)) > 0.5, "\(form) \(mood)")
        }
    }

    /// Glow included: a blurred shape reaches about two radii past its outline.
    @Test(arguments: MascotForm.allCases) func staysInsideTheBox(form: MascotForm) {
        for (style, size) in [(MascotStyle.face, 22.0), (.face, 26), (.face, 30), (.full, 52), (.full, 128)] {
            let slack = size * 0.02 + 0.5
            for mood in Mood.allCases {
                for seconds in [0.1, 0.3, 0.6, 1.0, 1.6, 2.4, 4, 30] {
                    for quiet in [nil, 0.4] as [Double?] {
                        for shape in Self.shapes(Self.frame(form, mood, after: seconds, quietFor: quiet), style, size) {
                            let reach = (shape.stroke?.width ?? 0) / 2 + shape.blur * 2
                            // Measured as if the box were square: x is brought back by the extra width.
                            let extra = size * (form.aspect - 1)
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
                                Issue.record("\(form) \(mood) +\(seconds) at \(size) pt: reaches \(low - reach)…\(high + reach)")
                                return
                            }
                        }
                    }
                }
            }
        }
    }

    @Test(arguments: MascotForm.allCases) func modestNumberOfShapes(form: MascotForm) {
        for mood in Mood.allCases {
            for seconds in [0.3, 1.0, 2.0] {
                #expect(Self.shapes(Self.frame(form, mood, after: seconds, quietFor: 0.3), .full, 128).count <= 80, "\(form) \(mood)")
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
        for form in MascotForm.allCases {
            #expect(Self.shapes(Self.frame(form, .idle, after: 30, accent: RGBA(hex: 0xFF6BA8))) != Self.shapes(Self.frame(form, .idle, after: 30)))
        }
    }

    @Test func aStirWakesTheWhirl() {
        let stirred = Self.frame(.whirl, .working, after: 300, quietFor: 0.5)
        #expect(Mascot.stillFor(stirred) == 0)
        var next = stirred
        next.time += 0.1
        #expect(Self.shapes(next) != Self.shapes(stirred))
        #expect(Mascot.stillFor(Self.frame(.whirl, .working, after: 300)) == .infinity)
    }
}
