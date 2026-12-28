// How long a press on another app's button takes by the limit of the call, and whether the next question sees what it did.
import AppKit
import ApplicationServices
let a = AXUIElementCreateApplication(pid_t(CommandLine.arguments[1])!)
func get(_ e: AXUIElement, _ k: String) -> (AXError, CFTypeRef?) { var v: CFTypeRef?; let r = AXUIElementCopyAttributeValue(e, k as CFString, &v); return (r, v) }
func ms(_ f: () -> Void) -> Double { let s = CACurrentMediaTime(); f(); return (CACurrentMediaTime() - s) * 1000 }
let win = (get(a, kAXWindowsAttribute).1 as! [AXUIElement])[0]
let bs = (get(win, kAXChildrenAttribute).1 as! [AXUIElement]).filter { (get($0, kAXTitleAttribute).1 as? String ?? "").count > 1 }
func num(_ e: AXUIElement) -> Int { Int((get(e, kAXTitleAttribute).1 as? String ?? "x0").dropFirst()) ?? -1 }
for limit: Float in [1, 0.05, 0.015, 0.005, 0.001] {
  var ps: [Double] = [], rs: [Double] = [], stale = 0, errs: [Int32: Int] = [:]
  var last = max(num(bs[0]), num(bs[1]))
  let begun = CACurrentMediaTime()
  for i in 0..<(limit == 1 ? 12 : 60) { let b = bs[i % 2]
    AXUIElementSetMessagingTimeout(b, limit)
    var e = AXError.success
    ps.append(ms { e = AXUIElementPerformAction(b, kAXPressAction as CFString) }); errs[e.rawValue, default: 0] += 1
    AXUIElementSetMessagingTimeout(b, 1)
    var n = 0; rs.append(ms { n = num(b) })
    if n != last + 1 { stale += 1 }; last = max(last, n) }
  let total = CACurrentMediaTime() - begun
  ps.sort(); rs.sort()
  print(String(format: "limit %.0f ms: press median %.1f max %.1f | read after median %.1f max %.1f | stale %d | per min %.0f | errors", limit*1000, ps[ps.count/2], ps.last!, rs[rs.count/2], rs.last!, stale, Double(ps.count)/total*60), errs)
  usleep(400_000); print("   title settles at", max(num(bs[0]), num(bs[1])), "expected by reads", last) }
// an action that really takes 300 ms
let s = bs[2]; AXUIElementSetMessagingTimeout(s, 0.015); let e = AXUIElementPerformAction(s, kAXPressAction as CFString); AXUIElementSetMessagingTimeout(s, 1)
var n = 0; let r = ms { n = num(s) }; print(String(format: "slow action: error %d, read blocks %.0f ms, title S%d", e.rawValue, r, n))
