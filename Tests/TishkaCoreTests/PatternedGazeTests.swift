import Foundation
import Testing
@testable import TishkaCore
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The Gaze in a pattern of the user's own.
@Suite struct PatternedGazeTests {
    /// Two patterns built alike, and one that is not: a third of each.
    static let wedge = "M 150 40 L 175 80 C 165 90 135 90 125 80 Z", fang = "M 150 20 L 190 120 C 180 140 120 140 110 120 Z"
    static let bar = "M 140 30 L 160 30 L 160 90 L 140 90 Z"

    @Test func pathDataIsReadOrRefused() throws {
        let path = try #require(VectorPath(svg: "M10,20 L 30 40 50 60C1 2 3 4 5.5 -6e1 Z"))
        #expect(path.elements == [.move(CGPoint(x: 10, y: 20)), .line(CGPoint(x: 30, y: 40)), .line(CGPoint(x: 50, y: 60)),
                                  .cubic(CGPoint(x: 5.5, y: -60), control1: CGPoint(x: 1, y: 2), control2: CGPoint(x: 3, y: 4)), .close])
        for bad in ["m 1 2", "M 1", "M 1 2 L 3", "M 1 2 C 1 2 3 4", "1 2", "M 1 2 Z 3 4", "M 1 2 A 1 1 0 0 1 2 2", "M nan 2", "M 1e9 2", "M 1 inf", "hello"] {
            #expect(VectorPath(svg: bad) == nil, "\(bad)")
        }
        #expect(VectorPath(svg: "")?.isEmpty == true)
    }

    @Test func aPatternComesFromTheSettings() {
        var settings = Settings()
        settings.form = "gaze"
        #expect(settings.look.iris == nil)
        settings.iris = Self.wedge
        #expect(settings.look.iris != nil && settings.look.iris?.awake == settings.look.iris?.rest)
        settings.irisAwake = Self.fang
        #expect(settings.look.iris?.awake == VectorPath(svg: Self.fang))
        settings.irisAwake = "not a path"
        #expect(settings.look.iris?.awake == settings.look.iris?.rest)
        settings.iris = "not a path"   // his own eyes then
        #expect(settings.look == MascotLook(form: .gaze))
    }

    @Test func aPatternIsPutOnFromAFile() {
        var settings = Settings()
        settings.accent = "pink"
        let drawing = Array(repeating: Self.wedge, count: 1000).joined(separator: " ")
        for bad in ["", "[]", "{}", #"{"iris": "\#(drawing)"}"#, #"{"iris": 5}"#, #"{"iris": "not a path"}"#, #"{"irisAwake": "M 1 2 Z"}"#] {
            let worn = settings.wear(Data(bad.utf8))
            #expect(!worn && settings.form == "whirl" && settings.iris.isEmpty, "\(bad)")
        }
        let worn = settings.wear(Data(#"{"iris": "\#(Self.wedge)", "irisAwake": "\#(Self.fang)", "language": "ru"}"#.utf8))
        #expect(worn && settings.look == MascotLook(form: .gaze, accent: AccentPreset.color("pink"), iris: IrisPattern(rest: Self.wedge, awake: Self.fang)))
        #expect(settings.language == Settings().language)   // it is a pattern, not a change of settings
    }

    @Test func onePatternFlowsIntoTheOther() throws {
        let alike = try #require(IrisPattern(rest: Self.wedge, awake: Self.fang)), halfway = alike.laid(0.5, turn: 0, radius: 150)
        #expect(halfway.count == 1 && halfway[0].share == 1 && halfway[0].path.elements.count == 12)
        guard case .move(let tip) = halfway[0].path.elements[0] else { return #expect(Bool(false)) }
        #expect(abs(Double(tip.x)) < 1e-9 && abs(Double(tip.y) + 120) < 1e-9)   // between 40 and 20, counted from the pupil
        let unlike = try #require(IrisPattern(rest: Self.wedge, awake: Self.bar))
        #expect(unlike.laid(0.25, turn: 0, radius: 150).map(\.share) == [0.75, 0.25] && unlike.laid(1, turn: 0, radius: 150).map(\.share) == [1])
    }

    /// He rests as he was drawn, however long he has been turning.
    @Test func everyTurnEndsWhereItBegan() {
        for mood in Mood.allCases {
            for start in [0.0, 3.7, 1234.56] {
                let frame = MascotFrame(time: start + 600.2, mood: mood, moodStart: start, stirred: start + 480.3, look: MascotLook(form: .gaze))
                guard PatternedGaze.stillFor(frame) > 0 else { continue }
                let thirds = PatternedGaze.pose(in: frame).turn / PatternedGaze.third
                #expect(abs(thirds - thirds.rounded()) < 1e-6, "\(mood) from \(start)")
            }
        }
    }

    /// Whatever follows whatever, mostly before the last change has shown in full: from one frame to the next the pattern
    /// turns a little, and never springs. (Not quicker still: a trail remembers six moods.)
    @Test(arguments: [false, true]) func theTurnNeverSprings(lively: Bool) {
        for run in 0..<100 {
            var trail = MascotTrail(at: 0), time = 1000 + Double(run) * 13.7, next = time, last: Double?, moods = 0
            let end = time + 14
            while time < end {
                if time >= next {
                    let mood = Mood.allCases[Int(Motion.hash(run, moods) * Double(Mood.allCases.count))]
                    let now = trail.spans[trail.spans.count - 1]
                    trail.note(mood: mood, since: mood == now.mood ? now.start : time, stirred: time)
                    moods += 1
                    next = time + (Motion.hash(run, 1000 + moods) < 0.6 ? 0.25 + 0.3 * Motion.hash(run, 2000 + moods) : 3 * Motion.hash(run, 3000 + moods))
                }
                let turn = PatternedGaze.pose(in: trail.frame(at: time, lively: lively, look: MascotLook(form: .gaze))).turn
                if let last {
                    let step = (turn - last).remainder(dividingBy: PatternedGaze.third)
                    if abs(step) > 0.16 { Issue.record("run \(run): \(step) at \(time) of \(trail.spans.map(\.mood))"); return }
                }
                last = turn; time += 1.0 / 240
            }
        }
    }
}
