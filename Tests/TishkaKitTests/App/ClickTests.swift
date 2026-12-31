#if os(macOS)
import AppKit
import SwiftUI
import Testing
import TishkaCore
@testable import TishkaKit

/// Clicks on the island as it is drawn, handed to a fully transparent panel inside this process: the pointer on
/// screen is not touched, and nothing takes the keyboard.
@MainActor @Suite(.serialized, .enabled(if: !NSScreen.screens.isEmpty)) struct ClickTests {
    private final class Sent { var actions: [IslandAction] = [] }

    /// What a click on each row of pixels down the middle of the island sends, from its top edge to its bottom one.
    /// - Parameter right: that far from its right edge instead.
    private func clicks(on snapshot: IslandSnapshot, step: Double = 7, right: Double? = nil) async throws -> [(y: Double, actions: [IslandAction])] {
        _ = NSApplication.shared
        let sent = Sent()
        var ctx = IslandContext(metrics: IslandRenderer.metrics(.capsule))
        ctx.live = true
        ctx.send = { sent.actions.append($0) }
        let model = IslandModel(snapshot: snapshot, ctx: ctx), stage = ctx.metrics.stage
        let size = CGSize(width: stage.width, height: stage.height + IslandMetrics.overhang)
        // SwiftUI takes clicks only in a window that is on screen; this one cannot be seen, and cannot be key.
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = StageHostingView(rootView: IslandStage(model: model))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(60))

        var found: [(Double, [IslandAction])] = []
        for y in stride(from: Double(model.place.rect.minY) + 3, to: Double(model.place.rect.maxY) - 2, by: step) {
            sent.actions = []
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                panel.sendEvent(try #require(NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: right.map { size.width / 2 + model.place.rect.width / 2 - $0 } ?? size.width / 2, y: size.height - IslandMetrics.overhang - y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            }   // let go at once: a press held for most of a second is no click to SwiftUI, and on a busy Mac a pause here is that long
            for _ in 0..<1_000 where sent.actions.isEmpty { try await Task.sleep(for: .milliseconds(10)) }   // a busy Mac answers late
            found.append((y, sent.actions))
        }
        return found
    }

    private var list: IslandSnapshot {
        var snapshot = IslandSnapshot()
        snapshot.revealed = true
        snapshot.summary = "1 needs you"
        snapshot.tiles = [Tile(id: "a", kind: .waiting, mark: .icon(.question), tint: .attention, title: "Claude Code", subtitle: "api", status: "Needs you")]
        return snapshot
    }

    @Test func noSpotOfTheOpenListIsDead() async throws {
        let clicks = try await clicks(on: list)
        #expect(clicks.count > 12)
        for (y, actions) in clicks { #expect(actions == [.tapBar] || actions == [.openTile("a")], "y \(y): \(actions)") }
        #expect(clicks.contains { $0.actions == [.openTile("a")] })
        #expect(clicks.last?.actions == [.tapBar], "the hint under the list does what it says")
    }

    @Test func theMicrophoneBesideTheFieldOnlyListens() async throws {
        let clicks = try await clicks(on: list, right: Dim.pad + Dim.control / 2)
        #expect(clicks.contains { $0.actions == [.talk] })
        #expect(clicks.allSatisfy { $0.actions.count == 1 }, "never the chat as well")
    }

    @Test func aClickWithNowhereToGoIsAnswered() {
        let island = Island(stateFile: nil)
        var effects = IslandEffects()
        effects.focusSession = { [island] in island.answerClick(found: AppFocus.activate(bundleID: $1, term: $1)) }
        island.effects = effects
        island.post(IslandEvent(session: "a", mood: .needsYou, text: "needs your OK", project: "api"))   // no app: over SSH, or in the background
        let before = island.snapshot.line?.text
        island.handle(.openTile("a"))
        #expect(island.snapshot.question == nil, "the card is folded: it has been seen")
        #expect(island.snapshot.line?.text == tr("Can't find its window", "Окно не найдено") && before != island.snapshot.line?.text)
    }
}
#endif
