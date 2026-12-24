import AppKit
import SwiftUI
import Testing
import TishkaCore
@testable import TishkaKit

/// Scratch: can a test find and press SwiftUI buttons through the hosting view's accessibility tree,
/// in a window that is never shown?
@MainActor @Suite(.serialized) struct ScratchProbeTests {
    final class Box { var sent: [IslandAction] = [] }

    static func walk(_ element: Any, depth: Int = 0, into out: inout [(Int, String, String, NSObject)]) {
        guard let object = element as? NSObject else { return }
        let role = (object as? NSAccessibilityProtocol)?.accessibilityRole()?.rawValue ?? "?"
        let label = (object as? NSAccessibilityProtocol)?.accessibilityLabel() ?? ""
        out.append((depth, role, label, object))
        let children = (object as? NSAccessibilityProtocol)?.accessibilityChildren() ?? []
        for child in children { walk(child, depth: depth + 1, into: &out) }
    }

    @Test func accessibilityTree() async throws {
        _ = NSApplication.shared
        let box = Box()
        var ctx = IslandContext(metrics: IslandRenderer.metrics(notch: false))
        ctx.live = true
        ctx.visible = false
        ctx.send = { box.sent.append($0) }
        let snapshot = try #require(IslandFixtures.named("confirm", .en)).snapshot
        let model = IslandModel(snapshot: snapshot, ctx: ctx)
        let host = StageHostingView(rootView: IslandStage(model: model))
        host.sizingOptions = []
        let size = CGSize(width: ctx.metrics.stage.width, height: ctx.metrics.stage.height + 1)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 300_000_000)
        var nodes: [(Int, String, String, NSObject)] = []
        Self.walk(host, into: &nodes)
        for node in nodes { print("PROBE ax", String(repeating: "  ", count: node.0), node.1, "|", node.2, "|", type(of: node.3)) }
        let allow = nodes.first { $0.2 == "Allow" }
        print("PROBE ax allow found:", allow != nil)
        if let allow = allow?.3 as? NSAccessibilityProtocol {
            let pressed = allow.accessibilityPerformPress()
            try await Task.sleep(nanoseconds: 200_000_000)
            print("PROBE ax pressed:", pressed, "sent:", box.sent)
        }
        withExtendedLifetime(window) {}
    }
}
