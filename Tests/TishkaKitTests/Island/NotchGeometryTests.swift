import Foundation
import SwiftUI
import Testing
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
        var metrics: IslandMetrics { NotchGeometry.metrics(for: facts, fallbackBar: fallbackBar ?? 24) }
    }

    static let screens: [Screen] = {
        let url = Bundle.module.url(forResource: "screens", withExtension: "json", subdirectory: "Fixtures/island")!
        return try! JSONDecoder().decode([Screen].self, from: Data(contentsOf: url))
    }()

    @Test(arguments: screens) func metricsOfRealScreens(_ screen: Screen) {
        let metrics = screen.metrics
        #expect(metrics.layout == (screen.layout == "notch" ? .notch : .capsule))
        #expect(metrics.bar == screen.bar)
        #expect(metrics.top == screen.top)
        #expect(metrics.notch == screen.notch)
        #expect(metrics.openWidth == screen.openWidth)
    }

    @Test(arguments: screens) func everyShapeStaysOnTheStageAndOnWholePoints(_ screen: Screen) {
        let metrics = screen.metrics, stage = metrics.stage
        let bounds = CGRect(x: -stage.width / 2, y: 0, width: stage.width, height: stage.height)
        let shapes = [metrics.closed(trailing: 0), metrics.closed(trailing: 61.5), metrics.closed(trailing: metrics.maxTrailing),
                      metrics.open(content: metrics.openWidth, sections: 300, header: true),
                      metrics.open(content: IslandMetrics.compactWidth, sections: 150, header: false),
                      metrics.open(content: metrics.openWidth, sections: 5000, header: true)]
        for shape in shapes {
            #expect(bounds.contains(shape), "\(shape) leaves \(bounds)")
            #expect(shape.minX == shape.minX.rounded() && shape.minY == shape.minY.rounded())
            #expect(shape.maxY <= screen.height)
        }
        #expect(stage.width.truncatingRemainder(dividingBy: 2) == 0)
    }

    @Test func thisMacGetsACapsuleInTheMenuBar() {
        let metrics = NotchGeometry.metrics(for: ScreenFacts(size: CGSize(width: 2560, height: 1440), menuBar: 30), fallbackBar: 30)
        #expect(metrics.closed(trailing: 0) == CGRect(x: -20, y: 3, width: 40, height: 24))
        #expect(metrics.face == 20)
        // Centred, growing both ways, and still inside the 30 pt menu bar.
        let wide = metrics.closed(trailing: 100)
        #expect(wide.midX == 0 && wide.width == 144)
        #expect(wide.maxY <= 30)
        #expect(metrics.open(content: 420, sections: 200, header: true) == CGRect(x: -210, y: 3, width: 420, height: 230))
        #expect(metrics.open(content: 420, sections: 200, header: false).height == 200)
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
        #expect(metrics.face == 24)
        // A short line never makes the right ear smaller than the left.
        #expect(metrics.closed(trailing: 4) == rest)
        // Grown, it hangs from the top edge and flares on both sides.
        #expect(metrics.open(content: 420, sections: 100, header: true) == CGRect(x: -216, y: 0, width: 432, height: 132))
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
