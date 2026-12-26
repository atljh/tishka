import AppKit
import ApplicationServices

// What Accessibility says and does by itself, without the app: a menu that nobody has opened, a field that is given the
// keyboard, and the first looks into a page. ax counter | ax page <app name> [wake]
setvbuf(stdout, nil, _IOLBF, 0)
let start = Date()
func say(_ items: Any...) { print(String(format: "%7.3f ", Date().timeIntervalSince(start)) + items.map { "\($0)" }.joined(separator: " ")) }
func timed<T>(_ work: () -> T) -> (T, Double) { let t = Date(); let r = work(); return (r, (Date().timeIntervalSince(t) * 10000).rounded() / 10) }
func copy(_ e: AXUIElement, _ a: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
func text(_ e: AXUIElement, _ a: String) -> String { copy(e, a).map { "\($0)" } ?? "-" }
func kids(_ e: AXUIElement) -> [AXUIElement] { copy(e, "AXChildren") as? [AXUIElement] ?? [] }
func set(_ e: AXUIElement, _ a: String, _ v: Bool) -> Int32 { AXUIElementSetAttributeValue(e, a as CFString, v as CFBoolean).rawValue }
func press(_ e: AXUIElement) -> Int32 { AXUIElementPerformAction(e, "AXPress" as CFString).rawValue }
func all(_ root: AXUIElement, _ limit: Int = 12000) -> [AXUIElement] {
    var stack = [root], out: [AXUIElement] = []
    while let e = stack.popLast(), out.count < limit { out.append(e); stack += kids(e).reversed() }
    return out
}
func named(_ root: AXUIElement, _ role: String, _ name: String) -> AXUIElement? { all(root).first { text($0, "AXRole") == role && (text($0, "AXTitle") == name || text($0, "AXDescription") == name) } }
func short(_ e: AXUIElement) -> String { "\(text(e, "AXRole"))/\(text(e, "AXTitle").prefix(24))/\(text(e, "AXDescription").prefix(24))/\(text(e, "AXValue").prefix(24))" }
func app(_ name: String) -> (NSRunningApplication, AXUIElement) {
    for _ in 0..<200 {
        if let it = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name && $0.activationPolicy == .regular }) {
            let e = AXUIElementCreateApplication(it.processIdentifier)
            AXUIElementSetMessagingTimeout(e, 2)
            if (copy(e, "AXWindows") as? [AXUIElement])?.isEmpty == false { return (it, e) }
        }
        RunLoop.main.run(until: Date() + 0.1)
    }
    say("NO", name); exit(1)
}
func rest(_ s: Double) { RunLoop.main.run(until: Date() + s) }

