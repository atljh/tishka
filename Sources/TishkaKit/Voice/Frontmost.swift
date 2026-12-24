import AppKit
import ApplicationServices
import TishkaCore

/// What the user is writing in.
enum Frontmost {
    /// The app the keyboard writes into right now, and its process. Tishka's own text field is his,
    /// whatever app is in front behind his panel. Cheap: nothing is asked of the app itself.
    @MainActor static func app() -> (app: FrontApp, pid: pid_t)? {
        if Paster.keyField() != nil { return (FrontApp(bundleID: AppInfo.bundleID, name: AppInfo.name), getpid()) }
        guard let running = NSWorkspace.shared.frontmostApplication else { return nil }
        return (FrontApp(bundleID: running.bundleIdentifier, name: running.localizedName), running.processIdentifier)
    }

    /// The title of the app's focused window. This asks the app, so it happens off the main
    /// actor and gives up quickly on one that does not answer. nil without Accessibility.
    static func windowTitle(pid: pid_t) async -> String? {
        await Task.detached(priority: .userInitiated) { () -> String? in
            guard AXIsProcessTrusted() else { return nil }
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.3)
            var window: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
                  let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
            var title: CFTypeRef?
            // The type was checked on the line above; Swift cannot do this cast conditionally.
            guard AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success else { return nil }
            return title as? String
        }.value
    }
}
