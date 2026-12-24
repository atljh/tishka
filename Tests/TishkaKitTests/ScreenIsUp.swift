#if os(macOS)
import CoreGraphics

/// Somebody could be looking at the screen: it is neither locked nor dark. Otherwise macOS draws no window, and
/// Accessibility does not tell of any: tests that need one are left out.
var screenIsUp: Bool {
    guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
    return session["CGSSessionScreenIsLocked"] as? Bool != true && CGDisplayIsAsleep(CGMainDisplayID()) == 0
}
#endif