func counter() {
    let (it, e) = app("Counter")
    it.activate(); rest(1)
    let log = { (try? String(contentsOfFile: "/tmp/live/counter.log", encoding: .utf8))?.split(separator: "\n").suffix(2).joined(separator: " ; ") ?? "" }
    let bar = copy(e, "AXMenuBar") as! AXUIElement, lab = kids(bar).first { text($0, "AXTitle") == "Lab" }!
    func item(_ n: String) -> AXUIElement { kids(kids(lab)[0]).first { text($0, "AXTitle") == n }! }
    func states(_ when: String) { say(when, ["Stamp", "Shy", "Never"].map { "\($0) \(text(item($0), "AXEnabled"))" }.joined(separator: ", "), "| the log:", log()) }
    states("nobody has opened it:")
    for n in ["Never", "Shy", "Stamp"] { let (c, ms) = timed { press(item(n)) }; states("AXPress on \(n) said \(c) in \(ms) ms:"); rest(0.2); states("  and later:") }
    let (c, ms) = timed { press(lab) }; say("AXPress on Lab said", c, "in", ms, "ms"); rest(0.4)
    states("it is open:")
    let (d, ds) = timed { press(item("Never")) }; say("AXPress on Never in the open menu said", d, "in", ds, "ms"); rest(0.3); states("after it:")
    say("a menu is up:", (CGWindowListCopyWindowInfo([.optionOnScreenOnly], 0) as? [[String: Any]] ?? []).contains { $0["kCGWindowLayer"] as? Int == 101 })
    _ = AXUIElementPerformAction(kids(lab)[0], "AXCancel" as CFString); rest(0.4)
    states("closed again:")
    let window = (copy(e, "AXWindows") as! [AXUIElement])[0]
    say("Later:", press(named(window, "AXButton", "Later")!)); rest(0.2)
    states("Shy can be chosen since, and nobody opened the menu:")
    let (s, ss) = timed { press(item("Shy")) }; states("AXPress on Shy said \(s) in \(ss) ms:")

    let field = named(window, "AXTextField", "City")!, whole = AXUIElementCreateSystemWide()
    say("the field:", short(field), "| settable:", { var b = DarwinBoolean(false); AXUIElementIsAttributeSettable(field, "AXFocused" as CFString, &b); return b.boolValue }())
    say("focused before:", (copy(whole, "AXFocusedUIElement").map { short($0 as! AXUIElement) }) ?? "nobody")
    let (f, fs) = timed { set(field, "AXFocused", true) }; say("AXFocused said", f, "in", fs, "ms")
    for n in 0..<14 {
        let now = copy(whole, "AXFocusedUIElement").map { $0 as! AXUIElement }, its = copy(e, "AXFocusedUIElement").map { $0 as! AXUIElement }
        say("  \(n):", now.map(short) ?? "nobody", "the same:", now.map { CFEqual($0, field) } ?? false, "| by the app:", its.map(short) ?? "nobody", its.map { CFEqual($0, field) } ?? false, "| its own word:", text(field, "AXFocused"))
        rest(0.03)
    }
}

func search(_ web: AXUIElement, _ words: String, visible: Bool) {
    let query: [String: Any] = ["AXSearchKey": "AXAnyTypeSearchKey", "AXDirection": "AXDirectionNext", "AXResultsLimit": 20, "AXSearchText": words, "AXVisibleOnly": visible, "AXImmediateDescendantsOnly": false]
    var found: CFTypeRef?
    let (code, ms) = timed { AXUIElementCopyParameterizedAttributeValue(web, "AXUIElementsForSearchPredicate" as CFString, query as CFDictionary, &found) }
    let list = found as? [AXUIElement] ?? []
    say("  search “\(words)”\(visible ? ", visible" : ""): said", code.rawValue, "in", ms, "ms,", list.count, list.prefix(4).map(short))
}

func page(_ name: String, wake: Bool) {
    let (it, e) = app(name)
    it.activate(); rest(wake ? 3 : 1)
    func look(_ when: String) -> AXUIElement? {
        guard let window = (copy(e, "AXFocusedWindow") ?? copy(e, "AXMainWindow")).map({ $0 as! AXUIElement }) ?? (copy(e, "AXWindows") as? [AXUIElement])?.first else { say(when, "no window"); return nil }
        let (nodes, ms) = timed { all(window, 5000) }
        let webs = nodes.filter { text($0, "AXRole") == "AXWebArea" }
        say(when, nodes.count, "nodes in", ms, "ms; pages:", webs.map { "\(text($0, "AXTitle"))/\(kids($0).count) children" }, "| Tick:", nodes.contains { text($0, "AXTitle") == "Tick" })
        return webs.first
    }
    var web = look("first look:")
    for n in 1...4 { rest(0.1); web = look("  look \(n + 1):") ?? web }
    if wake {
        say("the app's role:", text(e, "AXRole"))
        for s in [0.1, 0.3, 0.6, 1.0, 2.0] { rest(s); web = look("  \(s) s later:") ?? web }
        say("AXManualAccessibility said", set(e, "AXManualAccessibility", true), "and reads", text(e, "AXManualAccessibility")); rest(1); web = look("  1 s later:") ?? web
        for turn in 1...2 {
            say("AXEnhancedUserInterface said", set(e, "AXEnhancedUserInterface", true), "and reads", text(e, "AXEnhancedUserInterface"))
            let t = Date(); var there = false
            while !there, Date().timeIntervalSince(t) < 8 {
                rest(0.05)
                if let window = copy(e, "AXFocusedWindow").map({ $0 as! AXUIElement }) { there = all(window, 400).contains { text($0, "AXTitle") == "Tick" } }
            }
            say("  Tick is there:", there, "after", Date().timeIntervalSince(t))
            web = look("  a look:") ?? web
            if turn == 1 {
                say("switched off:", set(e, "AXEnhancedUserInterface", false))
                for s in [0.1, 1.0] { rest(s); _ = look("  \(s) s later:") }
            }
        }
    }
    guard let web = look("before the searches:") ?? web else { return }
    for words in ["Tick", "tick", "Entry 7", "Entry 1500", "Tock", "Nowhere"] { search(web, words, visible: false); search(web, words, visible: true) }
    let window = copy(e, "AXFocusedWindow").map { $0 as! AXUIElement } ?? web
    say("asked of the window:"); search(window, "Tick", visible: true)
}

