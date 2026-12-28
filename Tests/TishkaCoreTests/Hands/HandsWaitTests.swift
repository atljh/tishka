import Foundation
import Testing
@testable import TishkaCore

/// How long the model wants to wait is a guess: he goes on once the screen has settled.
@MainActor @Suite struct HandsWaitTests {
    /// How long a wait of `seconds` took, in ms, while the screen changes at these times after it began.
    private func waited(_ seconds: Double, after press: Bool = false, changes: [Int]) async -> Int {
        let clock = LeapingClock(), rig = Rig(clock: clock)
        rig.show(fiveLinks)
        var began: Int?, ended = 0, left = changes
        let turn = {
            guard let began else { return }
            while let next = left.first, clock.passed - began >= next {
                left.removeFirst()
                rig.show([button(1, "Item at \(next)")] + fiveLinks.dropFirst())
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
}
