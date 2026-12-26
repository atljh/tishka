import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// What one node of an app's accessibility tree says about itself. The Mac side reads it in one
/// round trip; the rules below never touch the system, so they are tested on made-up trees.
public struct AccessibilityInfo<Node> {
    public var role: String?
    public var subrole: String?
    public var title: String?
    public var description: String?
    public var placeholder: String?
    /// A text value as it is; a checkbox's, switch's, radio button's or slider's number as text.
    public var value: String?
    /// In pt.
    public var frame: CGRect?
    /// Of the address it leads to.
    public var scheme: String?
    public var children: [Node]
    public init(role: String? = nil, subrole: String? = nil, title: String? = nil, description: String? = nil,
                placeholder: String? = nil, value: String? = nil, frame: CGRect? = nil, scheme: String? = nil, children: [Node] = []) {
        self.role = role; self.subrole = subrole; self.title = title; self.description = description
        self.placeholder = placeholder; self.value = value; self.frame = frame; self.scheme = scheme; self.children = children
    }
}

public enum AccessibilityWalk {
    public struct Window<Node> {
        public var root: Node
        public var title: String
        public var frame: CGRect?
        public var minimized: Bool
        /// It is the app's menu bar.
        public var menuBar: Bool
        public init(root: Node, title: String, frame: CGRect?, minimized: Bool = false, menuBar: Bool = false) {
            self.root = root; self.title = title; self.frame = frame; self.minimized = minimized; self.menuBar = menuBar
        }
    }

    public static let windowLimit = 4
    static let nodeLimit = 4000
    /// Elements and, of those, text labels: the front window gets more room than the others.
    static func caps(front: Bool) -> (elements: Int, labels: Int) { front ? (150, 150) : (60, 40) }
    static let textLimit = 60
    public static let actionable: Set<String> = [
        "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXComboBox", "AXTextField", "AXTextArea",
        "AXLink", "AXMenuItem", "AXMenuBarItem", "AXSlider", "AXIncrementor", "AXDisclosureTriangle", "AXTab", "AXSwitch", file,
    ]
    /// His own word for a file among the icons of the Finder. To Accessibility it is a picture, told from others by its address.
    static let file = "AXFile"
    /// And one for a page in the sidebar of System Settings, which is a button there since macOS 27.
    public static let page = "AXSettingsPage"
    static let secureField = "AXSecureTextField"

    /// These hide whatever of their contents lies outside of them, and it says where it is all the same.
    private static let hiding: Set<String> = ["AXScrollArea", "AXWebArea"]
    /// These reach out of what they hang from.
    private static let reaching: Set<String> = ["AXMenu", "AXPopover", "AXSheet"]

