import Foundation
import Testing
@testable import TishkaCore

@MainActor @Suite struct AmbientHealthTests {
    private func rig(memoryFile: URL? = nil, at start: Date = AmbientRig.at(12)) -> AmbientRig {
        AmbientRig(AmbientRig.quiet { $0.health = true }, at: start, memoryFile: memoryFile)
    }

    private func battery(_ percent: Int, plugged: Bool = false) -> PowerReading {
        PowerReading(percent: percent, onBattery: !plugged)
    }

    // MARK: Battery

    @Test func batteryWarnsOnceOnTheWayDownToEachLine() {
        let rig = rig()
        rig.engine.power(battery(12))
        #expect(rig.said.isEmpty)

        rig.engine.power(battery(10))
        #expect(rig.said.count == 1)
        #expect(rig.said.first?.text.contains("10%") == true)
        #expect(rig.said.first?.icon == .bolt)
        #expect(rig.engine.mood == .battery)

        rig.engine.power(battery(9))
        rig.engine.power(battery(6))
        #expect(rig.said.count == 1, "no repeat while it stays low")

        rig.engine.power(battery(5))
        #expect(rig.said.count == 2, "a second, last warning at 5%")
        #expect(rig.said.last?.text.contains("5%") == true)

        rig.engine.power(battery(4))
        rig.engine.power(battery(6))   // the gauge wobbles back up: still the same episode
        rig.engine.power(battery(5))
        #expect(rig.said.count == 2)
    }

    @Test func batteryWarnsAgainAfterACharge() {
        let rig = rig()
        rig.engine.power(battery(8))
        rig.engine.power(battery(8, plugged: true))
        #expect(rig.engine.mood == .idle, "plugged in is not low, whatever the charge")
        rig.engine.power(battery(9))
        #expect(rig.said.count == 2)

        rig.engine.power(battery(40))
        rig.engine.power(battery(10))
        #expect(rig.said.count == 3, "above the line also ends the episode")
    }

    @Test func batteryThatIsPluggedInAbsentOrUnreadableNeverWarns() {
        let rig = rig()
        rig.engine.power(battery(3, plugged: true))
        rig.engine.power(nil)
        #expect(rig.said.isEmpty)
        #expect(rig.engine.mood == .idle)
    }

    @Test func lowBatteryAtLaunchWarnsAtOnce() {
        let rig = rig()
        rig.engine.power(battery(4))
        #expect(rig.said.count == 1)
        #expect(rig.said.first?.text.contains("4%") == true)
    }

    @Test func warningsOffSaysNothingAndClearsTheMoodAtOnce() {
        let rig = rig()
        rig.hot = true
        rig.engine.power(battery(7))
        #expect(rig.engine.mood == .battery)

        rig.engine.settings.health = false
        #expect(rig.engine.mood == .idle, "neither battery nor hot with the warnings off")
        rig.take()
        rig.engine.power(battery(6))
        rig.engine.memory(.critical, freePercent: 2)
        rig.engine.disk(freeBytes: 1 << 30)
        #expect(rig.outputs.isEmpty)

        // Back on while still low: the shell reads the battery again and he warns.
        rig.engine.settings.health = true
        rig.engine.power(battery(6))
        #expect(rig.said.count == 1)
    }

    // MARK: Memory

    @Test func memoryWarnsOncePerEpisode() {
        let rig = rig()
        rig.engine.memory(.normal, freePercent: 50)
        rig.engine.memory(.warning, freePercent: 30)
        #expect(rig.said.isEmpty, "a warning with room to spare is not tight")

        rig.engine.memory(.warning, freePercent: 9)
        #expect(rig.said.count == 1)
        #expect(rig.said.first?.icon == .exclamation)
        #expect(AmbientRig.isLine(rig.said.first?.text, "Memory's tight", "Память на исходе"))

        rig.engine.memory(.critical, freePercent: 3)
        rig.engine.memory(.warning, freePercent: 8)
        #expect(rig.said.count == 1, "no repeat while it stays tight")

        rig.engine.memory(.normal, freePercent: 40)
        rig.engine.memory(.critical, freePercent: nil)
        #expect(rig.said.count == 2, "it recovered, so the next time is news; critical needs no percentage")
    }

    @Test func memoryPercentageExactlyAtTheLineIsNotTight() {
        let rig = rig()
        rig.engine.memory(.warning, freePercent: 10)
        #expect(rig.said.isEmpty)
    }

    @Test func unreadableMemoryNeverWarns() {
        let rig = rig()
        rig.engine.memory(.warning, freePercent: nil)
        #expect(rig.said.isEmpty)
    }

    // MARK: Disk

    /// A build can fill it within a morning.
    @Test func diskIsReadAtLaunchAndThenOnceAnHour() {
        let rig = rig()
        #expect(rig.diskReads == 1)
        rig.minutes(59)
        #expect(rig.diskReads == 1)
        rig.minutes(1)
        #expect(rig.diskReads == 2)
        rig.advance(23 * 3600)
        #expect(rig.diskReads == 25 && rig.wakes == 24, "and nothing else wakes the app")
    }

    @Test func diskIsNotReadWithWarningsOff() {
        let rig = AmbientRig()
        rig.advance(3 * 24 * 3600)
        #expect(rig.diskReads == 0)
        #expect(rig.wakeAt == nil, "nothing is pending, so nothing wakes the app")
    }

    @Test func diskWarnsOnceADayWithWholeGigabytes() {
        let rig = rig()
        rig.engine.disk(freeBytes: 12 << 30)
        #expect(rig.said.isEmpty)

        rig.engine.disk(freeBytes: Int64(8.9 * 1_073_741_824))
        #expect(rig.said.count == 1)
        #expect(AmbientRig.isLine(rig.said.first?.text, "Disk almost full · 8 GB left", "Диск почти полон · осталось 8 ГБ"))

        rig.engine.disk(freeBytes: 7 << 30)
        #expect(rig.said.count == 1, "at most once a calendar day")

        rig.advance(24 * 3600)
        rig.engine.disk(freeBytes: 7 << 30)
        #expect(rig.said.count == 2)
    }

    @Test func diskWarningIsRememberedAcrossLaunches() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-ambient-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("ambient.json")

        let first = rig(memoryFile: file)
        first.engine.disk(freeBytes: 5 << 30)
        #expect(first.said.count == 1)

        let relaunched = rig(memoryFile: file, at: AmbientRig.at(18))
        relaunched.engine.disk(freeBytes: 5 << 30)
        #expect(relaunched.said.isEmpty, "the same day, after a relaunch")

        let nextDay = rig(memoryFile: file, at: AmbientRig.at(12) + 24 * 3600)
        nextDay.engine.disk(freeBytes: 5 << 30)
        #expect(nextDay.said.count == 1)
    }

    @Test func unknownDiskSpaceNeverWarnsButAFullDiskDoes() {
        let rig = rig()
        rig.engine.disk(freeBytes: nil)
        rig.engine.disk(freeBytes: -1)
        #expect(rig.said.isEmpty)
        rig.engine.disk(freeBytes: 0)
        #expect(rig.said.count == 1, "nothing left is not the same as unknown")
    }

    @Test func urgentWarningsAreNotHeldBackByFocus() {
        let rig = rig()
        rig.engine.focus(true)
        rig.take()
        rig.engine.power(battery(9))
        rig.engine.memory(.critical, freePercent: 1)
        rig.engine.disk(freeBytes: 1 << 30)
        #expect(rig.said.count == 3)
        #expect(rig.cards.isEmpty, "nothing was added to the focus tile")
    }
}
