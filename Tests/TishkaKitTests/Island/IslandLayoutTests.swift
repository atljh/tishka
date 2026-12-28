import AppKit
import SwiftUI
import Testing
import TishkaCore
@testable import TishkaKit

private final class Clock { var now = Date(timeIntervalSinceReferenceDate: 820_000_000) }

/// Where the shape goes for each fixture. Nothing here depends on the width of a particular
/// string, so the suite holds in either language.
@MainActor @Suite struct IslandLayoutTests {
    private let capsule = IslandRenderer.metrics(.capsule)
    private let notch = IslandRenderer.metrics(.notch)
    /// Every kind of display, for a face as wide as it is high and for a pair of eyes.
    private let all = IslandMetrics.Layout.allCases.flatMap { [IslandRenderer.metrics($0), IslandRenderer.metrics($0, aspect: 2)] }

    private func place(_ name: String, _ metrics: IslandMetrics, _ language: Language = .en) throws -> IslandPlacement {
        let fixture = try #require(IslandFixtures.named(name, language), "no fixture named \(name)")
        return IslandLayout.place(fixture.snapshot, ctx: IslandContext(metrics: metrics))
    }

    @Test func atRestItIsTheSmallestShape() throws {
        #expect(try place("rest", capsule) == IslandPlacement(rect: CGRect(x: -20, y: 3, width: 40, height: 24)))
        #expect(try place("rest", notch) == IslandPlacement(rect: CGRect(x: -131, y: 0, width: 262, height: 32)))
        #expect(try place("rest", IslandRenderer.metrics(.island)) == IslandPlacement(rect: CGRect(x: -118, y: 6, width: 34, height: 34)))
    }

    @Test(arguments: Language.allCases) func everyFixtureFitsItsDisplay(_ language: Language) throws {
        for metrics in all {
            let stage = CGRect(x: -metrics.stage.width / 2, y: 0, width: metrics.stage.width, height: metrics.stage.height)
            let widest = metrics.closed(trailing: metrics.maxTrailing).width
            for fixture in IslandFixtures.all(language) {
                let snapshot = fixture.snapshot
                let place = IslandLayout.place(snapshot, ctx: IslandContext(metrics: metrics))
                #expect(stage.contains(place.rect), "\(fixture.name): \(place.rect) leaves the stage")
                #expect(place.rect.minY == metrics.top - (place.open ? metrics.rise : 0))
                #expect(place.trailing == !TrailingView.isEmpty(snapshot))
                #expect(place.open == (snapshot.isOpen || snapshot.mirror), "\(fixture.name)")
                if place.open {
                    // The mirror alone is a narrow card.
                    let least = (snapshot.isOpen ? metrics.openWidth : IslandMetrics.compactWidth) + 2 * metrics.flare
                    #expect(place.rect.width >= least && (snapshot.isOpen || place.rect.width < metrics.openWidth), "\(fixture.name)")
                    #expect(place.rect.height > metrics.bar + 20, "\(fixture.name) is open but no taller than a bar")
                    #expect(place.faceInCard == (snapshot.question != nil))
                } else {
                    #expect(place.rect.height == metrics.bar)
                    #expect(place.rect.width <= widest, "\(fixture.name): the bar is \(place.rect.width) wide")
                }
                // Measuring twice gives the same answer: nothing in it depends on what was measured before.
                #expect(IslandLayout.place(snapshot, ctx: IslandContext(metrics: metrics)) == place)
            }
        }
    }

    /// A pointer comes to rest on the bar and the tiles open. Were any of the bar left outside the open shape, the island
    /// would fold under a pointer that never moved, come back under it and open again, for ever.
    @Test(arguments: Language.allCases) func openingLeavesNoneOfTheBarOutside(_ language: Language) {
        for metrics in all {
            for fixture in IslandFixtures.all(language) {
                var snapshot = fixture.snapshot
                snapshot.revealed = false
                let before = IslandLayout.place(snapshot, ctx: IslandContext(metrics: metrics))
                snapshot.revealed = true
                let after = IslandLayout.place(snapshot, ctx: IslandContext(metrics: metrics))
                #expect(metrics.reach(after.rect).contains(metrics.reach(before.rect)), "\(fixture.name): \(after.rect) leaves some of \(before.rect) out")
            }
        }
    }

