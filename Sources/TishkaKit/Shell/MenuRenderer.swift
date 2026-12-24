import AppKit
import TishkaCore

/// Turns the menu model into an `NSMenu` and carries a click back as a `MenuAction`.
/// It decides nothing: the model already did. Rows do not keep their target alive, so whoever
/// fills a menu keeps the renderer for as long as the menu can be clicked.
@MainActor final class MenuRenderer: NSObject {
    private let perform: @MainActor (MenuAction) -> Void

    init(perform: @escaping @MainActor (MenuAction) -> Void) { self.perform = perform }

    /// Replaces everything in `menu` with these rows.
    func fill(_ menu: NSMenu, with items: [MenuItem]) {
        menu.removeAllItems()
        // The model says which rows can be clicked. Left to itself AppKit would decide by whether a row has a target.
        menu.autoenablesItems = false
        for item in items { menu.addItem(row(item)) }
    }

    private func row(_ item: MenuItem) -> NSMenuItem {
        if item.isSeparator { return .separator() }
        let row = NSMenuItem(title: item.label, action: nil, keyEquivalent: item.hotKey?.menuKey ?? "")
        row.keyEquivalentModifierMask = item.hotKey?.menuModifiers ?? []
        row.state = item.checked ? .on : .off
        row.isEnabled = item.enabled
        if let line = item.sublabel {
            if #available(macOS 14.4, *) { row.subtitle = line } else { row.toolTip = line }
        }
        if !item.children.isEmpty {
            let submenu = NSMenu(title: item.label)
            fill(submenu, with: item.children)
            row.submenu = submenu
        } else if let action = item.action {
            row.target = self
            row.action = #selector(chosen(_:))
            row.representedObject = action
        }
        return row
    }

    @objc private func chosen(_ row: NSMenuItem) {
        if let action = row.representedObject as? MenuAction { perform(action) }
    }
}
