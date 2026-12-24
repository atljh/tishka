import AppKit
import SwiftUI
import Testing
import TishkaCore
@testable import TishkaKit

/// Where the shape goes for each fixture. Nothing here depends on the width of a particular
/// string, so the suite holds in either language.
@MainActor @Suite struct IslandLayoutTests {
    private let capsule = IslandRenderer.metrics(notch: false)
    private let notch = IslandRenderer.metrics(notch: true)

    private func place(_ name: String, _ metrics: IslandMetrics, _ language: Language = .en) throws -> IslandPlacement {
        let fixture = try #require(IslandFixtures.named(name, language), "no fixture named \(name)")
        return IslandLayout.place(fixture.snapshot, ctx: IslandContext(metrics: metrics))
    }

    @Test func atRestItIsTheSmallestShape() throws {
        #expect(try place("rest", capsule) == IslandPlacement(rect: CGRect(x: -20, y: 3, width: 40, height: 24)))
        #expect(try place("rest", notch) == IslandPlacement(rect: CGRect(x: -131, y: 0, width: 262, height: 32)))
    }

    @Test(arguments: Language.allCases) func everyFixtureFitsItsDisplay(_ language: Language) throws {
        for metrics in [capsule, notch] {
            let stage = CGRect(x: -metrics.stage.width / 2, y: 0, width: metrics.stage.width, height: metrics.stage.height)
            let widest = metrics.closed(trailing: metrics.maxTrailing).width
            for fixture in IslandFixtures.all(language) {
                let snapshot = fixture.snapshot
                let place = IslandLayout.place(snapshot, ctx: IslandContext(metrics: metrics))
                #expect(stage.contains(place.rect), "\(fixture.name): \(place.rect) leaves the stage")
                #expect(place.rect.minY == metrics.top)
                #expect(place.trailing == !TrailingView.isEmpty(snapshot))
                #expect(place.open == (snapshot.isOpen || snapshot.mirror), "\(fixture.name)")
                if place.open {
                    // The mirror alone is a narrow card, never narrower than the bar above it.
                    if snapshot.isOpen { #expect(place.content == metrics.openWidth, "\(fixture.name)") }
                    else { #expect(place.content >= IslandMetrics.compactWidth && place.content < metrics.openWidth, "\(fixture.name)") }
                    #expect(place.rect.width == place.content + 2 * metrics.flare)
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

    @Test func aLongLineIsCutRatherThanGrowingTheBar() throws {
        #expect(try place("long-line", capsule).rect.width == capsule.closed(trailing: capsule.maxTrailing).width)
        #expect(try place("long-line", notch).rect == notch.closed(trailing: notch.maxTrailing))
        #expect(try place("message", capsule).rect.width < 200)
    }

    @Test func aCapsuleDropsItsBarRowWhenTheFaceMovesIntoTheCard() throws {
        let alone = try place("question", capsule), withDots = try place("question-long", capsule)
        #expect(alone.faceInCard && !alone.header)
        #expect(withDots.faceInCard && withDots.header)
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
        let narrow = IslandMetrics.compactWidth
        #expect(mirror.open && mirror.content == narrow)
        #expect(mirror.rect.height > MirrorView.size.height)
    }

    @Test func whatVoiceOverSays() {
        var snapshot = IslandSnapshot()
        #expect(IslandView.spoken(snapshot) == tr("at rest", "отдыхает"))
        snapshot.mood = .needsYou
        snapshot.line = StatusLine(kind: .lasting, icon: .exclamation, tint: .attention, text: "Needs you · api", meta: "2m")
        #expect(IslandView.spoken(snapshot).hasSuffix(". Needs you · api 2m"))
        snapshot.line = nil
        snapshot.dots = [SessionDot(id: "a", hue: 0, state: .waiting), SessionDot(id: "b", hue: 0, state: .working), SessionDot(id: "c", hue: 0, state: .working)]
        #expect(DotsView.summary(snapshot.dots) == tr("Sessions: waiting 1, working 2", "Сессии: в ожидании 1, в работе 2"))
        #expect(IslandView.spoken(snapshot).hasSuffix(DotsView.summary(snapshot.dots)))
    }

    @Test func theHintRowNamesItsKeysForVoiceOver() {
        var ctx = IslandContext(metrics: capsule)
        let all = HintRow.spoken(handsFree: false, ctx: ctx)
        #expect(all.contains("Shift Command") && all.contains("fn"))
        #expect(HintRow.spoken(handsFree: true, ctx: ctx) != all)
        ctx.dictationKey = "rightOption"
        #expect(HintRow.spoken(handsFree: false, ctx: ctx).contains("Option"))
        // What is switched off or not allowed is not advertised.
        ctx.dictation = false
        ctx.hints = IslandHints(handsFree: false, dictation: true)
        #expect(HintRow.spoken(handsFree: false, ctx: ctx) == tr("Click the island to chat", "Нажмите на остров, чтобы открыть чат"))
    }
}

/// The offscreen renderer: every state draws, at the size the layout says.
@MainActor @Suite struct IslandRendererTests {
    private func bitmap(_ snapshot: IslandSnapshot, notch: Bool, scale: Double, backdrop: Bool = false) throws -> NSBitmapImageRep {
        var options = IslandRenderer.Options()
        options.now = IslandFixtures.now
        let data = try #require(IslandRenderer.png(snapshot, notch: notch, scale: scale, backdrop: backdrop, options: options))
        #expect(data.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
        return try #require(NSBitmapImageRep(data: data))
    }

    private func alpha(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) -> CGFloat {
        image.colorAt(x: x, y: y)?.alphaComponent ?? -1
    }

    @Test func theCapsuleAtRestIsABlackPillOnNothing() throws {
        for scale in [1.0, 2.0] {
            let image = try bitmap(IslandSnapshot(), notch: false, scale: scale)
            #expect(image.pixelsWide == Int(40 * scale) && image.pixelsHigh == Int(24 * scale))
            let middle = try #require(image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh - 2))
            #expect(middle.alphaComponent > 0.99 && middle.redComponent < 0.01 && middle.blueComponent < 0.01)
            // The corners of the bounding box are outside the pill: clicks there go through.
            #expect(alpha(image, 0, 0) == 0 && alpha(image, image.pixelsWide - 1, image.pixelsHigh - 1) == 0)
        }
    }

    @Test func aroundAHousingItHangsFromTheTopEdge() throws {
        let image = try bitmap(IslandSnapshot(), notch: true, scale: 2)
        #expect(image.pixelsWide == 524 && image.pixelsHigh == 64)
        #expect(alpha(image, 262, 32) > 0.99)
        #expect(alpha(image, 6, 0) > 0.9)                      // the flare reaches along the edge
        #expect(alpha(image, 1, 62) == 0)                      // and is gone below it
        #expect(alpha(image, 16, 62) == 0 && alpha(image, 30, 40) > 0.99)   // a rounded bottom corner on the body
    }

    /// Only the live panel has it: the faint strip that makes the gap above a capsule, and one
    /// row above the display, the island's for a click.
    @Test func theLiveStageReachesTheDisplaysEdgeAndARowAboveIt() throws {
        for notch in [false, true] {
            let metrics = IslandRenderer.metrics(notch: notch)
            var ctx = IslandContext(metrics: metrics)
            ctx.live = true
            let model = IslandModel(snapshot: IslandSnapshot(), ctx: ctx)
            let renderer = ImageRenderer(content: IslandStage(model: model).frame(width: metrics.stage.width, height: 40, alignment: .top).clipped())
            renderer.scale = 1
            renderer.isOpaque = false
            let image = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            // Row 0 is the overhang; the display starts at row 1.
            let middle = image.pixelsWide / 2, first = Int(metrics.top) + 1
            for row in 0..<first {
                #expect(abs(alpha(image, middle, row) - 0.02) < 0.005, "notch \(notch), row \(row)")
            }
            #expect(alpha(image, middle, first) > 0.99, "notch \(notch): the shape")
            if !notch {
                // The strip ends one row inside the shape: seen where a capsule's round end leaves its box's corner free.
                let corner = middle + Int(model.place.rect.minX) + 1
                #expect(abs(alpha(image, corner, first) - 0.02) < 0.005 && alpha(image, corner, first + 1) == 0)
            }
            #expect(alpha(image, middle + Int(model.place.rect.maxX) + 2, 0) == 0)   // nothing beside the island
        }
    }

    @Test func everyFixtureDrawsInBothLayouts() throws {
        for fixture in IslandFixtures.all(.en) {
            for notch in [false, true] {
                let metrics = IslandRenderer.metrics(notch: notch)
                let place = IslandLayout.place(fixture.snapshot, ctx: IslandContext(metrics: metrics))
                let image = try bitmap(fixture.snapshot, notch: notch, scale: 1)
                #expect(image.pixelsWide == Int(place.rect.width) && image.pixelsHigh == Int(place.rect.height), "\(fixture.name)")
            }
        }
    }

    @Test func theBackdropIsTheTopOfAScreen() throws {
        let image = try bitmap(IslandSnapshot(), notch: false, scale: 1, backdrop: true)
        #expect(image.pixelsWide == 920 && image.pixelsHigh == 27 + 44)
        #expect(alpha(image, 5, 60) > 0.99)   // wallpaper everywhere
    }

    @Test func fixturesCoverEveryStateInBothLanguages() {
        let english = IslandFixtures.all(.en), russian = IslandFixtures.all(.ru)
        #expect(english.map(\.name) == russian.map(\.name))
        #expect(Set(english.map(\.name)).count == english.count)
        let kinds = Set(english.flatMap { $0.snapshot.tiles.map(\.kind) })
        #expect(kinds.count == 13, "a tile kind has no fixture: \(kinds.count) of 13")
        #expect(Set(english.map(\.snapshot.mood)).isSuperset(of: [.idle, .listening, .working, .needsYou, .done, .sleep]))
        #expect(Set(english.flatMap { $0.snapshot.tiles.isEmpty ? [] : [$0.snapshot.tiles.count] }).isSuperset(of: [1, 4, 8]))
        for name in ["rest", "rest-dots", "message", "asleep", "question-folded", "question", "confirm", "setup", "work",
                     "chat-listening", "chat-replying", "chat-typing", "hands-free", "dictating", "mirror"] {
            #expect(IslandFixtures.named(name, .en) != nil && IslandFixtures.named(name, .ru) != nil, "\(name)")
        }
        // Russian fixtures are in Russian.
        let cyrillic = russian.filter { $0.snapshot.question?.text.unicodeScalars.contains { (0x400...0x4FF).contains($0.value) } == true }
        #expect(cyrillic.count == russian.filter { $0.snapshot.question != nil }.count)
    }
}
