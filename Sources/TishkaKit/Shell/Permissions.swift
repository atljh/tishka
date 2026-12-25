import AppKit
import AVFoundation
import EventKit
import notify
import Speech
import TishkaCore

/// Keeps a change handler alive: it is called until this object is let go.
public final class PermissionWatch: Sendable {
    private let token: Int32?
    fileprivate init(token: Int32?) { self.token = token }
    deinit { if let token { notify_cancel(token) } }
}

/// What macOS lets Tishka do: read without ever prompting, and asked for only on a click.
///
/// The app's Info.plist has to carry `NSMicrophoneUsageDescription`, `NSSpeechRecognitionUsageDescription`,
/// `NSCameraUsageDescription`, `NSCalendarsFullAccessUsageDescription` and `NSAppleEventsUsageDescription`.
/// macOS kills a process that asks without the text, so where it is missing (run from a build folder)
/// the answer is `.unavailable` and nothing is asked.
public enum Permissions {
    /// What the system says now. Never prompts. Accessibility and Screen Recording are `.granted` or
    /// `.notDetermined`: macOS does not tell a refusal from never having been asked.
    public static func status(_ permission: Permission) -> PermissionStatus {
        read(permission) ?? .notDetermined
    }

    /// `status`, or nil where macOS has no answer at this moment: it speaks about automation only for a player that is running.
    static func read(_ permission: Permission) -> PermissionStatus? {
        guard canAsk(permission) else { return .unavailable }
        switch permission {
        case .microphone: return map(AVCaptureDevice.authorizationStatus(for: .audio))
        case .camera: return map(AVCaptureDevice.authorizationStatus(for: .video))
        case .speech: return map(SFSpeechRecognizer.authorizationStatus())
        case .calendar: return map(EKEventStore.authorizationStatus(for: .event))
        case .accessibility: return trusted(prompt: false) ? .granted : .notDetermined
        case .screen: return CGPreflightScreenCaptureAccess() ? .granted : .notDetermined
        case .automation: return automation(askPlayers(prompt: false))
        }
    }