    /// The list the model works from: the controls and labels of an app's windows that are visible
    /// on the main display. `nodes[n - 1]` is element #n, and `sights[n - 1]` the part of the display it can be seen in.
    /// - Parameters:
    ///   - windows: the app's windows in its own order, the focused one first; before them its menu bar, if that is wanted.
    ///   - display: the main display, in pt.
    ///   - inSight: without what is scrolled out of sight. He can press that all the same, but nobody can be shown it.
    ///   - name: only what is called that, up to the first window where a control is. The menu bar comes last then, and the
    ///     items of its closed menus count, with no place at all. But "Delete" is a key before it is an item of a menu.
    public static func list<Node: Equatable>(windows: [Window<Node>], app: String, display: CGRect, inSight: Bool = false, called name: SpokenName? = nil,
                                             read: (Node) -> AccessibilityInfo<Node>) -> (screen: HandsScreen, nodes: [Node], sights: [CGRect]) {
        var screen = HandsScreen()
        var nodes: [Node] = [], sights: [CGRect] = []
        let open = windows.filter { !$0.minimized && ($0.frame?.width ?? 0) > 40 && !($0.menuBar && name?.combo != nil) }
        // The menu bar of a full-screen app is out of sight, and can be asked all the same.
        let shown = open.filter { $0.frame.flatMap { visible($0, on: display) } != nil || $0.menuBar && name != nil }
        screen.unseen = open.count { !$0.menuBar } - shown.count { !$0.menuBar }
        let bars = shown.prefix { $0.menuBar }.count
        // Some apps count a sheet among their windows, and it hangs from its window as well: it is listed where it is met first.
        var met: [Node] = []
        let menus = shown.dropFirst(bars + windowLimit).filter(\.menuBar)   // last, behind however many windows
        for (index, window) in (shown.prefix(bars + windowLimit) + menus).enumerated() where !met.contains(window.root) {
            if name != nil, screen.elements.contains(where: { $0.role != "AXStaticText" }) { break }
            let cap = caps(front: index <= bars)
            screen.windows.append(HandsWindow(app: app, title: tidy(window.title) ?? "", front: index == bars, menuBar: window.menuBar))
            var count = 0, labels = 0, visited = 0, last = 0   // `last`: which of them was listed last
            let whole = window.frame.flatMap { inSight && !window.menuBar ? visible($0, on: display) : nil } ?? display
            var stack = [(node: window.root, sight: whole)]
            while let (node, sight) = stack.popLast(), count < cap.elements, visited < nodeLimit {
                visited += 1
                if shown.contains(where: { $0.root == node }) {
                    if met.contains(node) { continue }
                    met.append(node)
                }
                let info = read(node)
                // A password field is not listed, and neither is anything inside it. A table's columns hold what its rows have shown.
                if info.subrole == secureField || info.role == "AXColumn" { continue }
                // A menu that is closed has all its items, and no size.
                let closed = name != nil && window.menuBar
                if info.role == "AXMenu", let size = info.frame?.size, size.width < 4 || size.height < 4, !closed { continue }
                let place = info.frame.flatMap { visible($0, on: sight) }.flatMap { $0.width >= 4 && $0.height >= 4 ? $0 : nil }
                if let role = role(info), let frame = place ?? (closed ? .zero : nil) {
                    let title = tidy(ownName(info))
                    // What a field named like a password or a code holds stays out too, a revealed password included.
                    let target = HandsTarget(role: role, name: ownName(info))
                    let value = RiskRules.mayBeSecret(target) ? nil : RiskRules.isText(target) ? lines(info.value, long: role == "AXTextArea") : tidy(info.value)
                    // A link's own text, said again by the label inside it.
                    let echo = value != nil && value == screen.elements.last?.name
                    let label = role == "AXStaticText" && value != nil && !echo && labels < cap.labels
                    // A menu's dividers, and what an item turns into while ⌥ is held: it lies where the item does ("Restart"
                    // without a question, under "Restart…").
                    // In a menu that is closed nothing lies anywhere: there it comes right after the item, and only its dots are missing.
                    let unseen = role == "AXMenuItem" && (title == nil || screen.elements.last.map {
                        $0.role == role && $0.frame == frame && (place != nil || last == visited - 1 && $0.name != title)
                    } == true)
                    if actionable.contains(role) && !unseen || label {
                        let element = HandsElement(id: nodes.count + 1, window: screen.windows.count - 1, role: role, subrole: tidy(info.subrole),
                                                   name: title, value: value == title ? nil : value, frame: frame)
                        // What is called the same inside of it is a part of it: the label of a link, the button in a tab.
                        let part = place != nil && screen.elements.last.map { $0.window == element.window && $0.frame.contains(element.center) } == true
                        if name.map({ $0.distance(to: element.caption, field: element.isField) != nil && !part }) != false {
                            if role == "AXStaticText" { labels += 1 }
                            count += 1
                            last = visited
                            nodes.append(node)
                            sights.append(sight)
                            screen.elements.append(element)
                        }
                    }
                }
                var within = sight
                if inSight, let role = info.role {
                    if reaching.contains(role) { within = display } else if hiding.contains(role), let frame = info.frame { within = visible(frame, on: sight) ?? .zero }
                }
                stack += info.children.reversed().map { ($0, within) }   // popped in document order
            }
        }
        return (screen, nodes, sights)
    }

    /// The part of a frame that is on the display, nil when there is none. An app can report any numbers at all, and
    /// `CGRect.intersection` is not for them: outside the Mac it stops the program on one that is no number.
    public static func visible(_ frame: CGRect, on display: CGRect) -> CGRect? {
        // `min` keeps its first number where that is none at all, and nothing is smaller than that.
        let left = max(frame.origin.x, display.minX), right = min(frame.origin.x + frame.size.width, display.maxX)
        let top = max(frame.origin.y, display.minY), bottom = min(frame.origin.y + frame.size.height, display.maxY)
        return right > left && bottom > top ? CGRect(x: left, y: top, width: right - left, height: bottom - top) : nil
    }

