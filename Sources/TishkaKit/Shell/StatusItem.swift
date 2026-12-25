import AppKit
import TishkaCore

/// The menu bar icon and its menu. The same menu pops up at the pointer for a right click on the island,
/// which is the way in when a full menu bar has pushed the icon behind the notch.
@MainActor public final class StatusItem: NSObject, NSMenuDelegate {
    private let state: @MainActor () -> MenuState
    private let renderer: MenuRenderer
    private let menu = NSMenu()
    private var item: NSStatusItem?

    /// Puts the icon in the menu bar.
    /// - Parameters:
    ///   - state: asked each time the menu is about to open, so every row is true at that moment. It must not wait for anything.
    ///   - perform: what a click on a row means.
    public convenience init(state: @escaping @MainActor () -> MenuState, perform: @escaping @MainActor (MenuAction) -> Void) {
        self.init(state: state, perform: perform, inMenuBar: true)
    }

    /// `inMenuBar: false` builds the menu without an icon, for tests: they must put nothing on screen.
    init(state: @escaping @MainActor () -> MenuState, perform: @escaping @MainActor (MenuAction) -> Void, inMenuBar: Bool) {
        self.state = state
        renderer = MenuRenderer(perform: perform)
        super.init()
        menu.delegate = self
        guard inMenuBar else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = StatusIcon.image
        // His name as the system writes it, not a translated word: this is set once, and the language can change while he runs.
        item.button?.toolTip = AppInfo.name
        item.menu = menu   // left and right click both open it
        self.item = item
    }

    /// Shows the menu beside the pointer, not under it: letting go of the button would choose the first row. Returns when it
    /// has closed.
    public func popUp() {
        let pointer = NSEvent.mouseLocation
        menu.popUp(positioning: nil, at: CGPoint(x: pointer.x + 8, y: pointer.y - 8), in: nil)
    }

    /// AppKit's call, just before the menu shows. Not for anyone else.
    public func menuNeedsUpdate(_ menu: NSMenu) {
        renderer.fill(menu, with: buildMenu(state()))
    }
}
