#if os(macOS)
import AppKit
import Testing
import TishkaCore
@testable import TishkaKit

/// Accessibility asks a process about itself on the thread that wants to know, and SwiftUI on macOS 27 ends an app whose
/// windows are asked anywhere but on the main one.
@Test func askedOffTheMainThreadHeAnswersForAllOfHimself() async throws {
    // A process has one application object, and in tests it is another one's. This one is never set up, and never let go.
    let himself = try #require(class_createInstance(Himself.self, 0) as? Himself)
    _ = Unmanaged.passRetained(himself)
    let answers = await offMain { () -> Bool in
        #expect(!Thread.isMainThread)
        return himself.accessibilityHitTest(.zero) as? Himself === himself && himself.accessibilityFocusedUIElement as? Himself === himself
    }
    #expect(answers)
}
#endif
