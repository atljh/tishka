import Foundation
import Testing
@testable import TishkaCore

/// What Claude Code 2.1 really sent through the hook's own command (names, paths and ids replaced), and what the island makes of it.
@Suite struct RecordedSessionTests {
    /// It hands the work to a helper, ends its turn while the helper runs, is woken by the result, and only then has finished.
    @Test func aSessionThatWaitsForItsHelperIsNotDone() throws {
        let mapper = HookMapper()
        var titles: [String] = []
        for record in try ReferenceGoldenTests.lines("recorded-helper") {
            let payload = try #require(record["payload"])
            let events = mapper.events(for: payload, app: nil, term: nil)
            let mood = events.compactMap(\.mood).first.map { "\($0)" } ?? "", text = events.compactMap(\.text).first ?? ""
            #expect(JSONValue.string(mood) == record["mood"] && JSONValue.string(text) == record["text"], "\(payload["hook_event_name"] as Any)")
            titles += events.compactMap(\.title)
        }
        #expect(titles.count == 1, "the result comes back as a prompt of its own, but nobody typed it")
    }
}
