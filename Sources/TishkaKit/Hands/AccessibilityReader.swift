import AppKit
import ApplicationServices
import TishkaCore

/// Other apps, read through Accessibility. Every call waits for the app to answer (a second at
/// most, by the timeout set here), so all of it runs on a queue of its own and never on the main
/// thread. What is listed and what is left out is decided by `AccessibilityWalk`; this only fetches.
final class AccessibilityReader: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.tishka.hands.accessibility", qos: .userInitiated)
    /// Element #n of the last list is `nodes[n - 1]`. Touched on `queue` only, like the others below.
    private var nodes: [AXUIElement] = []
    /// The part of the display it can be seen in, and where it was there when he last knew.
    private var sights: [CGRect] = [], places: [CGRect] = []
    /// What had the keyboard when he began to type, and what that said of itself.
    private var writing: (element: AXUIElement, target: HandsTarget)?
    /// The apps whose tree he asked for. Electron builds it only then, and works differently for as long as somebody asks.
    private var woken: Set<pid_t> = []
    private static let wake = "AXManualAccessibility"

    private static let timeout: Float = 1
    private static let attributes = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute,
                                     kAXValueAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute, kAXURLAttribute] as CFArray
    private static let windowAttributes = [kAXTitleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXMinimizedAttribute] as CFArray
    /// Controls whose value is a state worth showing: on or off, how far along.
    private static let stateful: Set<String> = ["AXCheckBox", "AXSwitch", "AXRadioButton", "AXSlider"]

    /// The windows of `app` and what is in them, as the model will read it.
    /// - Parameters:
    ///   - toShow: its menu bar too, and only what is really to be seen.
    ///   - display: the main display, in pt.
    func elements(of app: HandsApp, toShow: Bool, display: CGRect) async -> HandsScreen {
        await onQueue {
            let element = Self.app(app.pid)
            var list: CFTypeRef?
            let answer = AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &list)
            if answer == .cannotComplete {   // given up on at once: each further question would take a second
                (self.nodes, self.sights, self.places) = ([], [], [])
                var screen = HandsScreen()
                screen.silent = true
                return screen
            }
            if Self.copy(element, Self.wake) as? Bool != true, AXUIElementSetAttributeValue(element, Self.wake as CFString, kCFBooleanTrue) == .success {
                self.woken.insert(app.pid)
            }
            var windows = list as? [AXUIElement] ?? []
            if let front = Self.element(Self.copy(element, kAXFocusedWindowAttribute) ?? Self.copy(element, kAXMainWindowAttribute)) {
                windows.removeAll { CFEqual($0, front) }
                windows.insert(front, at: 0)
            }
            // An app that stopped answering is given up on at its first silence, not once per element.
            var silent = false
            var described = windows.map { window -> AccessibilityWalk.Window<AXUIElement> in
                let values = Self.values(window, Self.windowAttributes, silent: &silent)
                return AccessibilityWalk.Window(root: window, title: values[0] as? String ?? "", frame: Self.frame(values[1], values[2]),
                                                minimized: values[3] as? Bool ?? false)
            }
            if toShow, let bar = Self.element(Self.copy(element, kAXMenuBarAttribute)) {
                let values = Self.values(bar, Self.windowAttributes, silent: &silent)
                described.insert(AccessibilityWalk.Window(root: bar, title: "", frame: Self.frame(values[1], values[2]), menuBar: true), at: 0)
            }
            var (screen, nodes, sights) = AccessibilityWalk.list(windows: described, app: app.name, display: display, inSight: toShow) { node in
                silent ? AccessibilityInfo() : Self.read(node, silent: &silent)
            }
            screen.windowless = answer == .success && windows.isEmpty
            (self.nodes, self.sights, self.places) = (nodes, sights, screen.elements.map(\.frame))
            return screen
        }
    }

    /// The tree goes back to sleep where he woke it.
    func rest() {
        queue.async {
            for pid in self.woken { AXUIElementSetAttributeValue(Self.app(pid), Self.wake as CFString, kCFBooleanFalse) }
            self.woken = []
        }
    }

    /// What is at `point` (pt), or with nil what has the keyboard.
    /// - Parameter owner: the app whose window is there, or the one the keys go to. It is all that is known of a place that
    ///   does not answer.
    func inspect(at point: CGPoint?, owner: HandsApp?) async -> HandsTarget? {
        await onQueue {
            func look() -> AXUIElement? {
                guard let point else { return Self.focused() }
                var hit: AXUIElement?
                AXUIElementCopyElementAtPosition(Self.system(), Float(point.x), Float(point.y), &hit)
                // The drop sits where he last acted and lets clicks through; look at what is under it.
                if let own = hit, Self.pid(own) == getpid() {
                    hit = nil
                    if let owner { AXUIElementCopyElementAtPosition(Self.app(owner.pid), Float(point.x), Float(point.y), &hit) }
                }
                return hit
            }
            guard let hit = look() else { return owner.map { HandsTarget(app: $0.name, appID: $0.bundleID) } }
            var target = Self.described(hit)
            // Where an app makes its elements anew for every look, another one means nothing.
            if look().map({ CFEqual($0, hit) }) == true { target.element = Int(bitPattern: CFHash(hit)) }
            return target
        }
    }

    /// Element #n of the last list as it is now; nil when it is gone.
    func inspect(_ id: Int) async -> HandsTarget? {
        await onQueue {
            guard self.nodes.indices.contains(id - 1) else { return nil }
            let target = Self.described(self.nodes[id - 1])
            return target.role == nil ? nil : target
        }
    }

    /// Where element #n of the last list is now, as far as it is to be seen; nil when it is gone.
    func frame(of id: Int) async -> CGRect? {
        await onQueue {
            guard self.nodes.indices.contains(id - 1) else { return nil }
            var silent = false
            let values = Self.values(self.nodes[id - 1], Self.windowAttributes, silent: &silent)
            if silent { return self.places[id - 1] }   // an app that is busy for a moment has moved nothing
            guard let now = Self.frame(values[1], values[2]).flatMap({ AccessibilityWalk.visible($0, on: self.sights[id - 1]) }) else { return nil }
            self.places[id - 1] = now
            return now
        }
    }

    func hasKeyboard(_ id: Int) async -> Bool {
        await onQueue { self.nodes.indices.contains(id - 1) && Self.focused().map { CFEqual($0, self.nodes[id - 1]) } ?? false }
    }

    /// Remembers what has the keyboard now, for `stillWriting`.
    /// - Returns: whether it is a text, as far as the app says.
    func startWriting() async -> Bool {
        await onQueue {
            self.writing = Self.focused().map { ($0, Self.field($0)) }
            return self.writing?.target.isText == true
        }
    }

    /// Whether that still has the keyboard, or something that says the same of itself: a page may have made its field anew.
    func stillWriting() async -> Bool {
        await onQueue {
            guard let writing = self.writing else { return true }
            guard let now = Self.focused() else {
                self.writing = nil   // it does not say, and asking an app that hangs takes a second each time
                return true
            }
            return CFEqual(now, writing.element) || Self.field(now) == writing.target
        }
    }

    private static func field(_ element: AXUIElement) -> HandsTarget {
        var field = described(element)
        field.value = nil
        return field
    }

    /// The default button of the window, or the sheet, that has the keyboard.
    /// - Parameter front: the app to ask for its window when nothing in it says that it has the keyboard.
    func defaultButton(front: HandsApp?) async -> HandsTarget? {
        await onQueue {
            // A dialog whose buttons take no focus has the keyboard itself.
            let window = Self.focused().map { Self.element(Self.copy($0, kAXTopLevelUIElementAttribute)) ?? $0 }
                ?? front.flatMap { Self.element(Self.copy(Self.app($0.pid), kAXFocusedWindowAttribute)) }
            return window.flatMap { Self.element(Self.copy($0, kAXDefaultButtonAttribute)) }.map(Self.described)
        }
    }

    private static func described(_ hit: AXUIElement) -> HandsTarget {
        var silent = false
        return AccessibilityWalk.target(hit: hit, in: NSRunningApplication(processIdentifier: pid(hit)).map(HandsApp.init),
                                        parent: { element(copy($0, kAXParentAttribute)) }, read: { read($0, silent: &silent) })
    }

    /// The accessibility "press" on element #n. The pointer stays where it is.
    func press(_ id: Int) async throws {
        try await act(id, "that element can't be pressed") { AXUIElementPerformAction($0, kAXPressAction as CFString) }
    }

    /// Gives element #n the keyboard. Nothing else is ever written to an app: text goes in by typing.
    func focus(_ id: Int) async throws {
        try await act(id, "that element can't take focus") { AXUIElementSetAttributeValue($0, kAXFocusedAttribute as CFString, kCFBooleanTrue) }
    }

    private func act(_ id: Int, _ failure: String, _ action: @escaping @Sendable (AXUIElement) -> AXError) async throws {
        let error: String? = await onQueue {
            guard self.nodes.indices.contains(id - 1) else { return "no element #\(id) on screen now" }
            return action(self.nodes[id - 1]) == .success ? nil : failure
        }
        if let error { throw HandsError(error) }
    }

    private func onQueue<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    // MARK: - One round trip per element

    private static func read(_ element: AXUIElement, silent: inout Bool) -> AccessibilityInfo<AXUIElement> {
        let values = values(element, attributes, silent: &silent)
        var role = values[0] as? String, value = values[5] as? String
        // A page that is written in as a whole, such as the letter in Mail, is a text of several lines. One that is read is none.
        var writable = DarwinBoolean(false)
        if role == "AXWebArea", AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &writable) == .success, writable.boolValue { role = "AXTextArea" }
        if value == nil, let number = values[5] as? NSNumber, stateful.contains(role ?? "") { value = number.stringValue }
        return AccessibilityInfo(role: role, subrole: values[1] as? String, title: values[2] as? String, description: values[3] as? String,
                                 placeholder: values[4] as? String, value: value, frame: frame(values[6], values[7]),
                                 scheme: (values[9] as? URL)?.scheme, children: values[8] as? [AXUIElement] ?? [])
    }

    /// Several attributes at once; one that is missing comes back as something that is no string and no number.
    private static func values(_ element: AXUIElement, _ names: CFArray, silent: inout Bool) -> [Any] {
        var result: CFArray?
        let count = CFArrayGetCount(names), error = AXUIElementCopyMultipleAttributeValues(element, names, [], &result)
        if error == .cannotComplete { silent = true }
        guard error == .success, let values = result as? [Any], values.count == count else { return Array(repeating: NSNull(), count: count) }
        return values
    }

    private static func app(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        return app
    }

    private static func system() -> AXUIElement {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, timeout)
        return system
    }

    /// What has the keyboard, in whichever app.
    private static func focused() -> AXUIElement? { element(copy(system(), kAXFocusedUIElementAttribute)) }

    private static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    private static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)   // checked on the line above; a conditional cast to a CF type always succeeds
    }

    private static func pid(_ element: AXUIElement) -> pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        return pid
    }

    /// In pt, origin at the top left of the main display.
    private static func frame(_ position: Any, _ size: Any) -> CGRect? {
        var origin = CGPoint.zero, extent = CGSize.zero
        guard let position = axValue(position, .cgPoint), let size = axValue(size, .cgSize),
              AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(size, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    private static func axValue(_ value: Any, _ type: AXValueType) -> AXValue? {
        let ref = value as CFTypeRef
        guard CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        let value = ref as! AXValue   // checked on the line above
        return AXValueGetType(value) == type ? value : nil
    }
}
