import Foundation
import SwiftUI
import Testing
import TishkaCore
@testable import TishkaKit

@Suite struct NotchGeometryTests {
    struct Screen: Decodable, CustomTestStringConvertible {
        var name: String
        var width, height, menuBar, safeTop: CGFloat
        var auxLeft, auxRight, fallbackBar: CGFloat?
        var layout: String
        var bar, top, notch, openWidth: CGFloat

        var testDescription: String { name }
        var facts: ScreenFacts {
            ScreenFacts(size: CGSize(width: width, height: height), menuBar: menuBar, safeTop: safeTop, auxLeft: auxLeft, auxRight: auxRight)
        }
        func metrics(aspect: CGFloat = 1) -> IslandMetrics { NotchGeometry.metrics(for: facts, fallbackBar: fallbackBar ?? 24, aspect: aspect) }
    }

    static let screens: [Screen] = {
        let url = Bundle.module.url(forResource: "screens", withExtension: "json", subdirectory: "Fixtures/island")!
        return try! JSONDecoder().decode([Screen].self, from: Data(contentsOf: url))
    }()

    @Test(arguments: screens) func metricsOfRealScreens(_ screen: Screen) {
        let metrics = screen.metrics()
        #expect(metrics.layout.rawValue == screen.layout)
        #expect(metrics.bar == screen.bar)
        #expect(metrics.top == screen.top)
        #expect(metrics.housing == screen.notch)
        #expect(metrics.openWidth == screen.openWidth)
    }