func walk(_ element: AXUIElement, _ limit: Int) -> Int { all(element, limit).count }

// How long until a page is there for somebody who only asks: ax wake <app name> <way> [title] [what is on it].
func wake(_ name: String, _ way: String, _ title: String = "Many", _ there: String = "Tick") {
    let (it, e) = app(name)
    it.activate()
    func window() -> AXUIElement? { (copy(e, "AXFocusedWindow") ?? copy(e, "AXMainWindow")).map { $0 as! AXUIElement } ?? (copy(e, "AXWindows") as? [AXUIElement])?.first }
    // Its window says when the page has come; nothing below the window is asked before.
    let t = Date()
    while !(window().map { text($0, "AXTitle").contains(title) } ?? false), Date().timeIntervalSince(t) < 40 { rest(0.2) }
    say(name, way, "| the page is loaded after", Date().timeIntervalSince(t), "|", window().map { text($0, "AXTitle") } ?? "no window")
    rest(2)
    func tick(_ limit: Int = 300) -> (web: AXUIElement?, tick: Bool, nodes: Int) {
        guard let window = window() else { return (nil, false, 0) }
        let nodes = all(window, limit)
        return (nodes.first { text($0, "AXRole") == "AXWebArea" }, nodes.contains { text($0, "AXTitle") == there || text($0, "AXDescription") == there }, nodes.count)
    }
    func poll(_ what: String, _ seconds: Double) -> Bool {
        let t = Date(); var web = -1.0, looks = 0
        while Date().timeIntervalSince(t) < seconds {
            let now = tick(); looks += 1
            if now.web != nil, web < 0 { web = Date().timeIntervalSince(t) }
            if now.tick { say("  \(what): the page after", String(format: "%.3f", web), "s, \(there) after", String(format: "%.3f", Date().timeIntervalSince(t)), "s, looks", looks, "nodes", now.nodes); return true }
            rest(0.03)
        }
        say("  \(what): NOT there after \(seconds) s; the page after", web, "nodes", tick().nodes)
        return false
    }
    func ways(_ way: String) -> Bool {
        switch way {
        case "look": return poll("only looked at", 6)
        case "role": say("  role:", text(e, "AXRole")); return poll("the app was asked for its role", 10)
        case "manual": say("  manual:", set(e, "AXManualAccessibility", true)); return poll("AXManualAccessibility", 6)
        case "sleep":
            say("  manual off:", set(e, "AXManualAccessibility", false))
            for seconds in [0.1, 0.5, 1.0, 2.0] { rest(seconds); let now = tick(); say("    \(seconds) s later: nodes", now.nodes, now.tick ? "still there" : "gone") }
            return false
        case "enhanced": say("  enhanced:", set(e, "AXEnhancedUserInterface", true)); return poll("AXEnhancedUserInterface", 10)
        case "hit":
            var origin = CGPoint.zero, size = CGSize.zero
            if let w = window(), let p = copy(w, "AXPosition"), let s = copy(w, "AXSize") { AXValueGetValue(p as! AXValue, .cgPoint, &origin); AXValueGetValue(s as! AXValue, .cgSize, &size) }
            var hit: AXUIElement?
            let code = AXUIElementCopyElementAtPosition(e, Float(origin.x + size.width / 2), Float(origin.y + size.height / 2), &hit)
            say("  hit:", code.rawValue, hit.map(short) ?? "-"); return poll("what lies in the middle was asked for", 6)
        case "focus": say("  focus:", copy(e, "AXFocusedUIElement").map { short($0 as! AXUIElement) } ?? "-"); return poll("what has the keyboard was asked for", 6)
        default: return false
        }
    }
    let on = way.hasSuffix("+")   // with a plus: go on whatever is found
    for one in way.split(separator: ",").map(String.init) where ways(one.replacingOccurrences(of: "+", with: "")) && !on { break }
    guard title == "Many", let web = tick(12000).web else { return }
    let (nodes, ms) = timed { walk(web, 12000) }
    say("  the whole page:", nodes, "nodes in", ms, "ms")
    for words in ["Tick", "Entry 7", "Entry 1500", "Tock", "Nowhere"] { search(web, words, visible: false); search(web, words, visible: true) }
    let (again, sm) = timed { text(web, "AXTitle") }; say("  title again:", again, sm, "ms")
}

