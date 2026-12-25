import Foundation
import Testing
@testable import TishkaCore

@MainActor @Suite struct AmbientFocusTests {
    private func isStart(_ text: String?) -> Bool { AmbientRig.isLine(text, "Focus · 25 min", "Фокус · 25 мин") }
    private func isBreak(_ text: String?) -> Bool { AmbientRig.isLine(text, "Break · 5 min", "Перерыв · 5 мин") }
    private func isOff(_ text: String?) -> Bool { AmbientRig.isLine(text, "Focus off", "Фокус выключен") }

    @Test func startingShowsALineAndATileWithTheEnd() {
        let rig = AmbientRig()
        rig.engine.focus(true)
        #expect(rig.said.count == 1 && isStart(rig.said.first?.text))
        #expect(rig.cards.count == 1)
        #expect(rig.cards.first?.id == "focus" && rig.cards.first?.kind == .focus)
        #expect(rig.cards.first?.at == AmbientRig.at(12, 25))
        #expect(rig.cards.first?.held == [])
        #expect(rig.engine.focusPhase == .work(until: AmbientRig.at(12, 25)))
        #expect(rig.engine.mood == .focus)
        #expect(rig.wakeAt == AmbientRig.at(12, 25), "one wake-up, when the block ends")
    }

    @Test func aBlockEndsInABreakAndTheNextBlockStartsByItself() {
        let rig = AmbientRig()
        rig.engine.focus(true)
        rig.take()

        rig.minutes(25)
        #expect(rig.said.count == 1 && isBreak(rig.said.first?.text))
        #expect(rig.said.first?.icon == .figure)
        #expect(rig.outputs.contains(.removeCard("focus")), "nothing was held: the tile goes")
        #expect(rig.engine.focusPhase == .rest(until: AmbientRig.at(12, 30)))
        #expect(rig.engine.mood == .idle, "the mood is focus only during a work block")

        rig.take()
        rig.minutes(5)
        #expect(rig.said.count == 1 && isStart(rig.said.first?.text))
        #expect(rig.engine.focusPhase == .work(until: AmbientRig.at(12, 55)))
        #expect(rig.cards.last?.at == AmbientRig.at(12, 55))

        rig.take()
        rig.minutes(60)
        #expect(rig.said.count == 4, "it goes on until stopped: break, block, break, block")
    }

    @Test func nudgesThatAreNotUrgentAreHeldAndCountedOnTheTile() {
        let rig = AmbientRig(AmbientRig.quiet { $0.water = true; $0.music = true; $0.health = true })
        rig.minutes(40)
        rig.engine.focus(true)
        rig.take()

        rig.engine.player(.spotify, Track(player: "Spotify", name: "Midnight City", artist: "M83", playing: true))
        rig.minutes(5)                                    // the water nudge falls inside the block
        #expect(rig.said.isEmpty)
        #expect(rig.cards.last?.held.count == 2)
        #expect(rig.cards.last?.held.first == "Midnight City — M83")
        #expect(rig.cards.last?.at == AmbientRig.at(13, 5), "still the running block's tile")

        rig.engine.power(PowerReading(percent: 9, onBattery: true))
        #expect(rig.said.count == 1, "the battery does not wait")
    }

    @Test func whatWasHeldStaysAsATileAfterTheBlock() {
        let rig = AmbientRig(AmbientRig.quiet { $0.music = true })
        rig.engine.focus(true)
        rig.engine.player(.spotify, Track(player: "Spotify", name: "Intro", artist: "The xx", playing: true))
        rig.take()

        rig.minutes(25)
        let heldBack = rig.cards.last { $0.id == "focus" }
        #expect(heldBack?.at == nil, "no end time: the block is over")
        #expect(heldBack?.held == ["Intro — The xx"])
        #expect(["Held back", "Отложено"].contains(heldBack?.title))
        #expect(!rig.outputs.contains(.removeCard("focus")))

        rig.take()
        rig.minutes(5)                                    // the next block starts clean
        #expect(rig.cards.last?.held == [])
        #expect(rig.cards.last?.at == AmbientRig.at(12, 55))
    }

