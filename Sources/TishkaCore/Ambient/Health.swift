import Foundation

/// The battery, as the power daemon reports it.
public struct PowerReading: Sendable, Equatable {
    /// 0…100.
    public var percent: Int
    /// Running on the battery, not plugged in.
    public var onBattery: Bool
    public init(percent: Int, onBattery: Bool) { self.percent = percent; self.onBattery = onBattery }
}

/// How the system itself rates its memory.
public enum MemoryPressure: Sendable, Equatable { case normal, warning, critical }

extension AmbientEngine {
    /// Charge, in percent, at which he warns: once on the way down to each.
    static let batteryWarnings = [10, 5]
    static let lowMemoryPercent = 10
    static let lowDiskGB = 10.0
    static let diskEvery: TimeInterval = 24 * 3600

    /// The battery changed. nil: no battery, or it cannot be read; neither ever warns.
    public func power(_ reading: PowerReading?) {
        guard settings.health, let reading, reading.onBattery,
              let stage = Self.batteryWarnings.last(where: { reading.percent <= $0 }) else {
            batteryStage = nil   // charging, or above the line: the next time it runs low is a new episode
            return
        }
        if batteryStage.map({ stage < $0 }) ?? true {
            say(tr("Battery \(reading.percent)%", "Батарея \(reading.percent)%"), icon: .bolt, urgent: true)
        }
        batteryStage = min(batteryStage ?? stage, stage)
    }

    /// Memory pressure changed. Tight is what the system calls critical, or a warning with less
    /// than a tenth of the memory free; an unreadable percentage alone never warns.
    public func memory(_ pressure: MemoryPressure, freePercent: Int?) {
        let tight = settings.health
            && (pressure == .critical || (pressure == .warning && (freePercent ?? 100) < Self.lowMemoryPercent))
        if tight, !memoryTight { say(tr("Memory's tight", "Память на исходе"), icon: .exclamation, urgent: true) }
        memoryTight = tight
    }

    /// Free space on the startup disk, counting what the system can clear on demand. nil: unknown.
    /// Warns at most once per calendar day, and remembers the day across launches.
    public func disk(freeBytes: Int64?) {
        guard settings.health, let freeBytes, freeBytes >= 0 else { return }
        let gb = Double(freeBytes) / 1_073_741_824
        let today = dayStamp(now())
        guard gb < Self.lowDiskGB, diskWarnedDay != today else { return }
        diskWarnedDay = today
        AmbientMemory.update(memoryFile) { $0.diskWarnedDay = today }
        say(tr("Disk almost full · \(Int(gb)) GB left", "Диск почти полон · осталось \(Int(gb)) ГБ"), icon: .exclamation, urgent: true)
    }

    /// Hot: the system reports serious thermal pressure, or the load keeps every core busy.
    /// Has no nudge of its own; it only colours the mood.
    nonisolated public static func isHot(thermalSerious: Bool, load: Double, cores: Int) -> Bool {
        thermalSerious || (cores > 0 && load / Double(cores) > 0.9)
    }

    /// The local calendar day, as a stamp to compare.
    func dayStamp(_ date: Date) -> String {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)"
    }
}