// What a page says of itself to somebody who has asked the app for its role: ax dump <app name>. One line for each node, without a time, to be compared.
func dump(_ name: String) {
    let (it, e) = app(name)
    it.activate()
    func window() -> AXUIElement? { (copy(e, "AXFocusedWindow") ?? copy(e, "AXMainWindow")).map { $0 as! AXUIElement } ?? (copy(e, "AXWindows") as? [AXUIElement])?.first }
    let t = Date()
    while !(window().map { text($0, "AXTitle").contains("Form") } ?? false), Date().timeIntervalSince(t) < 30 { rest(0.2) }
    let asked = Date()
    _ = text(e, "AXRole")
    var page: AXUIElement?
    while Date().timeIntervalSince(asked) < 8 {
        page = window().flatMap { all($0, 400).first { text($0, "AXRole") == "AXWebArea" && !((copy($0, "AXChildren") as? [AXUIElement])?.isEmpty ?? true) } }
        if page != nil { break }
        rest(0.03)
    }
    FileHandle.standardError.write(Data("\(name): the page \(page == nil ? "never came" : "came after \(Date().timeIntervalSince(asked)) s")\n".utf8))
    rest(1)   // whatever comes later than the first of it
    guard let page else { return }
    func can(_ node: AXUIElement, _ attribute: String) -> String { var yes = DarwinBoolean(false); return AXUIElementIsAttributeSettable(node, attribute as CFString, &yes) == .success && yes.boolValue ? "yes" : "no" }
    for node in all(page, 2000) {
        var names: CFArray?
        AXUIElementCopyActionNames(node, &names)
        let role = text(node, "AXRole"), words = ["AXSubrole", "AXTitle", "AXDescription", "AXPlaceholderValue", "AXValue", "AXEnabled", "AXNumberOfCharacters"].map { "\($0.dropFirst(2))=\(text(node, $0))" }
        let url = (copy(node, "AXURL") as? URL)?.absoluteString ?? "-", top = copy(node, "AXTopLevelUIElement").map { text($0 as! AXUIElement, "AXRole") } ?? "-"
        print(role, words.joined(separator: " "), "url=\(url.prefix(40))", "acts=\((names as? [String] ?? []).joined(separator: ","))", "focus=\(can(node, "AXFocused"))", "range=\(can(node, "AXSelectedTextRange"))", "value=\(can(node, "AXValue"))", "top=\(top)")
    }
}

