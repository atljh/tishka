import Foundation
import Testing
@testable import TishkaCore

@Suite struct AmbientTextTests {
    @Test func shortCutsToTheLimitWithAnEllipsis() {
        #expect(AmbientText.short("Standup", 20) == "Standup")
        #expect(AmbientText.short("12345678901234567890", 20) == "12345678901234567890", "exactly the limit fits")
        #expect(AmbientText.short("123456789012345678901", 20) == "1234567890123456789…")
        #expect(AmbientText.short("Quarterly planning with everyone", 20) == "Quarterly planning…", "no space before the ellipsis")
        #expect(AmbientText.short("anything", 0) == "anything")
    }

    @Test func shortCountsWhatTheReaderSees() {
        // Each of these is one character made of several code points; cutting by code unit would split it.
        let family = "👨‍👩‍👧‍👦", flag = "🇺🇦", accented = "e\u{301}"
        #expect(AmbientText.short(String(repeating: family, count: 5), 3) == family + family + "…")
        #expect(AmbientText.short(String(repeating: flag, count: 5), 4) == flag + flag + flag + "…")
        #expect(AmbientText.short(String(repeating: accented, count: 4), 3) == accented + accented + "…")
        #expect(AmbientText.short("Встреча с командой разработки", 10) == "Встреча с…")
    }

    @Test func cleanMakesOneSafeLine() {
        #expect(AmbientText.clean("  Design\n\treview \u{0}\r\n today  ") == "Design review today")
        #expect(AmbientText.clean("Sync\u{2028}notes\u{00A0}here") == "Sync notes here")
        #expect(AmbientText.clean("safe\u{202E}evil\u{2066}") == "safeevil", "direction overrides cannot rearrange the line")
        #expect(AmbientText.clean("👨‍👩‍👧‍👦 family") == "👨‍👩‍👧‍👦 family", "joiners inside an emoji stay")
        #expect(AmbientText.clean("") == "")
        #expect(AmbientText.clean("**bold** [link](x)") == "**bold** [link](x)", "shown as it is, never interpreted")
    }

    @Test func cleanCapsTheLength() {
        #expect(AmbientText.clean(String(repeating: "a", count: 500)).count == 80)
        #expect(AmbientText.clean(String(repeating: "a", count: 500), limit: 10) == "aaaaaaaaa…")
    }

    /// How long a title is, is up to a calendar's server or a player. And one character may carry thousands of marks.
    @Test func cleanBoundsTheWorkAndTheSize() {
        let marks = String(repeating: "a" + String(repeating: "\u{301}", count: 1_000), count: 80)
        #expect(AmbientText.clean(marks).unicodeScalars.count <= 4 * 80 + 1)
        #expect(AmbientText.clean(String(repeating: "\n", count: 100_000) + "late") == "…", "nobody reads that far")
    }
}
