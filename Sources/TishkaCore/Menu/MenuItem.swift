import Foundation

/// One row of the menu, as plain data. A platform shell turns a list of these into its native
/// menu; a test reads them as they are.
public struct MenuItem: Sendable, Equatable {
    public var label: String
    /// A second, quieter line under the label.
    public var sublabel: String?
    /// A tick, or the chosen one of a group.
    public var checked: Bool
    /// The keys shown beside the row.
    public var hotKey: HotKey?
    /// A submenu. A row with children has no action of its own.
    public var children: [MenuItem]
    /// What a click means. nil on a row without children: the row only informs.
    public var action: MenuAction?
    public var enabled: Bool
    public var isSeparator: Bool

    public init(_ label: String, sublabel: String? = nil, checked: Bool = false, hotKey: HotKey? = nil,
                action: MenuAction? = nil, enabled: Bool = true, children: [MenuItem] = []) {
        self.label = label; self.sublabel = sublabel; self.checked = checked; self.hotKey = hotKey
        self.children = children; self.action = action; self.enabled = enabled; self.isSeparator = false
    }

    public static let separator: MenuItem = {
        var line = MenuItem("", enabled: false)
        line.isSeparator = true
        return line
    }()
}
