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
        let scan = AgentScanner.Scan { ProcessTable.agents() }
        let first = await scan.pass()
        #expect(first.events.isEmpty, "a session is reported at its second sighting")
        #expect(await scan.forget().isEmpty)
    }

    /// The island remembers it at work from before he was closed.
    @Test func whoeverIsNotThereAnyMoreHasLeft() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-tiles-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let tile = #"{"id":"agent:Codex:left","agent":"Codex","state":"working","turnSince":1800000000,"last":1800000000,"unseen":false}"#
        try Data(#"{"version":1,"sessions":[\#(tile)]}"#.utf8).write(to: file)
        #expect(await AgentScanner.Scan(tiles: file) { [] }.pass().events == [IslandEvent(session: "agent:Codex:left", sessionEnded: true)])
    }

    @Test func thePeriodsAreTheOnesPromised() {
        #expect(AgentScanner.periods.busy == .seconds(5))
        #expect(AgentScanner.periods.rest == .seconds(10))
    }

    /// A process table with Codex at work in it.
    private final class Table: @unchecked Sendable {
        private let lock = NSLock()
        private var cpu = 0.0
        func read() -> [AgentProcess] {
            lock.withLock {
                cpu += 1_000
                return [AgentProcess(pid: 0x3FFF_FFF0, agent: "Codex", cwd: "/a/api", cpuTime: cpu)]
            }
        }
    }

    /// The island listens to no coding session while they are switched off, so it lets go of them by itself. The scan
    /// does its part: whatever it reported ends, and is reported anew when it is switched on again.
    @Test func switchedOffItTakesItsSessionsBackAndLaterBeginsAnew() async throws {
        for off in [\Settings.agentScan, \Settings.sessions] {
            let settings = SettingsStore(file: nil), table = Table()
            var told: [IslandEvent] = []
            func wait(for count: Int) async throws {
                for _ in 0..<1_000 where told.count < count { try await Task.sleep(for: .milliseconds(20)) }
                try #require(told.count == count)
            }
            let scanner = AgentScanner(settings: settings, periods: (.milliseconds(10), .milliseconds(10)), table: { table.read() }) { told.append($0) }
            settings.update { $0.sessions = true; $0.agentScan = true }
            scanner.start()
            try await wait(for: 1)
            #expect(told[0].mood == .working && told[0].agent == "Codex")
            settings.update { $0[keyPath: off] = false }
            try await wait(for: 2)
            #expect(told[1] == IslandEvent(session: told[0].session, sessionEnded: true))
            settings.update { $0[keyPath: off] = true }
            try await wait(for: 3)
            #expect(told[2] == told[0])
        }
    }
}