    /// The same beside a housing with the island's own rules at work: the pointer rests on the far end of a line, and the line
    /// ends, or gives way to a card, while it is there.
    @Test(arguments: [IslandMetrics.Layout.notch, .island], [1, 2]) func aPointerOnTheFarEndOfTheLineStaysOnTheIsland(_ layout: IslandMetrics.Layout, _ aspect: Int) {
        let metrics = IslandRenderer.metrics(layout, aspect: CGFloat(aspect)), clock = Clock()
        var waiting = IslandEvent(session: "agent:claude:1", mood: .needsYou, text: "Needs your OK: running swift test")
        waiting.project = "a-rather-long-project-name"
        // A message lasts four seconds; a question folds after twelve and comes back after thirty.
        for (event, folds) in [(IslandEvent(session: nil, mood: .idle, text: "Time to look away from the screen for a while"), 0.0), (waiting, 13)] {
            let island = Island(now: { clock.now })
            let model = IslandModel(snapshot: island.snapshot, ctx: IslandContext(metrics: metrics))
            func follow(after seconds: TimeInterval) {
                clock.now += seconds
                island.tick()
                model.place = IslandLayout.place(island.snapshot, ctx: model.ctx, current: model.place.rect)
                model.snapshot = island.snapshot
            }
            island.post(event)
            follow(after: folds)
            let pointer = CGPoint(x: model.place.rect.maxX - 1, y: 10)
            #expect(!model.place.open && pointer.x > metrics.openWidth / 2 + metrics.flare, "or there is nothing to see here")
            island.handle(.hover(true))
            follow(after: 0)
            #expect(model.place.open && metrics.reach(model.place.rect).contains(pointer), "opened")
            follow(after: 20)
            #expect(island.snapshot.line == nil && metrics.reach(model.place.rect).contains(pointer), "the line has gone")
            // Once the pointer has left he is as narrow as ever.
            island.handle(.hover(false))
            follow(after: 7)
            #expect(model.place == IslandLayout.place(island.snapshot, ctx: model.ctx) && !model.place.open)
        }
    }

    @Test func aLongLineIsCutRatherThanGrowingTheBar() throws {
        #expect(try place("long-line", capsule).rect.width == capsule.closed(trailing: capsule.maxTrailing).width)
        #expect(try place("long-line", notch).rect == notch.closed(trailing: notch.maxTrailing))
        #expect(try place("message", capsule).rect.width < 200)
    }

    @Test func aCapsuleDropsItsBarRowWhenTheFaceMovesIntoTheCard() throws {
        let alone = try place("question", capsule)
        #expect(alone.faceInCard && !alone.header)
        // The microphone's dot is never out of sight while it is open.
        var listening = try #require(IslandFixtures.named("question")).snapshot
        listening.mic = true
        let both = IslandLayout.place(listening, ctx: IslandContext(metrics: capsule))
        #expect(both.faceInCard && both.header && both.trailing)
        // Around a housing the row is the housing's: it always stays.
        #expect(try place("question", notch).header)
        // Nothing but the face to show: the row stays for him.
        #expect(try place("chat-typing", capsule).header)
    }

    @Test func cardsAreAsTallAsWhatTheyHold() throws {
        let notice = try place("notice", capsule).rect.height, question = try place("question", capsule).rect.height
        let confirm = try place("confirm", capsule).rect.height, answered = try place("confirm-answered", capsule).rect.height
        #expect(notice < question)          // no button
        #expect(question < confirm)         // two lines of text and the countdown
        #expect(answered < confirm)         // the buttons are gone
        // Each tile is one 44 pt row.
        let four = try place("tiles-4", capsule).rect.height, eight = try place("tiles-8", capsule).rect.height
        let rows: CGFloat = 4 * 44
        #expect(eight - four == rows)
    }

