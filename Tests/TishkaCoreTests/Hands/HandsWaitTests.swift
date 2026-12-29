import Foundation
import Testing
@testable import TishkaCore

/// How long the model wants to wait is a guess: he goes on once the screen has settled.
@MainActor @Suite struct HandsWaitTests {
    /// How long a wait of `seconds` took, in ms, while the screen changes at these times after it began.
    private func waited(_ seconds: Double, after press: Bool = false, changes: [Int]) async -> Int {
        let clock = LeapingClock(), rig = Rig(clock: clock), rest = Array(fiveLinks[1...3]) + [button(5, "Item 5")]
        rig.show([fiveLinks[0]] + rest)
        var began: Int?, ended = 0, left = changes
        let turn = {
            guard let began else { return }
            while let next = left.first, clock.passed - began >= next {
                left.removeFirst()
                rig.show([button(1, "Item at \(next)")] + rest)
            }
            ended = clock.passed
        }
        rig.desktop.during = { _ in began = clock.passed; turn() }
        rig.desktop.whileReading = {
            if !press, !rig.desktop.compared.isEmpty, began == nil { began = clock.passed }
            if rig.llm.requests.count < 2 { turn() }
        }
        rig.llm.then(.reply(.calls(press ? [Tool.press(5), Tool.wait(seconds)] : [Tool.wait(seconds)])), .says("Done."))
        _ = await rig.engine.run(task: "look at item 5")
        return ended - (began ?? 0)
    }

    @Test func itIsOverOnceTheScreenHasChangedAndKeepsStill() async {
        let took = await waited(5, changes: [500])
        #expect((1300...1600).contains(took), "\(took)")
    }

    @Test func whatCameBeforeTheWaitBeganCountsAsWell() async {
        let took = await waited(5, after: true, changes: [0])
        #expect((800...1200).contains(took), "\(took)")
    }

    @Test func whereNothingChangesOrAllOfItMovesItTakesItsTime() async {
        let still = await waited(3, changes: [])
        #expect((2800...3100).contains(still), "\(still)")
        let moving = await waited(3, changes: Array(stride(from: 0, to: 6000, by: 300)))
        #expect((2800...3100).contains(moving), "\(moving)")
    }

    /// The suggestions under an address close at once, and the page comes when its server answers.
    @Test func theEchoOfAReturnIsNotThePage() async {
        let clock = LeapingClock(), rig = Rig(clock: clock)
        rig.show(fiveLinks)
        var began: Int?
        let page = { rig.show([button(1, "Welcome")], windows: [HandsWindow(app: "TextEdit", title: "Example", front: true)]) }
        rig.desktop.during = { _ in
            began = clock.passed
            rig.show(Array(fiveLinks.dropLast()))
        }
        rig.desktop.whileReading = { if let began, clock.passed - began >= 1500 { page() } }
        var asked = 0
        rig.llm.before { n in if n == 2 { await MainActor.run { asked = clock.passed } } }
        rig.llm.then(.calls(Tool.key("return"), Tool.wait(5)), .says("Done."))
        rig.answers = [true]
        _ = await rig.engine.run(task: "open the page")
        let took = asked - (began ?? 0)
        #expect((2300...2700).contains(took), "\(took)")
    }

    /// It has loaded while the model was thinking about how long that may take.
    @Test func aWaitForWhatIsThereAlreadyIsShort() async {
        let clock = LeapingClock(), rig = Rig(clock: clock)
        rig.show(fiveLinks)
        var began = 0, asked = 0
        rig.llm.before { n in
            await MainActor.run {
                if n == 1 {
                    rig.show([button(1, "Loaded")])
                    began = clock.passed
                } else { asked = clock.passed }
            }
        }
        rig.llm.then(.calls(Tool.wait(5)), .says("Done."))
        _ = await rig.engine.run(task: "read it")
        #expect((800...1100).contains(asked - began), "\(asked - began)")
    }

    /// For a download or a build: a quiet screen says nothing about that.
    @Test func aLongWaitIsMeant() async {
        let clock = LeapingClock(), rig = Rig(clock: clock)
        rig.show(fiveLinks)
        rig.llm.then(.calls(Tool.press(5), Tool.wait(20)), .says("Done."))
        rig.desktop.during = { _ in rig.show([button(1, "Other")]) }
        let start = clock.passed
        _ = await rig.engine.run(task: "look at item 5")
        #expect(clock.passed - start >= 20_000)
    }

    private nonisolated static let hover: (String, JSONValue) = ("move", ["x": 5, "y": 5, "say": ""])
    /// Before the next look he gives what he did a moment to show, a menu under the pointer too: not where he has only looked, nor
    /// where he has waited for it already.
    @Test(arguments: [([Tool.press(5)], true), ([Tool.press(5), Tool.screenshot], true), ([Tool.wait(1), Tool.press(5)], true),
                      ([Self.hover], true), ([Tool.wait(1), Self.hover], true), ([Self.hover, Tool.wait(1)], false),
                      ([Tool.press(5), Tool.wait(1)], false), ([Tool.screenshot], false), ([Tool.wait(1)], false)] as [([(String, JSONValue)], Bool)])
    func onlyWhatMayStillBeMovingIsWaitedForAtTheEndOfAStep(calls: [(String, JSONValue)], pauses: Bool) async {
        func took(_ settle: TimeInterval) async -> Int {
            var some = HandsPauses.none
            some.settle = settle
            let clock = LeapingClock(), rig = Rig(clock: clock, pauses: some)
            rig.show(fiveLinks)
            rig.llm.then(.reply(.calls(calls)), .says("Done."))
            let start = clock.passed
            _ = await rig.engine.run(task: "look at item 5")
            #expect(rig.llm.requests.count == 2)
            return clock.passed - start
        }
        let with = await took(0.25), without = await took(0)
        #expect(with - without == (pauses ? 250 : 0), "\(with) and \(without)")
    }
}
