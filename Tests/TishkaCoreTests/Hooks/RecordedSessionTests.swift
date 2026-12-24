import Foundation
import Testing
@testable import TishkaCore

/// What Claude Code 2.1 really sent through the hook's own command (names, paths and ids replaced), and what comes of it.
@Suite struct RecordedSessionTests {
    /// The payloads in the order they came, each with the events it gives, which must be what the recording says.
    private static func replay(_ name: String) throws -> [[IslandEvent]] {
        let mapper = HookMapper()
        return try ReferenceGoldenTests.lines(name).map { record in
            let payload = try #require(record["payload"])
            let events = mapper.events(for: payload, app: nil, term: nil)
            let mood = events.compactMap(\.mood).first.map { "\($0)" } ?? "", text = events.compactMap(\.text).first ?? ""
            #expect(JSONValue.string(mood) == record["mood"] && JSONValue.string(text) == record["text"], "\(payload["hook_event_name"] as Any)")
            return events
        }
    }

    /// It hands the work to a helper, ends its turn while the helper runs, is woken by the result, and only then has finished.
    @Test func aSessionThatWaitsForItsHelperIsNotDone() throws {
        let titles = try Self.replay("recorded-helper").joined().compactMap(\.title)
        #expect(titles.count == 1, "the result comes back as a prompt of its own, but nobody typed it")
    }

    /// It asks for a permission, reminds, is refused and ends its turn; the next turn is stopped in the middle, and the session closed.
    @MainActor @Test func theCardIsUpForAsLongAsSomeoneWaits() throws {
        let island = Island(stateFile: nil), ask = "needs your OK: running mktemp -d"
        var cards: [String?] = [], busy: [Bool] = []
        for events in try Self.replay("recorded-question") {
            events.forEach(island.post)
            cards.append(island.snapshot.question?.text)
            busy.append(island.anySessionWorking)
        }
        #expect(cards == [nil, nil, ask, ask, nil, nil, nil, nil])
        #expect(busy == [true, true, false, false, false, true, false, false])
        #expect(island.snapshot.waitingCount == 0)
    }

    /// It asks about two files at once. The first is granted: the card goes on to the second. That one is refused, and only
    /// PostToolBatch tells of it.
    @MainActor @Test func twoQuestionsAtOnceAreShownOneAfterTheOther() throws {
        let island = Island(stateFile: nil), first = "needs your OK: reading a.txt", second = "needs your OK: reading b.txt"
        let cards = try Self.replay("recorded-two-questions").map { events in
            events.forEach(island.post)
            return island.snapshot.question?.text
        }
        #expect(cards == [nil, nil, first, first, first, second, second, nil, nil, nil])
    }
}
