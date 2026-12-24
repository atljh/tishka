import Foundation
import Testing
@testable import TishkaCore

/// The small pure pieces under the island's rules.
@Suite
struct IslandTextTests {
    @Test func aProjectsColourIsTheReferences() {
        #expect(["api", "site", "tishka", "cli", "hands", "", "web"].map(Island.Text.hue) == [335, 162.5, 200, 240, 310, 0, 30])
        #expect(Island.Text.hue("проект 🚀") == 252.5, "over UTF-16 units: a rocket is two of them")
    }

    @Test func textIsCutByCharacterAndNeverLeftEmpty() {
        #expect(Island.Text.clamp(nil, 10) == nil)
        #expect(Island.Text.clamp("  \n\t ", 10) == nil)
        #expect(Island.Text.clamp("  hello \n", 10) == "hello")
        #expect(Island.Text.clamp("0123456789", 10) == "0123456789")
        #expect(Island.Text.clamp("0123456789a", 10) == "012345678…")
        #expect(Island.Text.clamp("one two three", 8) == "one two…", "no space before the ellipsis")
        #expect(Island.Text.clamp("👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦", 2) == "👨‍👩‍👧‍👦…", "a family is one Character")
        #expect(Island.Text.clamp("e\u{301}e\u{301}e\u{301}", 2) == "e\u{301}…")
    }

    @Test func oneCharacterIsNotAWayAroundTheLimit() {
        let giant = "e" + String(repeating: "\u{301}", count: 100_000)
        #expect(giant.count == 1)
        #expect(Island.Text.clamp(giant, 60) == "…")
        #expect(Island.Text.clamp("api " + giant, 60) == "api…", "what fits is kept")
        let family = String(repeating: "👨‍👩‍👧‍👦", count: 60)   // seven scalars each
        #expect(Island.Text.clamp(family, 60) == family, "no real writing comes near it")
    }

    @Test func onlyWebLinksPass() {
        for good in ["https://github.com/acme/api/pull/42", "http://localhost:3000/x", "HTTPS://Example.com"] {
            #expect(Island.Text.webLink(good) == good)
        }
        let bad = [nil, "", "javascript:alert(1)", "file:///etc/passwd", "ftp://example.com", "https://", "https:///path", "//example.com",
                   "example.com", "x-apple.systempreferences:com.apple.preference.security", "tel:+123",
                   "https://" + String(repeating: "a", count: 3000) + ".com"]
        for link in bad { #expect(Island.Text.webLink(link) == nil, "\(link ?? "nil")") }
    }

    @Test func aLineGetsItsGlyphAndColourFromTheMood() {
        let work = ["reading a.swift", "searching for x", "running swift test", "calling a tool", "editing b.swift", "readingx",
                    "Reading a.swift", ""]
        #expect(work.map { Island.Text.icon(.working, text: $0) } == [.search, .search, .terminal, .sparkles, .pencil, .pencil, .pencil, .pencil])
        #expect(Mood.allCases.map { Island.Text.icon($0, text: "reading") } == [.dot, .ellipsis, .search, .exclamation, .check, .xmark, .moon, .note])
        #expect(Island.Text.icon(nil, text: "reading") == .dot)
        #expect(Mood.allCases.map(Island.Text.tint) == [.neutral, .listening, .working, .attention, .done, .failed, .neutral, .accent])
    }

    @Test func aCounterChangesExactlyWhenItSaidItWould() {
        var dice = IslandDice(seed: 7)
        for _ in 0..<2000 {
            let first = IslandRig.start.addingTimeInterval(Double(dice.below(100_000)) / 7 - 5000)
            let period: TimeInterval = dice.pick([1, 60, 0.1, 7.3])
            let now = IslandRig.start.addingTimeInterval(Double(dice.below(100_000)) / 3)

            let (count, next) = Island.Clockwork.steps(from: first, every: period, now: now)
            #expect(count >= 0 && next > now)
            #expect(Island.Clockwork.steps(from: first, every: period, now: next).count == count + 1)
            let between = now.addingTimeInterval(next.timeIntervalSince(now) / 2)
            if between < next { #expect(Island.Clockwork.steps(from: first, every: period, now: between).count == count) }

            let (left, drop) = Island.Clockwork.countdown(to: first, unit: period, now: now)
            guard let drop else {
                #expect(left == 0)
                continue
            }
            #expect(left > 0 && drop > now)
            #expect(Island.Clockwork.countdown(to: first, unit: period, now: drop).left == left - 1)
        }
    }

    @Test func minutesAreRoundedToTheNearest() {
        let end = IslandRig.start.addingTimeInterval(300)
        func left(at seconds: TimeInterval) -> Int { Island.Clockwork.countdown(to: end, unit: 60, now: IslandRig.start.addingTimeInterval(seconds)).left }
        #expect([0, 29, 30, 31, 269, 270, 300, 400].map(left) == [5, 5, 4, 4, 1, 0, 0, 0])
        func passed(at seconds: TimeInterval) -> Int {
            Island.Clockwork.steps(from: IslandRig.start.addingTimeInterval(30), every: 60, now: IslandRig.start.addingTimeInterval(seconds)).count
        }
        #expect([0, 29, 30, 89, 90, 3600].map(passed) == [0, 0, 1, 1, 2, 60])
    }

    @Test func aDateFromNowhereDoesNotHangTheCounters() {
        let now = IslandRig.start
        #expect(Island.Clockwork.steps(from: Date(timeIntervalSinceReferenceDate: -1e300), every: 60, now: now).next == .distantFuture)
        #expect(Island.Clockwork.countdown(to: Date(timeIntervalSinceReferenceDate: 1e300), unit: 60, now: now).next == nil)
        #expect(Island.Clockwork.steps(from: .distantFuture, every: 60, now: now).count == 0)
        #expect(Island.Clockwork.countdown(to: .distantPast, unit: 60, now: now).left == 0)
    }
}