    /// What an action lands on, from the element under the pointer or the one with the keyboard. A
    /// click usually hits the label inside a button, so the control that owns it is looked for one
    /// and two levels up.
    /// - Parameter app: whose it is. In a password manager, and where nobody knows (nil), only the kind of control is read.
    public static func target<Node>(hit: Node, in app: HandsApp?, parent: (Node) -> Node?,
                                    read: (Node) -> AccessibilityInfo<Node>) -> HandsTarget {
        var target = HandsTarget(app: app?.name, appID: app?.bundleID)
        let secretive = app.map(NeverRead.matches) ?? true
        var value: String?
        var node: Node? = hit
        for _ in 0..<3 {
            guard let current = node else { break }
            let info = read(current)
            let role = role(info)
            let control = role.map(actionable.contains) ?? false
            if target.role == nil || control {
                target.role = role ?? target.role
                target.subrole = tidy(info.subrole) ?? target.subrole
                value = info.value
                // The name is the control's own, or failing that the label that was hit. Never what a
                // field holds: it goes into questions, and into the quick check's prompt.
                // In full: what it is judged by, and what a question quotes, may stand at its very end.
                if !secretive { target.name = ownName(info) ?? (role == "AXStaticText" ? line(info.value) : nil) ?? target.name }
                if role == "AXLink" { target.scheme = info.scheme?.lowercased() }
                if control { break }
            } else if !secretive, role == "AXRow", let whole = ownName(info) {
                target.name = whole   // "setup.command Completed" says more than the "Completed" that was hit
            }
            node = parent(current)
        }
        // In Finder and the file panels a file is a field without a title, and what stands in it is the file's name.
        if !secretive, target.name == nil, target.role == "AXTextField", target.subrole != secureField, RiskRules.place(target) == .lists { target.name = line(value) }
        // What stands in a field, as it is: empty is an answer too. Never a secret, and never a terminal's whole screen.
        if !secretive, RiskRules.isText(target), !RiskRules.isSecret(target), RiskRules.place(target) == nil { target.value = value }
        return target
    }

    private static func role<Node>(_ info: AccessibilityInfo<Node>) -> String? {
        info.role == "AXImage" && info.scheme == "file" && line(info.title) != nil ? file : tidy(info.role)
    }

    static func ownName<Node>(_ info: AccessibilityInfo<Node>) -> String? {
        line(info.title) ?? line(info.description) ?? line(info.placeholder)
    }

    /// What somebody who sees it can call it, as in `HandsElement`.
    public static func caption<Node>(_ info: AccessibilityInfo<Node>) -> String? {
        ownName(info) ?? (info.role == "AXStaticText" || info.role == "AXPopUpButton" ? line(info.value) : nil)
    }

    /// Text read from an app: one line, nil when empty.
    private static func line(_ text: String?) -> String? {
        guard let line = text?.oneLine, !line.isEmpty else { return nil }
        return line
    }

    /// The same for the list the model reads: at most 60 characters.
    static func tidy(_ text: String?) -> String? { line(text).map { String($0.prefix(textLimit)) } }

    /// And of what stands in a field, with its lines, the empty ones too: they decide how the next line gets into a list.
    /// - Parameter long: a text rather than an entry. Of that he sees both ends, and it can be a book.
    private static func lines(_ text: String?, long: Bool) -> String? {
        func tidy(_ part: Substring) -> String {
            part.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { String($0).oneLine }.joined(separator: "\n")
        }
        let end = 200
        guard let text, line(String(text.prefix(1000))) != nil else { return nil }
        if long, text.dropFirst(2 * end).first != nil { return tidy(text.prefix(end)) + " … " + tidy(text.suffix(end)) }
        return String(tidy(text.prefix(1000)).prefix(long ? 2 * end : textLimit))
    }
}

/// Apps whose windows are never read and never described: password managers and the keychain.
public enum NeverRead {
    public static func matches(_ app: HandsApp) -> Bool { matches(name: app.name, bundleID: app.bundleID) }

    /// By bundle id where there is one (names get translated), and by whole words of the name.
    public static func matches(name: String?, bundleID: String?) -> Bool {
        let id = (bundleID ?? "").lowercased()
        if ids.contains(where: id.contains) { return true }
        return names.matches(RiskWords.fold(name ?? ""))
    }

    private static let ids = [
        "password", "keychain", "agilebits", "bitwarden", "lastpass", "dashlane", "enpass", "keepass", "keepersecurity",
        "callpod", "nordpass", "roboform", "macpass", "strongbox", "protonpass", "proton.pass", "secrets",
    ]
    private static let names = HandsPattern(
        #"\b(passwords?|keychain|1password|bitwarden|lastpass|dashlane|keeper|enpass|keepass\w*|nordpass|roboform|macpass|strongbox"#
            + #"|proton pass|пароли|связка ключей)\b"#)
}