    /// For a face as wide as it is high, and for a pair of eyes.
    @Test(arguments: screens, [1, 2]) func everyShapeStaysOnTheStageAndOnWholePoints(_ screen: Screen, _ aspect: Int) {
        var metrics = screen.metrics(aspect: CGFloat(aspect))
        let stage = metrics.stage, bounds = CGRect(x: -stage.width / 2, y: 0, width: stage.width, height: stage.height)
        // Beside a housing twice the same, beside macOS' island as far out as he ever goes, too.
        for (island, trailing) in [metrics.island, -metrics.farthest...metrics.farthest].flatMap({ island in [0, 62, metrics.maxTrailing].map { (island, $0) } }) {
            metrics.island = island
            let bar = metrics.closed(trailing: trailing)
            let shapes = [bar, metrics.closed(trailing: max(0, trailing - 0.5)),
                          metrics.open(from: bar, content: metrics.openWidth, header: true) { _ in 300 },
                          metrics.open(from: bar, content: IslandMetrics.compactWidth, header: false) { _ in 150 },
                          metrics.open(from: bar, content: metrics.openWidth, header: true) { _ in 5000 }]
            for shape in shapes {
                #expect(bounds.contains(shape), "\(shape) leaves \(bounds)")
                #expect(shape.minX == shape.minX.rounded() && shape.minY == shape.minY.rounded())
                #expect(shape.maxY <= screen.height)
            }
            // Growing covers the whole bar, however long its line: a pointer resting on it stays on the island.
            for open in shapes.dropFirst(2) { #expect(metrics.reach(open).contains(metrics.reach(bar)), "\(open) leaves some of \(bar) out") }
        }
        #expect(stage.width.truncatingRemainder(dividingBy: 2) == 0)
    }

    /// The bar makes room for the form he takes, and keeps the same air around him.
    @Test func aPairOfEyesTakesTwoSquares() {
        let capsule = IslandRenderer.metrics(.capsule, aspect: 2), notch = IslandRenderer.metrics(.notch, aspect: 2)
        #expect(capsule.face == CGSize(width: 40, height: 20) && notch.face == CGSize(width: 48, height: 24))
        #expect(capsule.cardFace == CGSize(width: 104, height: 52))
        #expect(capsule.closed(trailing: 0) == CGRect(x: -30, y: 3, width: 60, height: 24))
        #expect(notch.closed(trailing: 0) == CGRect(x: -155, y: 0, width: 310, height: 32))
        let line = IslandRenderer.metrics(.capsule).closed(trailing: 100).width
        #expect(capsule.closed(trailing: 100).width == line + 20)
    }

    @Test func thisMacGetsACapsuleInTheMenuBar() {
        let metrics = NotchGeometry.metrics(for: ScreenFacts(size: CGSize(width: 2560, height: 1440), menuBar: 30), fallbackBar: 30)
        #expect(metrics.closed(trailing: 0) == CGRect(x: -20, y: 3, width: 40, height: 24))
        #expect(metrics.face == CGSize(width: 20, height: 20))
        // Centred, growing both ways, and still inside the 30 pt menu bar.
        let wide = metrics.closed(trailing: 100)
        #expect(wide.midX == 0 && wide.width == 144)
        #expect(wide.maxY <= 30)
        #expect(metrics.open(from: wide, content: 420, header: true) { _ in 200 } == CGRect(x: -210, y: 3, width: 420, height: 230))
        #expect(metrics.open(from: wide, content: 420, header: false) { _ in 200 }.height == 200)
        // The gap above a floating capsule is his too, and one point above the display.
        #expect(metrics.reach(metrics.closed(trailing: 0)) == CGRect(x: -20, y: -1, width: 40, height: 28))
        let notch = NotchGeometry.metrics(for: ScreenFacts(size: CGSize(width: 1512, height: 982), menuBar: 32, safeTop: 32, auxLeft: 663.5, auxRight: 663.5))
        let hanging = notch.closed(trailing: 0)
        #expect(notch.reach(hanging) == CGRect(x: hanging.minX, y: -1, width: hanging.width, height: hanging.height + 1))
    }

    @Test func aNotchKeepsTheFaceStillAndGrowsToTheRight() {
        let metrics = NotchGeometry.metrics(for: ScreenFacts(size: CGSize(width: 1512, height: 982), menuBar: 32, safeTop: 32, auxLeft: 663.5, auxRight: 663.5))
        let rest = metrics.closed(trailing: 0), line = metrics.closed(trailing: 120)
        // Flare, ear, housing, ear, flare: symmetric while there is nothing to say.
        #expect(rest == CGRect(x: -131, y: 0, width: 262, height: 32))
        #expect(line.minX == rest.minX)
        let rightEar: CGFloat = 93 + 8 + 120 + 12 + 6   // half the housing, gap, line, margin, flare
        #expect(line.maxX == rightEar)
        #expect(metrics.face == CGSize(width: 24, height: 24))
        // A short line never makes the right ear smaller than the left.
        #expect(metrics.closed(trailing: 4) == rest)
        // Grown, it hangs from the top edge and flares on both sides.
        #expect(metrics.open(from: rest, content: 420, header: true) { _ in 100 } == CGRect(x: -216, y: 0, width: 432, height: 132))
        // A line that reaches further than the grown shape takes it along, and what hangs under the bar has that width too.
        var given: CGFloat = 0
        let wide = metrics.open(from: line, content: 420, header: true) { given = $0; return 100 }
        let across: CGFloat = 216 + rightEar, inside: CGFloat = across - 12
        #expect(wide == CGRect(x: -216, y: 0, width: across, height: 132) && given == inside)
    }

    /// macOS' own island lies over every window. So nothing of his is ever where it reaches, and what is black there covers it
    /// whole. As measured on that Mac: 33 pt high, 30 to a side, 59 while other apps are controlled, up to 66 to the left and 77 to
    /// the right while the microphone is on, and 4 more all round under the pointer. The last is what he goes by untold.
    @MainActor @Test(arguments: [1, 2], [(30.0, 30.0), (59, 59), (66, 77), (128, 30), (30, 128), nil]) func nothingOfHisLiesUnderTheSystemsIsland(_ aspect: Int, _ ends: (Double, Double)?) {
        let screens = Self.screens.filter { $0.layout == "island" }
        #expect(screens.count > 2)
        for screen in screens {
            var metrics = screen.metrics(aspect: CGFloat(aspect))
            let unit = screen.safeTop / 40, (left, right) = ends.map { (($0.0 * unit).rounded(), ($0.1 * unit).rounded()) } ?? (66 * unit, 77 * unit)
            if ends != nil { metrics.island = -left...right }
            let widest = CGRect(x: -left - 4 * unit, y: 2.5 * unit, width: left + right + 8 * unit, height: 41 * unit)
            #expect(!metrics.reach(metrics.closed(trailing: 0)).intersects(widest), "at rest it is the user's to click: \(screen)")
            for fixture in IslandFixtures.all(.en) {
                let ctx = IslandContext(metrics: metrics), place = IslandLayout.place(fixture.snapshot, ctx: ctx)
                let view = IslandView(snapshot: fixture.snapshot, place: place, ctx: ctx, canvas: metrics.stage), head = metrics.header(open: place.open)
                #expect(!view.face(metrics, head).intersects(widest), "\(fixture.name) on \(screen)")
                #expect(!place.trailing || view.trailingX(metrics, place.rect) > widest.maxX, "\(fixture.name) on \(screen)")
                guard place.open else { continue }
                #expect(place.rect.contains(widest) && place.rect.minY + head + SectionsView.topPad(header: true) > widest.maxY, "\(fixture.name) on \(screen)")
            }
        }
    }

    /// Whatever grows round the camera, he stays where he is.
    @MainActor @Test(arguments: screens.filter { $0.layout != "capsule" }, [1, 2]) func besideACameraHeNeverMoves(_ screen: Screen, _ aspect: Int) {
        for island in [-30...30, -59...59, -66...77] as [ClosedRange<CGFloat>] { heNeverMoves(screen, aspect, island) }
    }
    @MainActor private func heNeverMoves(_ screen: Screen, _ aspect: Int, _ island: ClosedRange<CGFloat>) {
        var metrics = screen.metrics(aspect: CGFloat(aspect))
        metrics.island = island
        let rest = metrics.closed(trailing: 0), line = metrics.closed(trailing: 90)
        let places = [IslandPlacement(rect: rest), IslandPlacement(rect: line, trailing: true),
                      IslandPlacement(rect: metrics.open(from: rest, content: metrics.openWidth, header: true) { _ in 200 }, open: true),
                      IslandPlacement(rect: metrics.open(from: line, content: metrics.openWidth, header: true) { _ in 200 }, open: true, trailing: true)]
        let faces = places.map { IslandView(snapshot: IslandSnapshot(), place: $0, ctx: IslandContext(metrics: metrics), canvas: metrics.stage).face(metrics, metrics.header(open: $0.open)) }
        #expect(Set(faces.map(\.debugDescription)).count == 1, "\(faces)")
        #expect(places.allSatisfy { $0.rect.contains(faces[0]) })
    }

    @Test func halfPointsAndMissingAreasAreHandled() {
        // A housing reported with one auxiliary area missing is not a notch.
        let oneSided = NotchGeometry.metrics(for: ScreenFacts(size: CGSize(width: 1512, height: 982), menuBar: 32, safeTop: 32, auxLeft: 663.5))
        #expect(oneSided.layout == .capsule)
        // Areas that cover the whole width leave no housing to go around.
        let none = NotchGeometry.metrics(for: ScreenFacts(size: CGSize(width: 1512, height: 982), menuBar: 32, safeTop: 32, auxLeft: 756, auxRight: 756))
        #expect(none.layout == .capsule)
        // A menu bar lower than the smallest capsule: the capsule keeps its 22 pt and stays on the display.
        let low = NotchGeometry.metrics(for: ScreenFacts(size: CGSize(width: 1280, height: 720), menuBar: 20))
        #expect(low.bar == 22 && low.top == 0)
    }
}

@Suite struct IslandShapeTests {
    /// Arcs leave rounding noise of about 1e-15 on a path's bounds.
    private func near(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.001 && abs(a.minY - b.minY) < 0.001 && abs(a.maxX - b.maxX) < 0.001 && abs(a.maxY - b.maxY) < 0.001
    }

