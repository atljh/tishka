import AppKit
import ApplicationServices

// chip about app name | chip focus app name | chip press app name | chip type text | chip has
guard ProcessInfo.processInfo.environment["CI"] == "true" else { exit(1) }
setvbuf(stdout, nil, _IONBF, 0)
let args = CommandLine.arguments
func arg(_ n: Int) -> String { args.count > n ? args[n] : "" }
func copy(_ e: AXUIElement, _ a: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
func string(_ e: AXUIElement, _ a: String) -> String? { copy(e, a) as? String }
func app(_ name: String) -> AXUIElement {
    guard let it = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name }) else { print("no \(name)"); exit(1) }
    return AXUIElementCreateApplication(it.processIdentifier)
}
func named(_ e: AXUIElement, _ name: String) -> Bool { [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute].contains { string(e, $0) == name } }
func find(_ e: AXUIElement, _ name: String, _ depth: Int = 0) -> AXUIElement? {
    if named(e, name), string(e, kAXRoleAttribute) != "AXMenuItem" { return e }
    guard depth < 30 else { return nil }
    for child in copy(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] where string(child, kAXRoleAttribute) != "AXMenuBar" {
        if let it = find(child, name, depth + 1) { return it }
    }
    return nil
}
func about(_ e: AXUIElement) -> String {
    var names: CFArray?, actions: CFArray?
    AXUIElementCopyAttributeNames(e, &names)
    AXUIElementCopyActionNames(e, &actions)
    let skip: Set<String> = ["AXParent", "AXWindow", "AXTopLevelUIElement", "AXFrame", "AXPosition", "AXSize", "AXChildrenInNavigationOrder"]
    let said = (names as? [String] ?? []).filter { !skip.contains($0) }.map { name -> String in
        var can = DarwinBoolean(false)
        AXUIElementIsAttributeSettable(e, name as CFString, &can)
        let value = copy(e, name).map { String(describing: $0).replacingOccurrences(of: "\n", with: " ").prefix(70) } ?? "nil"
        return "\(name.dropFirst(2))\(can.boolValue ? "*" : "")=\(value)"
    }
    return said.joined(separator: "; ") + " || actions: " + (actions as? [String] ?? []).joined(separator: ",")
}
func has() -> AXUIElement? { copy(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute).map { $0 as! AXUIElement } }
func need() -> AXUIElement { guard let it = find(app(arg(2)), arg(3)) else { print("no “\(arg(3))”"); exit(1) }; return it }
func short(_ e: AXUIElement?) -> String {
    guard let e else { return "nothing" }
    var range = "none"
    if let v = copy(e, kAXSelectedTextRangeAttribute) { var r = CFRange(); AXValueGetValue(v as! AXValue, .cfRange, &r); range = "\(r.location),\(r.length)" }
    return "\(string(e, kAXRoleAttribute) ?? "?") “\(string(e, kAXTitleAttribute) ?? "")|\(string(e, kAXDescriptionAttribute) ?? "")|\(string(e, kAXPlaceholderValueAttribute) ?? "")” value “\(string(e, kAXValueAttribute) ?? "nil")” chars \(copy(e, kAXNumberOfCharactersAttribute).map { "\($0)" } ?? "none") range \(range)"
}
/// Every field in the windows of an app, and what its value is said to be: the text, or the code of an error.
func codes(_ e: AXUIElement, _ depth: Int = 0) {
    guard depth < 40 else { return }
    let role = string(e, kAXRoleAttribute) ?? ""
    if ["AXTextField", "AXTextArea", "AXComboBox"].contains(role) {
        var result: CFArray?
        let all = AXUIElementCopyMultipleAttributeValues(e, [kAXRoleAttribute, kAXValueAttribute, kAXSelectedTextRangeAttribute] as CFArray, [], &result)
        let said = (result as? [Any] ?? []).dropFirst().map { any -> String in
            if let text = any as? String { return "“\(text.prefix(30))”" }
            let value = any as CFTypeRef
            guard CFGetTypeID(value) == AXValueGetTypeID() else { return "something else" }
            var error = AXError.success
            if AXValueGetType(value as! AXValue) == .axError, AXValueGetValue(value as! AXValue, .axError, &error) { return "error \(error.rawValue)" }
            return "a range"
        }
        print("  ", role, [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute, kAXIdentifierAttribute].compactMap { string(e, $0) }.filter { !$0.isEmpty }.joined(separator: "|").prefix(70), "->", all.rawValue, said.joined(separator: ", "))
    }
    for child in copy(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] where string(child, kAXRoleAttribute) != "AXMenuBar" { codes(child, depth + 1) }
}
switch arg(1) {
case "codes": let it = app(arg(2)); _ = string(it, kAXRoleAttribute); codes(it)
case "about": print(about(need()))
case "short": print(short(need()))
case "has": print(short(has())); if let e = has() { print("     ", about(e)) }
case "focus":
    let e = need()
    print("set:", AXUIElementSetAttributeValue(e, kAXFocusedAttribute as CFString, kCFBooleanTrue).rawValue, "same:", has().map { CFEqual($0, e) } ?? false)
    for ms in [0, 50, 250] { usleep(UInt32(ms * 1000)); print("  after \(ms):", short(has()), "same:", has().map { CFEqual($0, e) } ?? false) }
case "press":
    let e = need()
    print("press:", AXUIElementPerformAction(e, kAXPressAction as CFString).rawValue)
    for ms in [0, 50, 250] { usleep(UInt32(ms * 1000)); print("  after \(ms):", short(has())) }
case "spot":
    let e = need()
    var p = CGPoint.zero, s = CGSize.zero
    AXValueGetValue(copy(e, kAXPositionAttribute) as! AXValue, .cgPoint, &p); AXValueGetValue(copy(e, kAXSizeAttribute) as! AXValue, .cgSize, &s)
    print(Int(p.x + s.width / 2), Int(p.y + s.height / 2))
case "type":   // the whole text in one event, as he does it
    let units = Array(arg(2).utf16)
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)!
        e.flags = []
        e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        e.post(tap: .cghidEventTap)
    }
    usleep(300_000)
    print(short(has()))
default: print("?")
}
