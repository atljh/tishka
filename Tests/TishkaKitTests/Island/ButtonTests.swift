import AppKit
import SwiftUI
import Testing
import TishkaCore
@testable import TishkaKit

/// Every button of the island, pressed by the name VoiceOver reads out. In this process alone: no window, no pointer, no permission.
@MainActor @Suite(.serialized) struct ButtonTests {
    private final class Sent { var actions: [IslandAction] = [] }

    /// The names of all that can be pressed, and what each sends.
    private func buttons(_ name: String) async throws -> [String: [IslandAction]] {
        _ = NSApplication.shared
        let sent = Sent()
        var ctx = IslandContext(metrics: IslandRenderer.metrics(notch: false))
        ctx.live = true
        ctx.send = { sent.actions.append($0) }
        let stage = ctx.metrics.stage, snapshot = try #require(IslandFixtures.named(name, .en)).snapshot
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: stage.width, height: stage.height + IslandMetrics.overhang),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        let host = StageHostingView(rootView: IslandStage(model: IslandModel(snapshot: snapshot, ctx: ctx)))
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        NSApp.setValue(true, forKey: "accessibilityEnhancedUserInterface")   // SwiftUI names nothing until somebody listens
        for _ in 0..<500 where (host.accessibilityChildren() ?? []).isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        var found: [String: [IslandAction]] = [:]
        // SwiftUI's nodes answer the selectors of `NSAccessibility` without saying that they conform to it.
        func ask(_ element: NSObject, _ what: String) -> Any? {
            let selector = NSSelectorFromString(what)
            return element.responds(to: selector) ? element.perform(selector)?.takeUnretainedValue() : nil
        }
        func visit(_ element: NSObject, _ depth: Int) {
            guard depth < 40 else { return }
            let name = [ask(element, "accessibilityLabel"), ask(element, "accessibilityTitle")].lazy.compactMap { $0 as? String }.first { !$0.isEmpty }
            if ask(element, "accessibilityRole") as? String == NSAccessibility.Role.button.rawValue, let name {
                sent.actions = []
                let press = NSSelectorFromString("accessibilityPerformPress")
                if element.responds(to: press) {
                    typealias Press = @convention(c) (NSObject, Selector) -> Bool
                    _ = unsafeBitCast(element.method(for: press), to: Press.self)(element, press)
                }
                found[name, default: []] += sent.actions
                for extra in ask(element, "accessibilityCustomActions") as? [NSAccessibilityCustomAction] ?? [] {
                    sent.actions = []
                    _ = extra.handler?()
                    if let target = extra.target as? NSObject, let selector = extra.selector { _ = target.perform(selector) }
                    found["\(extra.name): \(name)"] = sent.actions
                }
            }
            for child in ask(element, "accessibilityChildren") as? [NSObject] ?? [] { visit(child, depth + 1) }
        }
        visit(host, 0)
        return found
    }

    /// The question of his hands: what Allow and Cancel do is the whole point of asking.
    @Test func allowAllowsAndCancelRefuses() async throws {
        let card = try await buttons("confirm")
        #expect(card["Allow"] == [.answer(true)])
        #expect(card["Cancel"] == [.answer(false)])
    }

    @Test func everyOtherButtonDoesWhatItSays() async throws {
        #expect(try await buttons("question")["Open"] == [.openQuestion])
        #expect(try await buttons("setup")["Open Settings"] == [.openQuestion])
        #expect(try await buttons("work")["Stop"] == [.stopWork])
        #expect(try await buttons("chat-replying")["Stop answering"] == [.stopReply])
        let steering = try await buttons("work-chat")
        #expect(steering["Ask by voice"] == [.talk] && steering["Stop"] == [.stopWork] && steering["Stop answering"] == nil, "one Stop is enough")
        let chat = try await buttons("chat-long")
        #expect(chat["Ask by voice"] == [.talk] && chat["Close the chat"] == [.closeChat])
    }

    @Test func everyTileOpensItsOwnAndCanBeDismissed() async throws {
        let list = try #require(IslandFixtures.named("tiles-8", .en)).snapshot.tiles, rows = try await buttons("tiles-8")
        #expect(list.count == 8)
        for tile in list {
            #expect(rows.first { $0.key.hasPrefix(tile.title) }?.value == [.openTile(tile.id)], "\(tile.title)")
            #expect(rows.first { $0.key.hasPrefix("Dismiss: \(tile.title)") }?.value == (tile.dismissible ? [.dismissTile(tile.id)] : nil), "\(tile.title)")
        }
    }
}