// Chrome from its quick mode to the full one and back: what can be pressed in each, and whether what was found before still holds. ax upgrade <app name>
func upgrade(_ name: String) {
    let (it, e) = app(name)
    it.activate()
    func window() -> AXUIElement? { (copy(e, "AXFocusedWindow") ?? copy(e, "AXMainWindow")).map { $0 as! AXUIElement } ?? (copy(e, "AXWindows") as? [AXUIElement])?.first }
    let t = Date()
    while !(window().map { text($0, "AXTitle").contains("Form") } ?? false), Date().timeIntervalSince(t) < 30 { rest(0.2) }
    rest(2)
    func nodes() -> [AXUIElement] { window().map { all($0, 600) } ?? [] }
    func find(_ role: String, _ title: String) -> AXUIElement? { nodes().first { text($0, "AXRole") == role && text($0, "AXTitle") == title } }
    func acts(_ node: AXUIElement) -> [String] { var names: CFArray?; AXUIElementCopyActionNames(node, &names); return names as? [String] ?? [] }
    func out() -> String { nodes().map { text($0, "AXValue") }.last { ["nothing yet", "bought", "remember", "read"].contains(where: $0.hasPrefix) && $0 != "remember me" } ?? "?" }
    func state(_ when: String) {
        guard let buy = find("AXButton", "Buy now"), let box = find("AXCheckBox", "Remember me"), let link = find("AXLink", "Follow") else { return say(when, "| the page is not there,", nodes().count, "nodes") }
        say(when, "| Buy now offers a press:", acts(buy).contains("AXPress"), "| the box says", text(box, "AXValue"), "| out:", out())
        for (what, node) in [("Buy now", buy), ("Remember me", box), ("Follow", link)] {
            let (code, ms) = timed { AXUIElementPerformAction(node, "AXPress" as CFString) }
            rest(0.25)
            say("   AXPress on", what, "said", code.rawValue, "in", ms, "ms | out:", out())
        }
    }
    let asked = Date()
    say("role:", text(e, "AXRole"))
    while find("AXButton", "Buy now") == nil, Date().timeIntervalSince(asked) < 3 { rest(0.03) }
    state("asked for its role \(String(format: "%.2f", Date().timeIntervalSince(asked))) s ago")
    for round in 1...2 {
        var held = (find("AXButton", "Buy now"), find("AXCheckBox", "Remember me"))
        let begun = Date()
        say("round", round, "enhanced:", set(e, "AXEnhancedUserInterface", true))
        var gone = 0, full = -1.0
        while Date().timeIntervalSince(begun) < 6 {
            if held.0 == nil { held = (find("AXButton", "Buy now"), find("AXCheckBox", "Remember me")) }
            if let buy = held.0, let box = held.1 {
                if text(buy, "AXRole") != "AXButton" { gone += 1 }
                if acts(buy).contains("AXPress"), !text(box, "AXValue").isEmpty { full = Date().timeIntervalSince(begun); break }
            }
            rest(0.03)
        }
        say("   the very elements that were found before say everything after", full, "s; looks at which they were gone:", gone)
        if let buy = held.0 { say("   AXPress on the one from before said", AXUIElementPerformAction(buy, "AXPress" as CFString).rawValue); rest(0.25); say("   out:", out()) }
        state("in full")
        let off = Date()
        say("   switched off:", set(e, "AXEnhancedUserInterface", false))
        var less = -1.0
        while Date().timeIntervalSince(off) < 4 { if let box = held.1, text(box, "AXValue").isEmpty || text(box, "AXRole") != "AXCheckBox" { less = Date().timeIntervalSince(off); break }; rest(0.03) }
        say("   it says less again after", less, "s (-1: not within 4 s)")
    }
    state("at the end")
}