    @Test func aFloatingShapeIsARoundedRectangleOrACapsule() {
        let rect = CGRect(x: 10, y: 3, width: 144, height: 24)
        let capsule = IslandShape(radius: 12).path(in: rect)
        #expect(near(capsule.boundingRect, rect))
        #expect(capsule.contains(CGPoint(x: 82, y: 15)))
        #expect(!capsule.contains(CGPoint(x: 11, y: 4)))          // the corner is cut
        #expect(capsule.contains(CGPoint(x: 11, y: 15)))          // the end is not
        // A radius larger than the shape allows is clamped rather than drawn inside out.
        #expect(near(IslandShape(radius: 500).path(in: rect).boundingRect, rect))
    }

    @Test func aHangingShapeFlaresIntoTheTopEdge() {
        let rect = CGRect(x: 0, y: 0, width: 262, height: 32)
        let path = IslandShape(flare: 6, radius: 12).path(in: rect)
        #expect(near(path.boundingRect, rect))
        #expect(path.contains(CGPoint(x: 131, y: 16)))
        // Along the edge it is as wide as its rectangle; one flare down it is only the body.
        #expect(path.contains(CGPoint(x: 5.4, y: 0.6)) && path.contains(CGPoint(x: 256.6, y: 0.6)))
        #expect(!path.contains(CGPoint(x: 0.6, y: 5.4)) && !path.contains(CGPoint(x: 261.4, y: 5.4)))
        #expect(!path.contains(CGPoint(x: 3, y: 20)) && path.contains(CGPoint(x: 7, y: 20)))
        // The bottom corners are convex.
        #expect(!path.contains(CGPoint(x: 7, y: 31)) && path.contains(CGPoint(x: 12, y: 27)))
    }

    @Test func aPlacedShapeIsTheShapeAtItsRectangle() {
        let rect = CGRect(x: 40, y: 3, width: 420, height: 200)
        let placed = PlacedShape(rect: rect, flare: 0, radius: 24).path(in: CGRect(x: 0, y: 0, width: 900, height: 900))
        #expect(near(placed.boundingRect, rect))
        var moving = PlacedShape(rect: rect, flare: 0, radius: 24)
        moving.animatableData = PlacedShape(rect: CGRect(x: 0, y: 0, width: 40, height: 24), flare: 0, radius: 12).animatableData
        #expect(moving.rect == CGRect(x: 0, y: 0, width: 40, height: 24) && moving.radius == 12)
    }
}
