import AppKit
import Testing
import TishkaCore
@testable import TishkaKit

/// The model becomes an `NSMenu` here. Nothing is ever shown: the menus are built and read.
@MainActor @Suite struct MenuRendererTests {
    private func render(_ items: [MenuItem], into menu: NSMenu = NSMenu(),
                        perform: @escaping @MainActor (MenuAction) -> Void = { _ in }) -> NSMenu {
        MenuRenderer(perform: perform).fill(menu, with: items)
        return menu
    }

    @Test func aRowBecomesAMenuItemWithItsTickItsKeysAndItsSecondLine() {
        let menu = render([MenuItem("Tishka is listening", sublabel: "hands-free", checked: true, hotKey: .handsFree, action: .toggleHandsFree)])
        #expect(menu.items.count == 1)
        let row = menu.items.first
        #expect(row?.title == "Tishka is listening")
        #expect(row?.state == .on)
        #expect(row?.isEnabled == true)
        #expect(row?.keyEquivalent == " ")
        #expect(row?.keyEquivalentModifierMask == [.shift, .command])
        if #available(macOS 14.4, *) {
            #expect(row?.subtitle == "hands-free")
        } else {
            #expect(row?.toolTip == "hands-free")
        }
    }

    @Test func separatorsSubmenusAndDisabledRowsKeepTheirShape() {
        let menu = render([
            MenuItem("Mute my mic", sublabel: "This mic can't be muted", enabled: false),
            .separator,
            MenuItem("Brain", children: [
                MenuItem("Claude", checked: true, action: .setting(.provider("claude"))),
                .separator,
                MenuItem("Add an API key…", action: .openKeys),
            ]),
        ])
        #expect(menu.items.map(\.isSeparatorItem) == [false, true, false])
        #expect(menu.items.first?.isEnabled == false)
        #expect(menu.items.first?.state == .off)
        #expect(menu.autoenablesItems == false)   // or AppKit would switch the disabled row back on

        let brain = menu.items.last
        #expect(brain?.submenu?.items.map(\.title) == ["Claude", "", "Add an API key…"])
        #expect(brain?.submenu?.items.map(\.isSeparatorItem) == [false, true, false])
        #expect(brain?.submenu?.items.first?.state == .on)
        #expect(brain?.submenu?.autoenablesItems == false)
    }

    /// Fills a menu and clicks in it while the renderer is alive: rows do not keep their target, as in all of AppKit.
    private func clicking(_ items: [MenuItem], _ clicks: (NSMenu) -> Void) -> [MenuAction] {
        _ = NSApplication.shared   // AppKit sends a row's action through the application object; nothing appears on screen
        var chosen: [MenuAction] = []
        let renderer = MenuRenderer { chosen.append($0) }
        let menu = NSMenu()
        renderer.fill(menu, with: items)
        withExtendedLifetime(renderer) { clicks(menu) }
        return chosen
    }

    @Test func choosingARowReportsItsAction() {
        let chosen = clicking([
            MenuItem("Mute my mic", action: .toggleMic),
            MenuItem("What can Tishka do?", children: [MenuItem("“Lock the screen”", action: .ask("Lock the screen"))]),
        ]) { menu in
            menu.performActionForItem(at: 0)
            menu.performActionForItem(at: 1)   // the row that only opens a submenu
            menu.items.last?.submenu?.performActionForItem(at: 0)
        }
        #expect(chosen == [.toggleMic, .ask("Lock the screen")])
    }

    @Test func aRowWithoutAnActionCannotBeChosen() {
        let items = [MenuItem("Microphone", checked: true, enabled: false), MenuItem("Dance", action: .dance)]
        #expect(clicking(items) { $0.performActionForItem(at: 0) } == [])
        #expect(clicking(items) { $0.performActionForItem(at: 1) } == [.dance])   // and the test can tell a click from no click
        #expect(render(items).items.first?.action == nil)
    }

    @Test func fillingAgainReplacesTheRowsInsteadOfAddingToThem() {
        let menu = NSMenu()
        _ = render([MenuItem("one", action: .dance), MenuItem("two", action: .dance), MenuItem("three", action: .dance)], into: menu)
        _ = render([MenuItem("only", action: .quit)], into: menu)
        #expect(menu.items.map(\.title) == ["only"])
    }

    @Test func theWholeMenuRendersRowForRow() {
        var busy = MenuState()
        busy.hooks = .connected
        busy.handsFree = true
        busy.track = .init(player: "Music", name: "Midnight City", artist: "M83", playing: true)
        busy.displayCount = 2
        busy.permissions = [.microphone: .granted, .screen: .unavailable]
        for state in [MenuState(), busy] {
            let model = buildMenu(state)
            expect(render(model), matches: model)
        }
    }

    private func expect(_ menu: NSMenu, matches model: [MenuItem]) {
        #expect(menu.items.count == model.count)
        for (row, item) in zip(menu.items, model) {
            #expect(row.isSeparatorItem == item.isSeparator)
            guard !item.isSeparator else { continue }
            #expect(row.title == item.label)
            #expect(row.isEnabled == item.enabled)
            #expect((row.state == .on) == item.checked)
            #expect(row.keyEquivalent.isEmpty == (item.hotKey == nil))
            #expect((row.submenu != nil) == !item.children.isEmpty)
            if let submenu = row.submenu {
                expect(submenu, matches: item.children)
            } else {
                #expect((row.action != nil) == (item.action != nil))   // AppKit gives a submenu row an action of its own
                #expect((row.representedObject as? MenuAction) == item.action)
            }
        }
    }
}