// What Chrome's quick mode does of what it is asked for: the keyboard for a field, a place in its text, a real click. ax quick <app name>
func quick(_ name: String) {
    let (it, e) = app(name)
    it.activate()
    func window() -> AXUIElement? { (copy(e, "AXFocusedWindow") ?? copy(e, "AXMainWindow")).map { $0 as! AXUIElement } ?? (copy(e, "AXWindows") as? [AXUIElement])?.first }
    let t = Date()
    while !(window().map { text($0, "AXTitle").contains("Form") } ?? false), Date().timeIntervalSince(t) < 30 { rest(0.2) }
    rest(2)
    func find(_ role: String, _ title: String) -> AXUIElement? { window().flatMap { all($0, 600).first { text($0, "AXRole") == role && text($0, "AXTitle") == title } } }
    func keyboard() -> String {
        let system = AXUIElementCreateSystemWide()
        return "app: " + (copy(e, "AXFocusedUIElement").map { short($0 as! AXUIElement) } ?? "-") + " system: " + (copy(system, "AXFocusedUIElement").map { short($0 as! AXUIElement) } ?? "-")
    }
    func out() -> String { window().map { all($0, 600) }?.map { text($0, "AXValue") }.last { v in ["nothing yet", "bought", "remember ", "read"].contains { v.hasPrefix($0) } } ?? "?" }
    say("role:", text(e, "AXRole"))
    let asked = Date()
    while find("AXButton", "Buy now") == nil, Date().timeIntervalSince(asked) < 3 { rest(0.03) }
    say("keyboard:", keyboard())
    for title in ["E-mail", "Note"] {
        guard let field = find(title == "Note" ? "AXTextArea" : "AXTextField", title) else { say(title, "is not there"); continue }
        say(title, "| AXFocused said", set(field, "AXFocused", true))
        for ms in [20, 50, 150, 300] { rest(Double(ms) / 1000); say("   \(ms) ms on:", keyboard(), "| it says it has it:", text(field, "AXFocused")) }
        var range = CFRange(location: 2, length: 0)
        say("   AXSelectedTextRange said", AXUIElementSetAttributeValue(field, "AXSelectedTextRange" as CFString, AXValueCreate(.cfRange, &range)!).rawValue)
        rest(0.2)
        var now = CFRange()
        if let v = copy(field, "AXSelectedTextRange") { AXValueGetValue(v as! AXValue, .cfRange, &now) }
        say("   the cursor is at", now.location, now.length, "of", text(field, "AXNumberOfCharacters"), "| value", text(field, "AXValue"))
    }
    for (role, title) in [("AXButton", "Buy now"), ("AXCheckBox", "Remember me"), ("AXLink", "Follow"), ("AXTextField", "E-mail")] {
        guard let node = find(role, title) else { say(title, "is not there"); continue }
        var origin = CGPoint.zero, size = CGSize.zero
        if let p = copy(node, "AXPosition"), let s = copy(node, "AXSize") { AXValueGetValue(p as! AXValue, .cgPoint, &origin); AXValueGetValue(s as! AXValue, .cgSize, &size) }
        let spot = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        var hit: AXUIElement?
        AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(spot.x), Float(spot.y), &hit)
        say(title, "at", spot, "| what lies there:", hit.map(short) ?? "-", "| the same:", hit.map { CFEqual($0, node) } ?? false)
        for kind in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: spot, mouseButton: .left)?.post(tap: .cghidEventTap); rest(0.02) }
        for ms in [20, 80, 200] { rest(Double(ms) / 1000); say("   \(ms) ms after a click | out:", out(), "| keyboard:", keyboard()) }
    }
}

guard AXIsProcessTrusted() else { say("not trusted"); exit(2) }
switch CommandLine.arguments[1] {
case "counter": counter()
case "dump": dump(CommandLine.arguments[2])
case "upgrade": upgrade(CommandLine.arguments[2])
case "quick": quick(CommandLine.arguments[2])
case "wake":
    let words = CommandLine.arguments
    wake(words[2], words[3], words.count > 4 ? words[4] : "Many", words.count > 5 ? words[5] : "Tick")
default: page(CommandLine.arguments[2], wake: CommandLine.arguments.count > 3)
}
