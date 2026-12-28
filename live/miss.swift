// Whether a button is ever read without its name right after another was pressed. miss <pid> <limit s> <seconds>
import AppKit
import ApplicationServices
let pid = pid_t(CommandLine.arguments[1])!, limit = Float(CommandLine.arguments[2])!, secs = Double(CommandLine.arguments[3])!
let a = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)
func get(_ e: AXUIElement, _ k: String) -> (AXError, CFTypeRef?) { var v: CFTypeRef?; let r = AXUIElementCopyAttributeValue(e, k as CFString, &v); return (r, v) }
let names = ["AXRole","AXSubrole","AXTitle","AXDescription","AXPlaceholderValue","AXValue","AXPosition","AXSize","AXChildren","AXURL"] as CFArray
let w = get(a, "AXWindows"); let win = (w.1 as? [AXUIElement])?.first
guard let win else { print("no window", w.0.rawValue); exit(2) }
let kids = get(win, "AXChildren").1 as? [AXUIElement] ?? []
let bs = kids.filter { (get($0, "AXRole").1 as? String) == "AXButton" && ((get($0, "AXTitle").1 as? String) ?? "").count > 1 }.prefix(2)
guard bs.count == 2 else { print("buttons", bs.count, "of", kids.count); exit(3) }
var n = 0, bad: [String: Int] = [:]
let end = Date().addingTimeInterval(secs)
while Date() < end { let b = bs[n % 2], next = bs[(n + 1) % 2]; n += 1
  AXUIElementSetMessagingTimeout(b, limit); let e = AXUIElementPerformAction(b, "AXPress" as CFString); AXUIElementSetMessagingTimeout(b, 1)
  if e == .cannotComplete { _ = get(b, "AXEnabled") }
  var r: CFArray?; let m = AXUIElementCopyMultipleAttributeValues(next, names, [], &r)
  let v = (r as? [AnyObject]) ?? []
  if m != .success || v.count != 10 { bad["all: \(m.rawValue)", default: 0] += 1; continue }
  for i in [0, 2] where !(v[i] is String) { var err = AXError.success
    if CFGetTypeID(v[i]) == AXValueGetTypeID() { AXValueGetValue(v[i] as! AXValue, .axError, &err) }
    bad["\(i == 0 ? "role" : "title"): error \(err.rawValue)", default: 0] += 1 } }
print("limit \(limit): \(n) presses, missing:", bad)
