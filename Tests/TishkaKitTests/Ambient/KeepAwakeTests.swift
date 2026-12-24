import Foundation
import IOKit.pwr_mgt
import Testing
import TishkaCore
@testable import TishkaKit

@MainActor @Suite struct KeepAwakeTests {
    init() { _ = AmbientSandbox.home }

    /// The power assertions this process holds, as the system lists them.
    private func held() -> [[String: Any]] {
        var all: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&all) == kIOReturnSuccess, let byProcess = all?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        return byProcess[NSNumber(value: getpid())] ?? []
    }

    private func holdsIdleSleep() -> Bool {
        held().contains { $0[kIOPMAssertionTypeKey] as? String == kIOPMAssertionTypePreventUserIdleSystemSleep
            && ($0[kIOPMAssertionNameKey] as? String)?.hasPrefix(AppInfo.name) == true }
    }

    @Test func theMacIsHeldAwakeExactlyWhileASessionWorksAndTheSwitchIsOn() {
        let settings = SettingsStore(file: nil)
        settings.update { $0.awake = true }
        let keep = KeepAwake(settings: settings)
        defer { keep.update(working: false) }   // whatever fails below, nothing outlives this test
        #expect(!keep.isHolding)
        #expect(!holdsIdleSleep())

        keep.update(working: true)
        #expect(keep.isHolding)
        #expect(holdsIdleSleep(), "the system lists the assertion")
        keep.update(working: true)
        #expect(held().filter { ($0[kIOPMAssertionNameKey] as? String)?.hasPrefix(AppInfo.name) == true }.count == 1, "asked twice, held once")

        settings.update { $0.awake = false }
        #expect(!keep.isHolding, "switched off: released at once")
        #expect(!holdsIdleSleep())
        settings.update { $0.awake = true }
        #expect(keep.isHolding, "switched on while a session works: held again")

        keep.update(working: false)
        #expect(!keep.isHolding)
        #expect(!holdsIdleSleep())
    }

    @Test func nothingIsHeldWithTheSwitchOff() {
        let settings = SettingsStore(file: nil)
        settings.update { $0.awake = false }
        let keep = KeepAwake(settings: settings)
        keep.update(working: true)
        #expect(!keep.isHolding)
        keep.update(working: false)
    }

    @Test func lettingGoOfTheObjectLetsGoOfTheMac() {
        let settings = SettingsStore(file: nil)
        var keep: KeepAwake? = KeepAwake(settings: settings)
        keep?.update(working: true)
        #expect(keep?.isHolding == true)
        keep = nil
        #expect(!holdsIdleSleep())
    }
}
