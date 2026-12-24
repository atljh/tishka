import Foundation
import Testing
import TishkaCore
@testable import TishkaKit

@MainActor @Suite struct AgentScannerTests {
    init() { _ = AmbientSandbox.home }

    @Test func itScansOnlyWhileBothSwitchesAreOn() {
        let settings = SettingsStore(file: nil)
        settings.update { $0.sessions = false; $0.agentScan = true }
        let scanner = AgentScanner(settings: settings) { _ in }
        #expect(!scanner.isScanning, "nothing runs before start")
        scanner.start()
        #expect(!scanner.isScanning, "coding sessions are switched off")

        settings.update { $0.sessions = true }
        #expect(scanner.isScanning)
        settings.update { $0.agentScan = false }
        #expect(!scanner.isScanning)
        settings.update { $0.agentScan = true }
        #expect(scanner.isScanning)
        settings.update { $0.sounds.toggle() }
        #expect(scanner.isScanning, "an unrelated setting changes nothing")
        scanner.start()
        #expect(scanner.isScanning)
        settings.update { $0.sessions = false }
        #expect(!scanner.isScanning)
    }

    @Test func aPassOverTheRealProcessTableReportsNothingAtFirstSight() async {
        let scan = AgentScanner.Scan()
        let first = await scan.pass()
        #expect(first.events.isEmpty, "a session is reported at its second sighting")
        #expect(await scan.lastPass > .zero)
        #expect(await scan.forget().isEmpty)
    }

    @Test func thePeriodsAreTheOnesPromised() {
        #expect(AgentScanner.busyPeriod == .seconds(5))
        #expect(AgentScanner.restPeriod == .seconds(10))
    }
}