    /// What is about to be allowed is on the card to its last word, with Allow on the display under it. The island hands
    /// on 500 code points at most: they fit on the smallest display, in the widest letters, beside the widest form.
    @Test(arguments: [1, 2]) func aRequestIsShownWhole(_ aspect: Int) {
        let small = NotchGeometry.metrics(for: ScreenFacts(size: CGSize(width: 1280, height: 720), menuBar: 24), aspect: CGFloat(aspect))
        func height(_ text: String) -> CGFloat {
            var snapshot = IslandSnapshot()
            snapshot.question = Question(session: SessionID.hands, title: "On your Mac", text: text,
                                         kind: .confirm(asked: .distantPast, deadline: .distantFuture, answered: false))
            snapshot.mic = true   // the bar stays above the card
            return IslandLayout.place(snapshot, ctx: IslandContext(metrics: small)).rect.height
        }
        // One word a line. Every line more makes the card taller by the same: nothing is ever cut.
        let word = "WWWWWWWWWWWWWWW", line = height("\(word) \(word) \(word) \(word)") - height("\(word) \(word) \(word)")
        #expect(line > 15)
        for lines in [8, 9, 20, 30] {
            let whole = height("\(word) \(word) \(word)") + CGFloat(lines - 3) * line
            #expect(abs(height(Array(repeating: word, count: lines).joined(separator: " ")) - whole) <= 2, "\(lines) lines")
        }
        let room = small.stage.height - small.top - 8
        #expect(height(String(repeating: "Щ", count: 500)) < room)
        // Line breaks do not push it off.
        #expect(height(Array(repeating: "a", count: 120).joined(separator: "\n")) == height(Array(repeating: "a", count: 120).joined(separator: " ")))
    }

