import Foundation
import Testing
@testable import TishkaCore

@MainActor @Suite struct AmbientBreaksTests {
    private func water(at start: Date = AmbientRig.at(12)) -> AmbientRig {
        AmbientRig(AmbientRig.quiet { $0.water = true }, at: start)
    }

    private func bed(at start: Date) -> AmbientRig {
        AmbientRig(AmbientRig.quiet { $0.bed = true }, at: start)
    }

    private func waterNudges(_ rig: AmbientRig) -> Int { rig.said.filter { $0.icon == .glass }.count }
    private func bedNudges(_ rig: AmbientRig) -> Int { rig.said.filter { $0.icon == .moon }.count }

    // MARK: Water

    @Test func waterComesEveryFortyFiveMinutes() {
        let rig = water()
        rig.minutes(44)
        #expect(rig.said.isEmpty)
        rig.minutes(1)
        #expect(waterNudges(rig) == 1)
        #expect(AmbientRig.isLine(rig.said.first?.text, "Water break", "Пора попить воды"))
        rig.minutes(44)
        #expect(waterNudges(rig) == 1)
        rig.minutes(1)
        #expect(waterNudges(rig) == 2)
    }

    @Test func waterWakesTheAppOnlyAtItsDeadline() {
        let rig = water()
        #expect(rig.wakeAt == AmbientRig.at(12, 45), "one wake-up at the deadline, nothing in between")
    }

    @Test func timeAwayDoesNotCountTowardsWater() {
        let rig = water()
        rig.minutes(40)
        rig.idle = 600                       // walked away; the screen stays on
        rig.minutes(15.5)                    // 12:55:30, and back at the desk
        rig.idle = 0
        #expect(rig.said.isEmpty, "nobody to nudge at 12:45")
        rig.minutes(34)                      // 13:29:30
        #expect(rig.said.isEmpty)
        rig.minutes(1)                       // 13:30, the end of the window that began then
        #expect(waterNudges(rig) == 1)
    }

    /// A film, a presentation, a screen that never sleeps: nobody touches the Mac for two days.
    @Test func whoIsAwayIsNotLookedForEveryMinute() {
        let rig = water()
        rig.idle = 600
        rig.minutes(45)
        #expect(rig.wakeAt == AmbientRig.at(13, 30), "away at the deadline: the next one is the next to look at")
        rig.advance(48 * 3600)
        #expect(rig.said.isEmpty && rig.wakes == 65)
    }

    @Test func wakingFromSleepRestartsTheWaterWindow() {
        let rig = water()
        rig.minutes(30)
        rig.engine.absence(.systemAsleep, true)
        #expect(rig.wakeAt == nil, "asleep: nothing to wake up for")
        rig.minutes(10)
        rig.engine.absence(.systemAsleep, false)          // 12:40
        rig.minutes(44)
        #expect(rig.said.isEmpty, "the 45 minutes started over at wake")
        rig.minutes(1)
        #expect(waterNudges(rig) == 1)
    }

    @Test func aLockedScreenIsAwayUntilEveryReasonIsGone() {
        let rig = water()
        rig.minutes(10)
        rig.engine.absence(.locked, true)
        rig.minutes(1)
        rig.engine.absence(.displayAsleep, true)
        rig.minutes(9)
        rig.engine.absence(.displayAsleep, false)         // the display woke, the screen is still locked
        #expect(rig.wakeAt == nil)
        rig.minutes(1)
        rig.engine.absence(.locked, false)                // 12:21
        #expect(rig.wakeAt == AmbientRig.at(13, 6))
        rig.minutes(45)
        #expect(waterNudges(rig) == 1)
    }

    @Test func switchingWaterOnNeverNudgesAtOnce() {
        let rig = water()
        rig.minutes(10)
        rig.engine.settings.water = false
        #expect(rig.wakeAt == nil, "off: no timer at all")
        rig.minutes(50)
        #expect(rig.said.isEmpty)
        rig.engine.settings.water = true                  // 13:00
        rig.minutes(44)
        #expect(rig.said.isEmpty)
        rig.minutes(1)
        #expect(waterNudges(rig) == 1)
    }

