import AppKit
import ApplicationServices
import TishkaCore

/// Other apps, read through Accessibility. Every call waits for the app to answer (a second at
/// most, by the timeout set here), so all of it runs on a queue of its own and never on the main
/// thread. What is listed and what is left out is decided by `AccessibilityWalk`; this only fetches.
final class AccessibilityReader: @unchecked Sendable {
    private let queue: DispatchQueue
    /// Element #n of the last list is `nodes[n - 1]`. Touched on `queue` only, like the others below.
    private var nodes: [AXUIElement] = []
    /// The part of the display it can be seen in, and where it was there when he last knew.
    private var sights: [CGRect] = [], places: [CGRect] = []
    /// What had the keyboard when he began to type, and what that said of itself.
    private var writing: (element: AXUIElement, target: HandsTarget)?
    /// The apps whose pages he asked for, each with the word for it. They work differently for as long as somebody asks.
    private var woken: [pid_t: String] = [:]
    /// When he first asked an app about anything. Its pages come a little later.
    private var asked: [pid_t: ContinuousClock.Instant] = [:]

    /// - Parameter queue: the main one in tests: a process that asks about itself is answered on the thread that asks.
    init(queue: DispatchQueue = DispatchQueue(label: "app.tishka.hands.accessibility", qos: .userInitiated)) { self.queue = queue }