    @Test func stoppingABlockSaysSoAndSettlesTheTile() {
        let rig = AmbientRig()
        rig.engine.focus(true)
        rig.minutes(10)
        rig.take()
        rig.engine.focus(false)
        #expect(rig.said.count == 1 && isOff(rig.said.first?.text))
        #expect(rig.outputs.contains(.removeCard("focus")))
        #expect(rig.engine.focusPhase == .off)
        #expect(rig.wakeAt == nil)
        rig.minutes(60)
        #expect(rig.said.count == 1, "nothing starts again")
    }

    @Test func stoppingDuringTheBreakCancelsTheNextBlockQuietly() {
        let rig = AmbientRig()
        rig.engine.focus(true)
        rig.minutes(27)
        #expect(rig.engine.focusPhase == .rest(until: AmbientRig.at(12, 30)), "the break is a state of its own, so the menu can offer Stop")
        rig.take()
        rig.engine.focus(false)
        #expect(rig.outputs.isEmpty)
        #expect(rig.engine.focusPhase == .off)
        rig.minutes(60)
        #expect(rig.outputs.isEmpty)
    }

    @Test func stoppingWhenNothingRunsDoesNothing() {
        let rig = AmbientRig()
        rig.engine.focus(false)
        #expect(rig.outputs.isEmpty)
    }

    @Test func startingAgainDuringABlockRestartsItSilently() {
        let rig = AmbientRig(AmbientRig.quiet { $0.music = true })
        rig.engine.focus(true)
        rig.engine.player(.spotify, Track(player: "Spotify", name: "Intro", artist: "The xx", playing: true))
        rig.minutes(10)
        rig.take()
        rig.engine.focus(true)
        #expect(rig.said.isEmpty)
        #expect(rig.cards == [Card(id: "focus", kind: .focus, title: rig.cards[0].title, at: AmbientRig.at(12, 35), held: [])])
    }

    @Test func startingDuringTheBreakBeginsABlockNow() {
        let rig = AmbientRig()
        rig.engine.focus(true)
        rig.minutes(26)
        rig.take()
        rig.engine.focus(true)
        #expect(rig.said.count == 1 && isStart(rig.said.first?.text))
        #expect(rig.engine.focusPhase == .work(until: AmbientRig.at(12, 51)))
    }

    @Test func blockAndBreakFollowTheWallClockAcrossSleep() {
        // The Mac slept from 12:10 to 12:27: the block ended at 12:25 while it slept.
        let asleep = AmbientRig()
        asleep.engine.focus(true)
        asleep.minutes(10)
        asleep.take()
        asleep.now = AmbientRig.at(12, 27)
        asleep.engine.tick()                              // the shell calls this on wake
        #expect(asleep.said.count == 1 && isBreak(asleep.said.first?.text))
        #expect(asleep.engine.focusPhase == .rest(until: AmbientRig.at(12, 30)), "the break began when the block ended")

        // Slept through the break as well: no break to announce, a new block from now.
        let longer = AmbientRig()
        longer.engine.focus(true)
        longer.take()
        longer.now = AmbientRig.at(14)
        longer.engine.tick()
        #expect(longer.said.count == 1 && isStart(longer.said.first?.text))
        #expect(longer.engine.focusPhase == .work(until: AmbientRig.at(14, 25)))
    }

    @Test func aClockSetBackMakesNoBlockLonger() {
        let rig = AmbientRig()
        rig.engine.focus(true)
        rig.minutes(10)
        rig.now -= 3600
        rig.engine.tick()   // the shell hears of it
        #expect(rig.engine.focusPhase == .work(until: rig.now + 25 * 60))
        #expect(rig.cards.last?.at == rig.now + 25 * 60 && rig.wakeAt == rig.now + 25 * 60, "and the tile says so")
        rig.minutes(26)
        rig.now -= 3600
        rig.engine.tick()
        #expect(rig.engine.focusPhase == .rest(until: rig.now + 5 * 60))
    }

    @Test func theHeldListKeepsOnlyTheNewestLines() {
        let rig = AmbientRig(AmbientRig.quiet { $0.music = true })
        rig.engine.focus(true)
        for number in 1...30 {
            rig.engine.player(.spotify, Track(player: "Spotify", name: "Song \(number)", artist: "", playing: true))
        }
        #expect(rig.cards.last?.held.count == 20)
        #expect(rig.cards.last?.held.last == "Song 30")
    }
}
