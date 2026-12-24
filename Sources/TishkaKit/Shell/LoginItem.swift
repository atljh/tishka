import Foundation
import ServiceManagement
import TishkaCore

/// "Launch at login" through `SMAppService`: the login item is the app itself, listed under Login Items
/// in System Settings, and no helper is installed.
public enum LoginItem {
    /// Only an app bundle can be a login item. Run from a build folder there is nothing to register.
    static var isBundled: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    /// What System Settings has right now. The user can change it there at any time, so it is asked and not remembered.
    public static var status: MenuState.AtLogin {
        isBundled ? state(SMAppService.mainApp.status) : .unavailable
    }

    /// Adds or removes the login item and returns what is true afterwards. When macOS wants the user's
    /// OK first, Login Items in System Settings is opened for them.
    @MainActor @discardableResult
    public static func set(_ on: Bool) -> MenuState.AtLogin {
        guard isBundled else { return .unavailable }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Log.error("login item: \(error.localizedDescription)")
        }
        if on, status == .needsApproval { SMAppService.openSystemSettingsLoginItems() }
        return status
    }

    static func state(_ status: SMAppService.Status) -> MenuState.AtLogin {
        switch status {
        case .enabled: return .on
        case .requiresApproval: return .needsApproval
        // Not registered, or never heard of on this Mac: either way it can be switched on.
        default: return .off
        }
    }
}