    /// As much of something wider than any letter is written smaller: its end is still there, and so are the buttons and
    /// the time left under it.
    @Test(arguments: [1, 2]) func aRequestKeepsItsButtonsWhateverItIsMadeOf(_ aspect: Int) throws {
        let small = NotchGeometry.metrics(for: ScreenFacts(size: CGSize(width: 1280, height: 720), menuBar: 24), aspect: CGFloat(aspect))
        func card(_ text: String) throws -> (picture: NSBitmapImageRep, shape: CGRect) {
            var snapshot = IslandSnapshot()
            let asked = IslandFixtures.now
            snapshot.question = Question(session: SessionID.hands, title: "On your Mac", text: text,
                                         kind: .confirm(asked: asked, deadline: asked.addingTimeInterval(60), answered: false))
            snapshot.mic = true   // the bar stays above the card
            var ctx = IslandContext(metrics: small)
            ctx.now = asked
            let place = IslandLayout.place(snapshot, ctx: ctx)
            let renderer = ImageRenderer(content: IslandView(snapshot: snapshot, place: place, ctx: ctx, canvas: small.stage).environment(\.colorScheme, .dark))
            renderer.scale = 1
            return (NSBitmapImageRep(cgImage: try #require(renderer.cgImage)), place.rect.offsetBy(dx: small.stage.width / 2, dy: 0))
        }
        // The longest dash, a whole sentence in one sign, a cuneiform number, a tab, words a line long, a digit with seven signs before it,
        // a letter with seven vowel signs under it.
        let letters = ["\u{2E3B}", "\u{FDFD}", "\u{1242B}", "\t", "WWWWWWWWWWWWWWW ", String(repeating: "\u{600}", count: 7) + "\u{661}",
                       "\u{F40}" + String(repeating: "\u{F74}", count: 7)]
        for letter in letters {
            let text = String(repeating: letter, count: 499 / letter.unicodeScalars.count)
            let (picture, shape) = try card(text + "A")
            // Allow is the only blue on the right; the bar under it needs 28 points more.
            var blue: [Int] = []
            for y in 0..<picture.pixelsHigh {
                for x in stride(from: Int(shape.maxX) - 100, to: Int(shape.maxX) - 14, by: 4) {
                    guard let color = picture.colorAt(x: x, y: y), color.blueComponent > 0.9, color.redComponent < 0.2 else { continue }
                    blue.append(y)
                    break
                }
            }
            #expect(blue.count >= 27 && blue[blue.count - 1] + 28 < Int(shape.maxY), "\(letter): rows \(blue), the shape ends at \(shape.maxY)")
            #expect(try card(text + "B").picture.tiffRepresentation != picture.tiffRepresentation, "\(letter): the end is cut")
        }
    }

    /// A wide form leaves less room beside him: what a permission is for goes on in the next line, it is not cut.
    @Test func thePermissionsAreNamedWhole() {
        func checklist(_ aspect: CGFloat, _ setup: SetupState = SetupState(accessibility: true, screen: false)) -> CGFloat {
            func height(_ kind: Question.Kind) -> CGFloat {
                var snapshot = IslandSnapshot()
                snapshot.question = Question(session: SessionID.hands, title: "Mac", text: "OK?", kind: kind)
                return IslandLayout.place(snapshot, ctx: IslandContext(metrics: IslandRenderer.metrics(.capsule, aspect: aspect))).rect.height
            }
            return height(.setup(setup)) - height(.open)
        }
        #expect(checklist(4) > checklist(1) + 10)
        // Where System Settings has no switch to flip, what to press there stands under the first of them, until that is done.
        let steps = checklist(1, SetupState(accessibility: false, screen: false, wholeMac: "Override System Protections"))
        #expect(steps > checklist(1, SetupState(accessibility: false, screen: false)) + 25)
        #expect(checklist(1, SetupState(accessibility: true, screen: false, wholeMac: "Override System Protections")) == checklist(1))
    }

    @Test func aLongReplyStopsGrowingAtSixLines() throws {
        let typing = try place("chat-typing", capsule).rect.height, long = try place("chat-long", capsule).rect.height
        let most = typing + ReplyText.maxHeight + 40   // the echo of the question and the gap above the field
        #expect(long > typing + ReplyText.maxHeight)
        #expect(long <= most)
        // Short replies take only the lines they have.
        #expect(try place("chat-replying", capsule).rect.height < long - 40)
    }

    @Test func theMirrorAloneIsANarrowCard() throws {
        let mirror = try place("mirror", capsule)
        #expect(mirror.open && mirror.rect.width == IslandMetrics.compactWidth)
        #expect(mirror.rect.height > MirrorView.size.height)
    }

    @Test func whatVoiceOverSays() {
        var snapshot = IslandSnapshot()
        #expect(IslandView.spoken(snapshot) == tr("at rest", "отдыхает"))
        snapshot.mood = .needsYou
        snapshot.line = StatusLine(kind: .lasting, icon: .exclamation, tint: .attention, text: "Needs you · api", meta: "2m")
        #expect(IslandView.spoken(snapshot).hasSuffix(". Needs you · api 2m"))
        snapshot.line = nil
        snapshot.summary = "9 working · 1 needs you"
        #expect(IslandView.spoken(snapshot).hasSuffix(". 9 working, 1 needs you"))
    }

    @Test func theHintRowNamesItsKeysForVoiceOver() {
        var ctx = IslandContext(metrics: capsule)
        let all = HintRow.spoken(handsFree: false, ctx: ctx)
        #expect(all.contains("Shift Command") && all.contains("fn"))
        #expect(HintRow.spoken(handsFree: true, ctx: ctx) != all)
        ctx.settings.dictationKey = "rightOption"
        #expect(HintRow.spoken(handsFree: false, ctx: ctx).contains("Option"))
        // What is switched off or not allowed is not advertised.
        ctx.settings.dictation = false
        ctx.hints = IslandHints(handsFree: false, dictation: true)
        #expect(HintRow.spoken(handsFree: false, ctx: ctx) == tr("Click the island to chat", "Нажмите на остров, чтобы открыть чат"))
    }
}

/// The offscreen renderer: every state draws, at the size the layout says.
@MainActor @Suite struct IslandRendererTests {
    private func bitmap(_ snapshot: IslandSnapshot, _ layout: IslandMetrics.Layout, scale: Double, backdrop: Bool = false) throws -> NSBitmapImageRep {
        var options = IslandRenderer.Options()
        options.now = IslandFixtures.now
        let data = try #require(IslandRenderer.png(snapshot, layout, scale: scale, backdrop: backdrop, options: options))
        #expect(data.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
        return try #require(NSBitmapImageRep(data: data))
    }

    private func alpha(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) -> CGFloat {
        image.colorAt(x: x, y: y)?.alphaComponent ?? -1
    }

    @Test func theCapsuleAtRestIsABlackPillOnNothing() throws {
        for scale in [1.0, 2.0] {
            let image = try bitmap(IslandSnapshot(), .capsule, scale: scale)
            #expect(image.pixelsWide == Int(40 * scale) && image.pixelsHigh == Int(24 * scale))
            let middle = try #require(image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh - 2))
            #expect(middle.alphaComponent > 0.99 && middle.redComponent < 0.01 && middle.blueComponent < 0.01)
            // The corners of the bounding box are outside the pill: clicks there go through.
            #expect(alpha(image, 0, 0) == 0 && alpha(image, image.pixelsWide - 1, image.pixelsHigh - 1) == 0)
        }
    }

    @Test func aroundAHousingItHangsFromTheTopEdge() throws {
        let image = try bitmap(IslandSnapshot(), .notch, scale: 2)
        #expect(image.pixelsWide == 524 && image.pixelsHigh == 64)
        #expect(alpha(image, 262, 32) > 0.99)
        #expect(alpha(image, 6, 0) > 0.9)                      // the flare reaches along the edge
        #expect(alpha(image, 1, 62) == 0)                      // and is gone below it
        #expect(alpha(image, 16, 62) == 0 && alpha(image, 30, 40) > 0.99)   // a rounded bottom corner on the body
    }

    /// Only the live panel has it: the faint strip that makes the gap above a capsule, and one
    /// row above the display, the island's for a click.
    @Test func theLiveStageReachesTheDisplaysEdgeAndARowAboveIt() throws {
        for layout in IslandMetrics.Layout.allCases {
            let metrics = IslandRenderer.metrics(layout)
            var ctx = IslandContext(metrics: metrics)
            ctx.live = true
            let model = IslandModel(snapshot: IslandSnapshot(), ctx: ctx)
            let renderer = ImageRenderer(content: IslandStage(model: model).frame(width: metrics.stage.width, height: 40, alignment: .top).clipped())
            renderer.scale = 1
            renderer.isOpaque = false
            let image = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            // Row 0 is the overhang; the display starts at row 1.
            let centre = image.pixelsWide / 2, rect = model.place.rect
            let middle = centre + Int(rect.midX), first = Int(metrics.top) + 1
            for row in 0..<first {
                #expect(abs(alpha(image, middle, row) - 0.02) < 0.005, "\(layout), row \(row)")
            }
            #expect(alpha(image, middle, first) > 0.99, "\(layout): the shape")
            if layout != .notch {
                // The strip ends one row inside the shape: seen where a capsule's round end leaves its box's corner free.
                let corner = centre + Int(rect.minX) + 1
                #expect(abs(alpha(image, corner, first) - 0.02) < 0.005 && alpha(image, corner, first + 1) == 0)
            }
            #expect(alpha(image, centre + Int(rect.maxX) + 2, 0) == 0)   // nothing beside the island
        }
    }

    @Test func everyFixtureDrawsInEveryLayout() throws {
        for fixture in IslandFixtures.all(.en) {
            for layout in IslandMetrics.Layout.allCases {
                var metrics = IslandRenderer.metrics(layout)
                if !IslandLayout.widensSystemsIsland(fixture.snapshot) { metrics.island = -metrics.shortest...metrics.shortest }
                let place = IslandLayout.place(fixture.snapshot, ctx: IslandContext(metrics: metrics))
                let image = try bitmap(fixture.snapshot, layout, scale: 1)
                #expect(image.pixelsWide == Int(place.rect.width) && image.pixelsHigh == Int(place.rect.height), "\(fixture.name)")
            }
        }
    }

    /// A session at rest with nothing to report is there, and quieter than one that has something.
    @Test func anIdleTileIsQuiet() throws {
        func light(_ kind: Tile.Kind) throws -> CGFloat {
            var snapshot = IslandSnapshot()
            snapshot.revealed = true
            snapshot.tiles = [Tile(id: "a", kind: kind, mark: .dot(hue: 120), tint: .neutral, title: "Draft the changelog", subtitle: "blog", status: "Idle")]
            let image = try bitmap(snapshot, .capsule, scale: 1)
            // The row alone: under the bar, above the hints.
            let row = (32..<74).flatMap { y in (0..<image.pixelsWide).compactMap { image.colorAt(x: $0, y: y)?.brightnessComponent } }
            return row.reduce(0, +)
        }
        let idle = try light(.idle), done = try light(.done)
        #expect(idle > 0 && idle < 0.7 * done, "\(idle) of \(done)")
    }

    /// Text from outside is drawn as it is. In Markdown `\*` is a star: the command on the card would not be the one that runs.
    @Test(arguments: ["question title", "question", "confirm", "tile title", "tile activity", "tile status", "heard", "reply", "line"])
    func nothingFromOutsideIsMarkdown(_ place: String) throws {
        func shown(_ text: String) throws -> Data? {
            var snapshot = IslandSnapshot(), chat = ChatSnapshot()
            var tile = Tile(id: "a", kind: .working, mark: .icon(.question), tint: .working, title: "a", subtitle: "b", status: "c")
            let now = IslandFixtures.now
            switch place {
            case "question title": snapshot.question = Question(session: "a", title: text, text: "b", kind: .open)
            case "question": snapshot.question = Question(session: "a", title: "a", text: text, kind: .open)
            case "confirm": snapshot.question = Question(session: "a", title: "a", text: text, kind: .confirm(asked: now, deadline: now + 60, answered: false))
            case "tile title": tile.title = text
            case "tile activity": tile.activity = text
            case "tile status": tile.status = text
            case "heard": chat.heard = text; snapshot.chat = chat
            case "reply": chat.reply = text; snapshot.chat = chat
            default: snapshot.line = StatusLine(kind: .message, icon: .check, tint: .done, text: text)
            }
            if place.hasPrefix("tile") { snapshot.revealed = true; snapshot.tiles = [tile] }
            return try bitmap(snapshot, .notch, scale: 1).tiffRepresentation
        }
        #expect(try shown("2*3") == shown("2*3"))
        #expect(try shown("2\\*3") != shown("2*3"))
    }

    /// Motion "reduced", as with the system's Reduce Motion: once one mood has given way to the next, he holds still.
    @Test func withReducedMotionHeHoldsStillAtWork() throws {
        func pictures(_ motion: String) throws -> Int {
            var snapshot = IslandSnapshot(), options = IslandRenderer.Options()
            (snapshot.mood, snapshot.moodSince) = (.working, IslandFixtures.now)
            options.settings.motion = motion
            return Set([5.0, 5.4, 6.1].map { second -> Data? in
                options.now = IslandFixtures.now + second
                return IslandRenderer.png(snapshot, .notch, scale: 1, options: options)
            }).count
        }
        #expect(try pictures("reduced") == 1)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { #expect(try pictures("calm") == 3) }
    }

    @Test func theBackdropIsTheTopOfAScreen() throws {
        let image = try bitmap(IslandSnapshot(), .capsule, scale: 1, backdrop: true)
        #expect(image.pixelsWide == 920 && image.pixelsHigh == 27 + 44)
        #expect(alpha(image, 5, 60) > 0.99)   // wallpaper everywhere
    }

    @Test func fixturesCoverEveryStateInBothLanguages() {
        let english = IslandFixtures.all(.en), russian = IslandFixtures.all(.ru)
        #expect(english.map(\.name) == russian.map(\.name))
        #expect(Set(english.map(\.name)).count == english.count)
        let kinds = Set(english.flatMap { $0.snapshot.tiles.map(\.kind) })
        #expect(kinds.count == 14, "a tile kind has no fixture: \(kinds.count) of 14")
        #expect(Set(english.map(\.snapshot.mood)).isSuperset(of: [.idle, .listening, .working, .needsYou, .done, .sleep]))
        #expect(Set(english.flatMap { $0.snapshot.tiles.isEmpty ? [] : [$0.snapshot.tiles.count] }).isSuperset(of: [1, 4, 8]))
        for name in ["rest", "rest-working", "message", "asleep", "question-folded", "question", "confirm", "setup", "work",
                     "chat-listening", "chat-replying", "chat-typing", "hands-free", "dictating", "dictating-words", "dictating-tapped", "mirror"] {
            #expect(IslandFixtures.named(name, .en) != nil && IslandFixtures.named(name, .ru) != nil, "\(name)")
        }
        // Russian fixtures are in Russian.
        let cyrillic = russian.filter { $0.snapshot.question?.text.unicodeScalars.contains { (0x400...0x4FF).contains($0.value) } == true }
        #expect(cyrillic.count == russian.filter { $0.snapshot.question != nil }.count)
    }
}