    /// Raises the system prompt and returns what is true afterwards. Only ever for a click: a prompt
    /// nobody asked for is the fastest way to a "Don't Allow". Accessibility and Screen Recording are
    /// not answered in the prompt (it adds Tishka to the list in System Settings), so they come back `.notDetermined`.
    @discardableResult
    public static func request(_ permission: Permission) async -> PermissionStatus {
        guard canAsk(permission) else { return .unavailable }
        // Deliberately not on the main actor: the system answers on queues of its own.
        switch permission {
        case .microphone: _ = await AVCaptureDevice.requestAccess(for: .audio)
        case .camera: _ = await AVCaptureDevice.requestAccess(for: .video)
        case .speech: await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { _ in done.resume() } }
        case .calendar: _ = try? await EKEventStore().requestFullAccessToEvents()
        case .accessibility: _ = trusted(prompt: true)
        case .screen: _ = CGRequestScreenCaptureAccess()
        case .automation: _ = await offMain { askPlayers(prompt: true) }   // sits and waits for the user's answer
        }
        return status(permission)
    }

    /// What a click on a permission's row does: the system prompt while it can still appear, System Settings
    /// when only Settings can change the answer.
    @MainActor public static func allow(_ permission: Permission) async {
        await allow(permission, status: status, request: request, openSettings: openSettings)
    }

    @MainActor static func allow(_ permission: Permission, status: (Permission) -> PermissionStatus,
                                 request: (Permission) async -> PermissionStatus, openSettings: (Permission) -> Void) async {
        switch status(permission) {
        case .granted, .unavailable: return
        case .denied: openSettings(permission)
        case .notDetermined:
            // Still unanswered after asking: this one is switched on in System Settings and nowhere else.
            // A plain "no" is left alone: it was said a second ago.
            if await request(permission) == .notDetermined { openSettings(permission) }
        }
    }

    /// Opens this permission's page of Privacy & Security in System Settings.
    @MainActor public static func openSettings(_ permission: Permission) {
        NSWorkspace.shared.open(settingsURL(permission))
    }

    /// What Tishka's hands need.
    static func setup() -> SetupState {
        SetupState(accessibility: status(.accessibility) == .granted, screen: status(.screen) == .granted, wholeMac: wholeMac)
    }

    /// Asks for what they lack, which puts Tishka on the lists of System Settings, and opens the first of them.
    @MainActor static func ask(_ setup: SetupState) {
        if !setup.accessibility { _ = trusted(prompt: true) }
        if !setup.screen { _ = CGRequestScreenCaptureAccess() }
        openFirstMissing(setup)
    }

    /// For the island's setup card: opens the page of the first permission Tishka's hands still lack.
    @MainActor public static func openFirstMissing(_ setup: SetupState) {
        if let missing = firstMissing(setup) { openSettings(missing) }
    }

    static func firstMissing(_ setup: SetupState) -> Permission? {
        if !setup.accessibility { return .accessibility }
        return setup.screen ? nil : .screen
    }

    /// Calls `handler` on the main actor after a privacy setting changed, for any app and any permission:
    /// read the statuses you care about again. macOS documents no notification for this; its privacy
    /// daemon posts this one after every change. Should a release stop posting it the handler is simply
    /// never called, so still read the status at the moment it matters (the menu does, each time it opens).
    /// It does not help with Screen Recording, where a running app has kept its old answer until reopened.
    public static func watch(_ handler: @escaping @MainActor () -> Void) -> PermissionWatch {
        watch(notification: "com.apple.tcc.access.changed", handler)
    }

    static func watch(notification name: String, _ handler: @escaping @MainActor () -> Void) -> PermissionWatch {
        var token: Int32 = 0
        let status = notify_register_dispatch(name, &token, .main) { _ in MainActor.assumeIsolated(handler) }
        return PermissionWatch(token: status == NOTIFY_STATUS_OK ? token : nil)
    }

    // MARK: - Reading the system

    private static func canAsk(_ permission: Permission) -> Bool {
        usageKey(permission).map { Bundle.main.object(forInfoDictionaryKey: $0) != nil } ?? true
    }

    static func usageKey(_ permission: Permission) -> String? {
        switch permission {
        case .microphone: return "NSMicrophoneUsageDescription"
        case .speech: return "NSSpeechRecognitionUsageDescription"
        case .camera: return "NSCameraUsageDescription"
        case .calendar: return "NSCalendarsFullAccessUsageDescription"
        case .automation: return "NSAppleEventsUsageDescription"
        case .accessibility, .screen: return nil
        }
    }

    static func settingsURL(_ permission: Permission) -> URL {
        let anchor: String
        switch permission {
        case .microphone: anchor = "Privacy_Microphone"
        case .speech: anchor = "Privacy_SpeechRecognition"
        case .accessibility: anchor = "Privacy_Accessibility"
        case .screen: anchor = "Privacy_ScreenCapture"
        case .calendar: anchor = "Privacy_Calendars"
        case .camera: anchor = "Privacy_Camera"
        case .automation: anchor = "Privacy_Automation"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
            ?? URL(fileURLWithPath: "/System/Applications/System Settings.app")
    }

    /// Since macOS 27.3 an app that asks gets no switch: it is added with "+", and the button offered first there lets it use chosen
    /// apps only, where not one click of its own arrives. This is what System Settings calls the other one, in the language it is shown in.
    static let wholeMac: String? = {
        guard #available(macOS 27.3, *) else { return nil }
        let key = "ACCESSIBILITY_ADD_BYPASS", pane = Bundle(path: "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex")
        let name = pane?.localizedString(forKey: key, value: nil, table: nil, localizations: Locale.preferredLanguages.map { Locale.Language(identifier: $0) })
        return name.flatMap { $0 == key ? nil : $0 } ?? "Override System Protections"
    }()

    /// Since macOS 27.3 a user can let an app control only some apps, and `AXIsProcessTrusted()` is true
    /// from the first one. Tishka's hands work in whichever app they are sent to, so the question here is
    /// "every application". The option names are looked up at run time: the macOS 26 SDK, which this must
    /// also build with, does not have the new two.
    private static func trusted(prompt: Bool) -> Bool {
        var options: [String: Any] = [:]
        if prompt, let ask = constant("kAXTrustedCheckOptionPrompt") { options[ask] = true }
        if let target = constant("kAXTrustedCheckOptionTargetBundleIdentifier"), let everyApp = constant("kAXTrustedCheckTargetAllApplications") {
            options[target] = everyApp
        }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    /// A string constant of a system framework, by its symbol name; nil on a system that does not have it.
    private static func constant(_ name: String) -> String? {
        guard let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }   // RTLD_DEFAULT
        return address.assumingMemoryBound(to: CFString?.self).pointee as String?
    }

    /// macOS's answer for each player that is running; it has none for an app that is not. Automation is granted for one app at a time.
    private static func askPlayers(prompt: Bool) -> [OSStatus] {
        MusicPlayer.allCases.map(\.bundleID).filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }.map { id in
            var target = AEAddressDesc()
            guard AECreateDesc(DescType(typeApplicationBundleID), id, id.utf8.count, &target) == OSErr(noErr) else { return OSStatus(procNotFound) }
            defer { AEDisposeDesc(&target) }
            return AEDeterminePermissionToAutomateTarget(&target, AEEventClass(typeWildCard), AEEventID(typeWildCard), prompt)
        }
    }

    static func automation(_ answers: [OSStatus]) -> PermissionStatus? {
        if answers.contains(noErr) { return .granted }   // one player allowed is enough to show a song
        if answers.contains(OSStatus(errAEEventWouldRequireUserConsent)) { return .notDetermined }
        if answers.contains(OSStatus(errAEEventNotPermitted)) { return .denied }
        return answers.isEmpty ? nil : .notDetermined
    }

    static func map(_ status: AVAuthorizationStatus) -> PermissionStatus {
        switch status {
        case .authorized: return .granted
        case .notDetermined: return .notDetermined
        default: return .denied   // refused, or not this user's to decide
        }
    }

    static func map(_ status: SFSpeechRecognizerAuthorizationStatus) -> PermissionStatus {
        switch status {
        case .authorized: return .granted
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    static func map(_ status: EKAuthorizationStatus) -> PermissionStatus {
        switch status {
        case .fullAccess: return .granted
        case .notDetermined: return .notDetermined
        default: return .denied   // adding events only does not let him read the next meeting
        }
    }
}