    private static let timeout: Float = 1, flash: Float = 0.015
    private static let attributes = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute,
                                     kAXValueAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute, kAXURLAttribute] as CFArray
    private static let windowAttributes = [kAXTitleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXMinimizedAttribute] as CFArray
    /// Controls whose value is a state worth showing: on or off, how far along.
    private static let stateful: Set<String> = ["AXCheckBox", "AXSwitch", "AXRadioButton", "AXSlider"]

    /// What he looks for in the windows of `app`.
    /// - Parameter display: the main display, in pt.
    func elements(of app: HandsApp, _ look: HandsLook, display: CGRect) async -> HandsScreen {
        await onQueue {
            let element = Self.app(app.pid)
            var list: CFTypeRef?
            let answer = AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &list)
            if answer == .cannotComplete {   // given up on at once: each further question would take a second
                if look != .again { (self.nodes, self.sights, self.places) = ([], [], []) }
                var screen = HandsScreen()
                screen.silent = true
                return screen
            }
            let browser = Self.browser(app.pid)
            self.wake(app.pid, element, chrome: browser == Self.chrome, fully: look == .windows || look == .toShow)
            let first = self.asked[app.pid] ?? .now
            self.asked[app.pid] = first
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
            var name: SpokenName?
            switch look {
            case .windows, .again, .tabs: break
            case .toShow, .called:
                if case .called(let said) = look { name = said }
                guard let bar = Self.element(Self.copy(element, kAXMenuBarAttribute)) else { break }
                let values = Self.values(bar, Self.windowAttributes, silent: &silent)
                described.insert(AccessibilityWalk.Window(root: bar, title: "", frame: Self.frame(values[1], values[2]), menuBar: true), at: name == nil ? 0 : described.count)
            case .button(let kind):   // the window names it by the same word that it is
                described = described.prefix(1).compactMap { window in
                    Self.element(Self.copy(window.root, kind)).map { AccessibilityWalk.Window(root: $0, title: window.title, frame: window.frame) }
                }
            }
            var pages = 0, bare = 0, found: Set<AXUIElement> = []
            var (screen, nodes, sights) = AccessibilityWalk.list(windows: described, app: app.name, display: display, inSight: look == .toShow, called: name) { node in
                guard !silent else { return AccessibilityInfo() }
                var info = Self.read(node, silent: &silent)
                if found.contains(node) { info.children = [] }   // what is in it was found as well
                guard info.role == "AXWebArea" else { return info }
                if look == .tabs {
                    info.children = []
                    return info
                }
                if info.children.isEmpty { bare += 1 } else { pages += 1 }
                if let name, let these = Self.search(node, for: name, silent: &silent) {
                    found.formUnion(these)
                    info.children = these
                }
                return info
            }
            screen.woken = pages == 0 && !described.isEmpty && first.duration(to: .now) < .seconds(HandsLimits.coming)
                && (bare > 0 || browser != nil || self.woken[app.pid] != nil)
            screen.windowless = answer == .success && windows.isEmpty
            screen.silent = silent && (screen.elements.isEmpty || look == .again)   // half a list is no change
            if look != .again { (self.nodes, self.sights, self.places) = (nodes, sights, screen.elements.map(\.frame)) }
            return screen
        }
    }

    /// The page in the front window of a browser. nil: it is none, or shows none, or does not answer.
    func page(of app: HandsApp, display: CGRect) async -> HandsPage? {
        await onQueue {
            guard Self.browser(app.pid) != nil else { return nil }
            let element = Self.app(app.pid)
            _ = Self.copy(element, kAXRoleAttribute)   // see `wake`
            guard let window = Self.element(Self.copy(element, kAXFocusedWindowAttribute) ?? Self.copy(element, kAXMainWindowAttribute)) else { return nil }
            var silent = false, page: HandsPage?, stack = [window], read = 0
            let place = Self.values(window, Self.windowAttributes, silent: &silent), sight = Self.frame(place[1], place[2]).flatMap { AccessibilityWalk.visible($0, on: display) }
            guard let sight else { return nil }
            while let node = stack.popLast(), !silent, read < 4000 {
                read += 1
                let values = Self.values(node, Self.pageAttributes, silent: &silent), children = values[7] as? [AXUIElement] ?? []
                if values[0] as? String == "AXWebArea" {
                    guard page == nil else { continue }   // a frame inside of it: an advertisement, mostly
                    guard let url = values[8] as? URL, let host = url.host() else { return nil }
                    (page, stack) = (HandsPage(address: (host + url.path()).lowercased(), sight: sight, parts: []), [])
                } else if page != nil, let frame = Self.frame(values[5], values[6]) {
                    let text = values[1...3].lazy.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
                    let classes = values[4] as? [String] ?? []
                    if text != nil || !classes.isEmpty || !children.isEmpty { page?.parts.append(HandsPage.Part(classes: classes, text: text.map { String($0.prefix(80)) }, frame: frame)) }
                }
                stack += children.reversed()
            }
            return silent || !stack.isEmpty ? nil : page   // of half a page nobody knows what is missing
        }
    }
    private static let pageAttributes = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, "AXDOMClassList", kAXPositionAttribute,
                                         kAXSizeAttribute, kAXChildrenAttribute, kAXURLAttribute] as CFArray

    /// What is made of pages says nothing of them until it is asked, each in its own way.
    /// - Parameter fully: for a model, which has to know what is ticked as well.
    private func wake(_ pid: pid_t, _ element: AXUIElement, chrome: Bool, fully: Bool) {
        // A browser describes its pages as soon as somebody has asked the app itself what it is. Chrome takes a fifth of a second,
        // tells only what is where and what it is called, and takes no press but says that it has: that has to be a click
        // (`clickSpot`). All the rest comes two seconds after the word that VoiceOver says, and Chrome takes him for that.
        _ = Self.copy(element, kAXRoleAttribute)
        let word = chrome ? "AXEnhancedUserInterface" : "AXManualAccessibility"   // the second is Electron's, and others refuse it
        guard woken[pid] == nil, !chrome || fully, Self.copy(element, word) as? Bool != true else { return }
        // Chrome says that it cannot, and does it.
        if AXUIElementSetAttributeValue(element, word as CFString, kCFBooleanTrue) == .success || chrome { woken[pid] = word }
    }

    /// They go back to sleep where he woke them.
    func rest() {
        queue.async {
            for (pid, word) in self.woken {
                AXUIElementSetAttributeValue(Self.app(pid), word as CFString, kCFBooleanFalse)
                self.asked[pid] = nil
            }
            self.woken = [:]
        }
    }

    /// By what it is made of: there are many of Chrome's kind. nil: it is no browser that he knows.
    static func browser(_ pid: pid_t) -> String? {
        let kind = NSRunningApplication(processIdentifier: pid)?.bundleURL.flatMap(Bundle.init(url:))?.object(forInfoDictionaryKey: "NSPrincipalClass") as? String
        return kind.flatMap { [chrome, "BrowserApplication", "GeckoNSApplication"].contains($0) ? $0 : nil }   // Safari, Firefox
    }
    private static let chrome = "BrowserCrApplication"

    /// What of a page may be called `name`, as far as it is in sight. The browser finds that in a few milliseconds; to walk
    /// through a big page takes half a second, and one can be bigger than he walks through at all.
    /// nil: nothing there is called that, or there may be more than it says.
    private static func search(_ page: AXUIElement, for name: SpokenName, silent: inout Bool) -> [AXUIElement]? {
        let most = 100
        var all: [AXUIElement] = []
        for clue in name.clues {
            let what: [String: Any] = ["AXSearchKey": "AXAnyTypeSearchKey", "AXSearchText": clue, "AXVisibleOnly": true, "AXResultsLimit": most]
            var list: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(page, "AXUIElementsForSearchPredicate" as CFString, what as CFDictionary, &list) == .success,
                  let found = list as? [AXUIElement], found.count < most else { return nil }
            all += found.filter { !all.contains($0) }
        }
        return all.contains {
            let info = read($0, silent: &silent)
            return name.distance(to: AccessibilityWalk.caption(info), field: HandsTarget(role: info.role).isText) != nil
        } ? all : nil
    }

    /// What is at `point` (pt), or with nil what has the keyboard.
    /// - Parameter owner: the app whose window is there, or the one the keys go to. It is all that is known of a place that
    ///   does not answer.
    func inspect(at point: CGPoint?, owner: HandsApp?) async -> HandsTarget? {
        await onQueue {
            func look() -> AXUIElement? { point.map { Self.hit($0, owner: owner?.pid) } ?? Self.focused() }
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

    /// What lies at `point` (pt), in the app `owner` if his drop is there: it sits where he last acted and lets clicks through.
    private static func hit(_ point: CGPoint, owner: pid_t?) -> AXUIElement? {
        var hit: AXUIElement?
        AXUIElementCopyElementAtPosition(system(), Float(point.x), Float(point.y), &hit)
        if let own = hit, pid(own) == getpid() {
            hit = nil
            if let owner { AXUIElementCopyElementAtPosition(app(owner), Float(point.x), Float(point.y), &hit) }
        }
        return hit
    }

    /// Where element #n of the last list is now, as far as it is to be seen; nil when it is gone.
    func frame(of id: Int) async -> CGRect? { await onQueue { self.place(id) } }

    private func place(_ id: Int) -> CGRect? {
        guard nodes.indices.contains(id - 1) else { return nil }
        var silent = false
        let values = Self.values(nodes[id - 1], Self.windowAttributes, silent: &silent)
        if silent { return places[id - 1] }   // an app that is busy for a moment has moved nothing
        guard let now = Self.frame(values[1], values[2]).flatMap({ AccessibilityWalk.visible($0, on: sights[id - 1]) }) else { return nil }
        places[id - 1] = now
        return now
    }

    /// Where a click reaches element #n, if that knows no press; nil: it knows one, or is gone, and the press will say so.
    /// - Parameter owner: the app whose window is there.
    func clickSpot(of id: Int, owner: HandsApp?) async throws -> CGPoint? {
        try await onQueue { () -> Result<CGPoint?, HandsError> in
            guard self.nodes.indices.contains(id - 1), let frame = self.place(id) else { return .success(nil) }
            let node = self.nodes[id - 1], spot = CGPoint(x: frame.midX, y: frame.midY)
            var names: CFArray?
            guard AXUIElementCopyActionNames(node, &names) == .success, (names as? [String])?.contains(kAXPressAction) != true else { return .success(nil) }
            // A row that is scrolled out of sight is somewhere all the same, and what lies there is not it.
            guard let hit = Self.hit(spot, owner: owner?.pid), Self.holders(node, 3).contains(where: { CFEqual($0, hit) }) || Self.holders(hit, 3).contains(where: { CFEqual($0, node) })
            else { return .failure(HandsError("it takes a click and something else lies there: scroll it into view, or bring its window forward")) }
            return .success(spot)
        }.get()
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
        var target = AccessibilityWalk.target(hit: hit, in: NSRunningApplication(processIdentifier: pid(hit)).map(HandsApp.init),
                                              parent: { element(copy($0, kAXParentAttribute)) }, read: { read($0, silent: &silent) })
        // By the list's own identifier: its name is translated, and a button in the row of another list may remove something.
        if target.appID == "com.apple.systempreferences", target.role == "AXButton", holders(hit, 5).contains(where: {
            copy($0, kAXIdentifierAttribute) as? String == "com.apple.settings.sidebar.collectionView"
        }) { target.role = AccessibilityWalk.page }
        return target
    }

    /// It and what holds it, up to `count` steps.
    private static func holders(_ node: AXUIElement, _ count: Int) -> [AXUIElement] {
        var line = [node]
        for _ in 0..<count { if let up = element(copy(line[line.count - 1], kAXParentAttribute)) { line.append(up) } }
        return line
    }

    /// Whether element #n says that it does nothing for now. An item of a menu knows that while the menu is closed, too, and
    /// would say all the same that it was pressed.
    func isOff(_ id: Int) async -> Bool {
        await onQueue { self.nodes.indices.contains(id - 1) && Self.copy(self.nodes[id - 1], kAXEnabledAttribute) as? Bool == false }
    }

    /// The accessibility "press" on element #n. The pointer stays where it is.
    func press(_ id: Int) async throws {
        try await act(id, "that element can't be pressed") { Self.press($0) }
    }

    /// A button of AppKit answers only once it has stopped flashing, a tenth of a second after it did what it is for, and the app
    /// is free all that time. So he does not wait for that answer but for the next one: an app takes its questions in their order,
    /// and to this one it comes when it is through with the press.
    // ponytail: a refusal that takes longer than `flash` counts as a press; the next look at the screen tells.
    private static func press(_ element: AXUIElement) -> AXError {
        AXUIElementSetMessagingTimeout(element, flash)
        let answer = AXUIElementPerformAction(element, kAXPressAction as CFString)
        AXUIElementSetMessagingTimeout(element, timeout)
        guard answer == .cannotComplete else { return answer }
        var on: CFTypeRef?
        // Any answer will do, also that it is gone: a press may close its window.
        return AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &on) == .cannotComplete ? .cannotComplete : .success
    }

    /// Gives element #n the keyboard, and puts the cursor at its place. Nothing else is ever written to an app: text goes in
    /// by typing.
    func focus(_ id: Int, at place: TextPlace) async throws {
        let failure = "that element can't take focus"
        try await act(id, failure) { AXUIElementSetAttributeValue($0, kAXFocusedAttribute as CFString, kCFBooleanTrue) }
        // An app that corrects the last word when the cursor leaves it puts the cursor back behind that word, so it is told again.
        // ponytail: polled, a quarter of a second at most; behind an app that takes longer the text goes where the cursor is.
        for _ in 0..<5 {
            try await act(id, failure) { field in
                var range = Self.range(of: place, in: Self.length(field) ?? 0)
                // Not every app takes this, and none says that it has not: see `isPlaced`.
                if let range = AXValueCreate(.cfRange, &range) { AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, range) }
                return .success
            }
            if await isPlaced(id, at: place) != false { return }
            if await isInPage(id) { return }   // there he goes to it by keys
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Whether the cursor of element #n is at `place` now. In an empty field it is. nil: nobody can tell.
    func isPlaced(_ id: Int, at place: TextPlace) async -> Bool? {
        await onQueue {
            guard self.nodes.indices.contains(id - 1), let length = Self.length(self.nodes[id - 1]) else { return nil }
            return length == 0 ? true : Self.selects(Self.range(of: place, in: length), in: self.nodes[id - 1])
        }
    }

    /// Whether all of the text with the keyboard is selected now. nil: nobody can tell.
    func isAllSelected() async -> Bool? {
        await onQueue {
            guard let field = Self.focused(), let length = Self.length(field) else { return nil }
            return Self.selects(Self.range(of: .replace, in: length), in: field)
        }
    }

    /// Whether element #n is part of a page, in a browser or in an app that is made of pages.
    func isInPage(_ id: Int) async -> Bool {
        await onQueue {
            guard self.nodes.indices.contains(id - 1) else { return false }
            return sequence(first: self.nodes[id - 1]) { Self.element(Self.copy($0, kAXParentAttribute)) }.prefix(100)
                .contains { Self.copy($0, kAXRoleAttribute) as? String == "AXWebArea" }
        }
    }

    /// Whether what lies at `point` (pt) is part of a page. What does not lead up to its app may be.
    func isInPage(at point: CGPoint, owner: HandsApp?) async -> Bool {
        await onQueue {
            guard let hit = Self.hit(point, owner: owner?.pid) else { return true }
            var last: String?
            for node in sequence(first: hit, next: { Self.element(Self.copy($0, kAXParentAttribute)) }).prefix(100) {
                last = Self.copy(node, kAXRoleAttribute) as? String
                if last == "AXWebArea" { return true }
            }
            return last != kAXApplicationRole
        }
    }

    private static func range(of place: TextPlace, in length: Int) -> CFRange {
        CFRange(location: place == .end ? length : 0, length: place == .replace ? length : 0)
    }

    /// Whether just that is selected in `field`. nil: it does not tell.
    private static func selects(_ wanted: CFRange, in field: AXUIElement) -> Bool? {
        var now = CFRange()
        guard let range = copy(field, kAXSelectedTextRangeAttribute).flatMap({ axValue($0, .cfRange) }), AXValueGetValue(range, .cfRange, &now) else { return nil }
        return now.location == wanted.location && now.length == wanted.length
    }

    /// How long the text of `field` is. nil: it does not tell.
    private static func length(_ field: AXUIElement) -> Int? {
        if let count = copy(field, kAXNumberOfCharactersAttribute) as? Int, count > 0 { return count }
        return (copy(field, kAXValueAttribute) as? String)?.utf16.count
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
        // What knows of no text calls itself a field all the same: the time of a reminder on macOS 27. It takes the keyboard and
        // no letter, and the field comes up once it is pressed.
        if role == "AXTextField", isUnsupported(values[5]) { role = "AXButton" }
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

    /// Puts the window in front of an app in its place on the screen that has most of it. false: there is none, or it stays where it was.
    static func put(_ place: WindowPlace, windowOf pid: pid_t, on screens: [CGRect]) -> Bool {
        let app = app(pid)
        guard let window = window(of: pid) else { return false }
        // While an app is told that somebody reads its screen, its windows glide, and take no second word on the way.
        let read = "AXEnhancedUserInterface" as CFString, isRead = copy(app, read as String) as? Bool == true
        if isRead { AXUIElementSetAttributeValue(app, read, kCFBooleanFalse) }
        defer { if isRead { AXUIElementSetAttributeValue(app, read, kCFBooleanTrue) } }
        func now() -> CGRect? { copy(window, kAXPositionAttribute).flatMap { position in copy(window, kAXSizeAttribute).flatMap { frame(position, $0) } } }
        func shared(_ screen: CGRect, _ frame: CGRect) -> CGFloat { let part = screen.intersection(frame); return part.width * part.height }
        guard let was = now(), let screen = screens.max(by: { shared($0, was) < shared($1, was) }) else { return false }
        var goal = place.frame(of: was, in: screen)
        func size() { if let value = AXValueCreate(.cgSize, &goal.size) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value) } }
        size()
        // Some keep a least size of their own: then it stands at the edge it was meant for, and not beyond it.
        var origin = CGPoint(x: max(screen.minX, min(goal.minX, screen.maxX - (now()?.width ?? 0))), y: max(screen.minY, min(goal.minY, screen.maxY - (now()?.height ?? 0))))
        guard let value = AXValueCreate(.cgPoint, &origin), AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success else { return false }
        size()   // where it stood there may not have been room for it
        // One that fills the screen says yes to all of it, and does not move.
        return now().map { abs($0.minX - origin.x) < 2 && abs($0.minY - origin.y) < 2 } == true
    }

    static func window(of pid: pid_t) -> AXUIElement? {
        let app = app(pid)
        return element(copy(app, kAXFocusedWindowAttribute) ?? copy(app, kAXMainWindowAttribute))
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

    /// What has the keyboard, in whichever app. Where that is Tishka, the app in front says it: what he does is about that one,
    /// and macOS goes on naming him after he has given the keyboard back, if a menu of another app had it in between.
    private static func focused() -> AXUIElement? {
        let it = element(copy(system(), kAXFocusedUIElementAttribute))
        guard let it, pid(it) == getpid() else { return it }
        guard let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, front != getpid() else { return nil }
        return element(copy(app(front), kAXFocusedUIElementAttribute))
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

    /// An attribute that the element does not have at all. An empty field has one, and that is "".
    private static func isUnsupported(_ value: Any) -> Bool {
        var error = AXError.success
        return axValue(value, .axError).map { AXValueGetValue($0, .axError, &error) } == true && error == .attributeUnsupported
    }

    private static func axValue(_ value: Any, _ type: AXValueType) -> AXValue? {
        let ref = value as CFTypeRef
        guard CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        let value = ref as! AXValue   // checked on the line above
        return AXValueGetType(value) == type ? value : nil
    }
}
