import Foundation
import IOKit.ps
import notify
import TishkaCore

/// The battery and memory pressure, as events. Nothing here runs until the system says something changed.
@MainActor
final class HealthWatch {
    private var power: (@MainActor (PowerReading?) -> Void)?
    private var lastPower: PowerReading?
    /// "Switched between the charger and the battery" and "the battery is low": silent at rest.
    private var sourceTokens: [Int32] = []
    /// "Something about a power source changed": about once a minute, so it is followed only
    /// while running on the battery, which is when the charge matters.
    private var detailToken: Int32?
    private var pressure: DispatchSourceMemoryPressure?

    var isRunning: Bool { power != nil }

    /// Reports the state right now, then every change.
    func start(power: @escaping @MainActor (PowerReading?) -> Void, memory: @escaping @MainActor (MemoryPressure, Int?) -> Void) {
        guard !isRunning else { return }
        self.power = power
        lastPower = PowerProbe.read()
        power(lastPower)
        sourceTokens = [kIOPSNotifyPowerSource, kIOPSNotifyLowBattery].compactMap(watch)
        followDetails(lastPower?.onBattery == true)

        let now = MemoryProbe.read()
        memory(now.pressure, now.freePercent)
        let source = DispatchSource.makeMemoryPressureSource(eventMask: .all, queue: .main)
        source.setEventHandler { [weak source] in
            MainActor.assumeIsolated {
                guard let source else { return }
                memory(MemoryProbe.pressure(flags: source.data.rawValue), MemoryProbe.read().freePercent)
            }
        }
        source.resume()
        pressure = source
    }

    func stop() {
        sourceTokens.forEach { notify_cancel($0) }
        sourceTokens = []
        followDetails(false)
        pressure?.cancel()
        pressure = nil
        power = nil
    }

    /// Read the battery again: on a notification, and on waking (the charger may have gone while asleep).
    func refresh() {
        guard let power else { return }
        let reading = PowerProbe.read()
        followDetails(reading?.onBattery == true)
        guard reading != lastPower else { return }
        lastPower = reading
        power(reading)
    }

    private func followDetails(_ wanted: Bool) {
        if wanted, detailToken == nil {
            detailToken = watch(kIOPSNotifyAnyPowerSource)
        } else if !wanted, let token = detailToken {
            notify_cancel(token)
            detailToken = nil
        }
    }

    private func watch(_ key: String) -> Int32? {
        var token: Int32 = 0
        let status = notify_register_dispatch(key, &token, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        if status != NOTIFY_STATUS_OK { Log.error("battery: cannot watch \(key) (\(status))") }
        return status == NOTIFY_STATUS_OK ? token : nil
    }
}
