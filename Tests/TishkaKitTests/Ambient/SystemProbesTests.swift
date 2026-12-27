import Foundation
import Testing
import TishkaCore
@testable import TishkaKit

@Suite struct SystemProbesTests {
    // MARK: Battery

    /// As `IOPSGetPowerSourceDescription` gave it on a MacBook on its charger.
    private let charging: [String: Any] = [
        "Power Source State": "AC Power", "Current Capacity": 80, "Max Capacity": 100, "Type": "InternalBattery",
        "Is Present": true, "Is Charging": false, "Name": "InternalBattery-0", "Transport Type": "Internal",
    ]

    @Test func theBatteryIsReadFromItsDescription() {
        #expect(PowerProbe.reading(from: [charging]) == PowerReading(percent: 80, onBattery: false))
        var low = charging
        low["Power Source State"] = "Battery Power"
        low["Current Capacity"] = 7
        #expect(PowerProbe.reading(from: [low]) == PowerReading(percent: 7, onBattery: true))
    }

    @Test func capacityIsAShareOfTheMaximum() {
        var battery = charging
        battery["Current Capacity"] = 3000
        battery["Max Capacity"] = 6000
        #expect(PowerProbe.reading(from: [battery])?.percent == 50)
        battery["Current Capacity"] = 7000
        #expect(PowerProbe.reading(from: [battery])?.percent == 100, "never above full")
        battery["Max Capacity"] = 0
        #expect(PowerProbe.reading(from: [battery]) == nil, "nothing to divide by")
    }

    @Test func aMacWithoutABatteryHasNoReading() {
        #expect(PowerProbe.reading(from: []) == nil)
        let ups: [String: Any] = ["Power Source State": "Battery Power", "Current Capacity": 4, "Max Capacity": 100, "Type": "UPS", "Is Present": true]
        #expect(PowerProbe.reading(from: [ups]) == nil, "a UPS running down is not this Mac's battery")
        #expect(PowerProbe.reading(from: [ups, charging])?.percent == 80)
        var removed = charging
        removed["Is Present"] = false
        #expect(PowerProbe.reading(from: [removed]) == nil)
        var broken = charging
        broken["Current Capacity"] = "eighty"
        #expect(PowerProbe.reading(from: [broken]) == nil)
    }

    @Test func thisMacsBatteryReadsSanely() {
        if let reading = PowerProbe.read() { #expect((0...100).contains(reading.percent)) }
    }

    // MARK: Memory

    @Test func theKernelsPressureLevelsMap() {
        #expect(MemoryProbe.pressure(flags: 1) == .normal)
        #expect(MemoryProbe.pressure(flags: 2) == .warning)
        #expect(MemoryProbe.pressure(flags: 4) == .critical)
        #expect(MemoryProbe.pressure(flags: 6) == .critical, "the worse of two")
        #expect(MemoryProbe.pressure(flags: 0) == .normal)
        #expect(MemoryProbe.pressure(flags: UInt(DispatchSource.MemoryPressureEvent.warning.rawValue)) == .warning)
        #expect(MemoryProbe.pressure(flags: UInt(DispatchSource.MemoryPressureEvent.critical.rawValue)) == .critical)
        #expect(MemoryProbe.pressure(flags: UInt(DispatchSource.MemoryPressureEvent.normal.rawValue)) == .normal)
    }

    @Test func thisMacsMemoryReadsSanely() throws {
        let now = MemoryProbe.read()
        let free = try #require(now.freePercent, "kern.memorystatus_level is readable")
        #expect((0...100).contains(free))
    }

    // MARK: Disk, idle time, heat

    @Test func theStartupDiskHasAFreeSpaceAndAMissingVolumeHasNone() throws {
        let free = try #require(DiskProbe.freeBytes())
        #expect(free > 0)
        #expect(DiskProbe.freeBytes(at: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")) == nil)
    }

    /// Of this volume, which every Mac has, the system never counts what could be cleared, and says 0. Of the startup disk it
    /// does so now and then, and that is no full disk.
    @Test func whatTheSystemHasNotCountedIsNoFullDisk() throws {
        let free = try #require(DiskProbe.freeBytes(at: URL(fileURLWithPath: "/System/Volumes/Preboot")))
        #expect(free > 0)
    }

    @Test func idleTimeAndHeatCanBeReadWithoutAsking() {
        let idle = IdleProbe.seconds
        #expect(idle >= 0 && idle.isFinite)
        _ = HeatProbe.isHot   // any answer is fine; it must not need a permission or a child process
    }
}