    @Test func waterIsHeldBackDuringFocus() {
        let rig = water()
        rig.minutes(30)
        rig.engine.focus(true)
        rig.take()
        rig.minutes(15)
        #expect(rig.said.isEmpty)
        #expect(rig.cards.last?.held.count == 1, "counted on the focus tile instead")
    }

    // MARK: Bedtime

    @Test func bedtimeNudgesFromMidnightToFiveEveryTwentyMinutes() {
        let rig = bed(at: AmbientRig.at(23, 30))
        #expect(rig.wakeAt == AmbientRig.at(0) + 24 * 3600, "before midnight: one wake-up, at midnight")
        rig.minutes(29)
        #expect(rig.said.isEmpty)
        rig.minutes(1)                                    // 00:00
        #expect(bedNudges(rig) == 1)
        #expect(AmbientRig.isLine(rig.said.first?.text, "It's midnight. Bed?", "Уже полночь. Спать?"))
        rig.minutes(19)
        #expect(bedNudges(rig) == 1)
        rig.minutes(1)                                    // 00:20
        #expect(bedNudges(rig) == 2)
        rig.minutes(280)                                  // 05:00
        #expect(bedNudges(rig) == 15, "00:00 to 04:40, every 20 minutes")
        rig.minutes(18 * 60)                              // 23:00
        #expect(bedNudges(rig) == 15, "none during the day")
        rig.minutes(60)
        #expect(bedNudges(rig) == 16, "and again the next midnight")
    }

    @Test func launchedAtNightNudgesAtOnceWithTheHour() {
        let rig = bed(at: AmbientRig.at(2, 10))
        #expect(bedNudges(rig) == 1)
        #expect(AmbientRig.isLine(rig.said.first?.text, "It's 2 am. Bed?", "Уже 2 часа ночи. Спать?"))
    }

    @Test func bedtimeWaitsWhileNobodyIsThere() {
        let rig = bed(at: AmbientRig.at(23, 50))
        rig.idle = 900
        rig.minutes(30)                                   // 00:20, nobody at the desk
        #expect(rig.said.isEmpty)
        rig.idle = 0
        rig.minutes(19)
        #expect(rig.said.isEmpty)
        rig.minutes(1)
        #expect(bedNudges(rig) == 1, "at the next of his twenty minutes")
    }

    @Test func aNightWithNobodyThereIsAWakeUpEveryTwentyMinutes() {
        let rig = bed(at: AmbientRig.at(23, 30))
        rig.idle = 900
        rig.advance(24 * 3600)
        #expect(rig.said.isEmpty && rig.wakes == 16, "00:00 to 05:00, then none until midnight")
    }

    @Test func unlockingAtNightDoesNotRepeatARecentNudge() {
        let rig = bed(at: AmbientRig.at(1))
        #expect(bedNudges(rig) == 1)
        rig.minutes(5)
        rig.engine.absence(.locked, true)
        rig.minutes(1)
        rig.engine.absence(.locked, false)                // 01:06
        #expect(bedNudges(rig) == 1, "twenty minutes have not passed")
        rig.minutes(14)
        #expect(bedNudges(rig) == 2)
    }

    @Test func switchingBedtimeOnWaitsTwentyMinutes() {
        let rig = AmbientRig(at: AmbientRig.at(1))
        rig.minutes(30)
        #expect(rig.said.isEmpty)
        rig.engine.settings.bed = true                    // 01:30
        #expect(rig.said.isEmpty)
        rig.minutes(20)
        #expect(bedNudges(rig) == 1)
    }

    @Test func bedtimeNamesTheHour() {
        let lines = (0...4).map { AmbientEngine.bedLine(hour: $0) }
        #expect(Set(lines).count == 5)
        #expect(AmbientRig.isLine(lines[1], "It's 1 am. Bed?", "Уже час ночи. Спать?"))
        #expect(AmbientRig.isLine(lines[4], "It's 4 am. Bed?", "Уже 4 часа ночи. Спать?"))
    }

    // MARK: Away

    @Test func awayIsThreeMinutesWithoutInput() {
        let rig = AmbientRig()
        rig.idle = 179
        #expect(rig.engine.mood == .idle)
        rig.idle = 180
        #expect(rig.engine.mood == .away)
        rig.idle = 0
        rig.engine.absence(.displayAsleep, true)
        #expect(rig.engine.mood == .away, "a dark screen is away at once")
    }
}
