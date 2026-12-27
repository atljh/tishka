import CoreGraphics
import Foundation
import IOKit.ps
import TishkaCore

// The Mac's vital signs, each read in place: no child process, and nothing here prompts.

enum PowerProbe {
    /// The internal battery right now. nil: this Mac has none.
    static func read() -> PowerReading? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        return reading(from: sources.compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] })
    }

    /// Picks the internal battery out of the power sources' descriptions (a UPS is not one).
    static func reading(from sources: [[String: Any]]) -> PowerReading? {
        guard let battery = sources.first(where: { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType && $0[kIOPSIsPresentKey] as? Bool != false }),
              let charge = battery[kIOPSCurrentCapacityKey] as? Int, let full = battery[kIOPSMaxCapacityKey] as? Int, full > 0
        else { return nil }
        return PowerReading(percent: max(0, min(100, charge * 100 / full)),
                            onBattery: battery[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue)
    }
}

enum MemoryProbe {
    /// The system's own rating right now, and the percentage of memory it counts as free.
    static func read() -> (pressure: MemoryPressure, freePercent: Int?) {
        (pressure(flags: UInt(max(0, number("kern.memorystatus_vm_pressure_level") ?? 1))), number("kern.memorystatus_level").map(Int.init))
    }

    /// The kernel's levels, the same in its sysctl and in a memory-pressure event: 1 normal, 2 warning, 4 critical.
    static func pressure(flags: UInt) -> MemoryPressure {
        flags & 4 != 0 ? .critical : flags & 2 != 0 ? .warning : .normal
    }

    private static func number(_ name: String) -> Int32? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
    }
}

enum DiskProbe {
    /// Free space on the startup disk as the system counts it for what the user asks for: it
    /// includes what can be cleared on demand, so a full Trash or local snapshots raise no alarm.
    /// When it has not counted that it says 0, and then what is free already is the answer.
    static func freeBytes(at url: URL = URL(fileURLWithPath: "/")) -> Int64? {
        let volume = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        return [volume?.volumeAvailableCapacityForImportantUsage, volume?.volumeAvailableCapacity.map(Int64.init)].compactMap { $0 }.max()
    }
}

enum HeatProbe {
    static var isHot: Bool {
        var load = [0.0]
        let known = getloadavg(&load, 1) == 1
        let thermal = ProcessInfo.processInfo.thermalState
        return AmbientEngine.isHot(thermalSerious: thermal == .serious || thermal == .critical,
                                   load: known ? load[0] : 0, cores: ProcessInfo.processInfo.activeProcessorCount)
    }
}

enum IdleProbe {
    /// Seconds since the last key press, click or pointer move on the hardware. Needs no permission.
    static var seconds: TimeInterval {
        // The raw value is "any input event"; CoreGraphics has no named constant for it in Swift.
        guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anyInput)
    }
}
