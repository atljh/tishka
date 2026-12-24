import AppKit
import ApplicationServices
import TishkaCore

/// Other apps, read through Accessibility. Every call waits for the app to answer (a second at
/// most, by the timeout set here), so all of it runs on a queue of its own and never on the main
/// thread. What is listed and what is left out is decided by `AccessibilityWalk`; this only fetches.
final class AccessibilityReader: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.tishka.hands.accessibility", qos: .userInitiated)
    /// Element #n of the last list is `nodes[n - 1]`. Touched on `queue` only.
    private var nodes: [AXUIElement] = []

    private static let timeout: Float = 1
    private static let attributes = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute,
                                     kAXValueAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute] as CFArray
    private static let windowAttributes = [kAXTitleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXMinimizedAttribute] as CFArray
    /// Controls whose value is a state worth showing: on or off, how far along.
    private static let stateful: Set<String> = ["AXCheckBox", "AXSwitch", "AXRadioButton", "AXSlider"]

    /// The windows of `app` and what is in them, as the model will read it.
    /// - Parameter display: the main display, in pt.
    func elements(of app: HandsApp, display: CGRect) async -> HandsScreen {
        await onQueue {
            let element = AXUIElementCreateApplication(app.pid)
            AXUIElementSetMessagingTimeout(element, Self.timeout)
            // Electron apps build their tree only for someone who asks.
            AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            var windows = Self.copy(element, kAXWindowsAttribute) as? [AXUIElement] ?? []
            if let front = Self.element(Self.copy(element, kAXFocusedWindowAttribute) ?? Self.copy(element, kAXMainWindowAttribute)) {
                windows.removeAll { CFEqual($0, front) }
                windows.insert(front, at: 0)
            }
            let described = windows.map { window -> AccessibilityWalk.Window<AXUIElement> in
                let values = Self.values(window, Self.windowAttributes)
                return AccessibilityWalk.Window(root: window, title: values[0] as? String ?? "", frame: Self.frame(values[1], values[2]),
                                                minimized: values[3] as? Bool ?? false)
            }
            // An app that stopped answering is given up on at its first silence, not once per element.
            var silent = false
            let (screen, nodes) = AccessibilityWalk.list(windows: described, app: app.name, display: display) { node in
                silent ? AccessibilityInfo() : Self.read(node, silent: &silent)
            }
            self.nodes = nodes
            return screen
        }
    }

    /// What is at `point` (pt), or with nil what has the keyboard.
    /// - Parameters:
    ///   - front: the app the keys go to, as far as the system says.
    ///   - under: the app to look in when the point is covered by one of Tishka's own click-through windows.
    func inspect(at point: CGPoint?, front: HandsApp?, under: HandsApp?) async -> HandsTarget? {
        await onQueue {
            let system = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(system, Self.timeout)
            var hit: AXUIElement?
            if let point {
                AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit)
                // The drop sits where he last acted and lets clicks through; look at what is under it.
                if let own = hit, Self.pid(own) == getpid() {
                    hit = nil
                    if let under { AXUIElementCopyElementAtPosition(AXUIElementCreateApplication(under.pid), Float(point.x), Float(point.y), &hit) }
                }
            } else {
                hit = Self.element(Self.copy(system, kAXFocusedUIElementAttribute))
            }
            guard let hit else { return point == nil ? front.map { HandsTarget(app: $0.name, appID: $0.bundleID) } : nil }
            return Self.described(hit, front: front)
        }
    }

    /// Element #n of the last list as it is now; nil when it is gone.
    func inspect(_ id: Int) async -> HandsTarget? {
        await onQueue {
            guard self.nodes.indices.contains(id - 1) else { return nil }
            let target = Self.described(self.nodes[id - 1], front: nil)
            return target.role == nil ? nil : target
        }
    }

    private static func described(_ hit: AXUIElement, front: HandsApp?) -> HandsTarget {
        let owner = NSRunningApplication(processIdentifier: pid(hit))
        let secretive = owner == nil || NeverRead.matches(name: owner?.localizedName, bundleID: owner?.bundleIdentifier)
        var silent = false
        var target = AccessibilityWalk.target(hit: hit, secretive: secretive, parent: { element(copy($0, kAXParentAttribute)) },
                                              read: { read($0, silent: &silent) })
        target.app = owner?.localizedName ?? front?.name
        target.appID = owner?.bundleIdentifier ?? front?.bundleID
        return target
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
        var result: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(element, attributes, [], &result)
        if error == .cannotComplete { silent = true }
        guard error == .success, let values = result as? [Any], values.count == 9 else { return AccessibilityInfo() }
        let role = values[0] as? String
        var value = values[5] as? String
        if value == nil, let number = values[5] as? NSNumber, stateful.contains(role ?? "") { value = number.stringValue }
        return AccessibilityInfo(role: role, subrole: values[1] as? String, title: values[2] as? String, description: values[3] as? String,
                                 placeholder: values[4] as? String, value: value, frame: frame(values[6], values[7]),
                                 children: values[8] as? [AXUIElement] ?? [])
    }

    /// Several attributes at once; one that is missing comes back as something that is no string and no number.
    private static func values(_ element: AXUIElement, _ names: CFArray) -> [Any] {
        var result: CFArray?
        let count = CFArrayGetCount(names)
        guard AXUIElementCopyMultipleAttributeValues(element, names, [], &result) == .success, let values = result as? [Any], values.count == count else {
            return Array(repeating: NSNull(), count: count)
        }
        return values
    }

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
