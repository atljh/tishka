import AVFoundation
import EventKit
import Foundation
import notify
import Speech
import Testing
import TishkaCore
@testable import TishkaKit

/// Statuses are read; nothing is ever asked for. `request` is not called anywhere in the tests:
/// it would put a system prompt in front of whoever is using this Mac.
@MainActor @Suite struct PermissionsTests {
    @Test func whatNeedsAUsageTextIsUnavailableOutsideTheAppBundle() {
        // The test runner has no Info.plist of ours. Asking without the usage text gets a process killed, so the answer is "cannot ask".
        for permission in [Permission.microphone, .speech, .camera, .calendar, .automation] {
            #expect(Permissions.status(permission) == .unavailable, "\(permission)")
        }
    }

    @Test func accessibilityAndScreenRecordingNeedNoUsageTextAndAreNeverCalledDenied() {
        // macOS does not say whether the user refused these two or was never asked.
        for permission in [Permission.accessibility, .screen] {
            #expect([.granted, .notDetermined].contains(Permissions.status(permission)), "\(permission)")
        }
    }

    @Test func eachPermissionNamesTheUsageTextItNeeds() {
        #expect(Permissions.usageKey(.microphone) == "NSMicrophoneUsageDescription")
        #expect(Permissions.usageKey(.speech) == "NSSpeechRecognitionUsageDescription")
        #expect(Permissions.usageKey(.camera) == "NSCameraUsageDescription")
        #expect(Permissions.usageKey(.calendar) == "NSCalendarsFullAccessUsageDescription")
        #expect(Permissions.usageKey(.automation) == "NSAppleEventsUsageDescription")
        #expect(Permissions.usageKey(.accessibility) == nil)
        #expect(Permissions.usageKey(.screen) == nil)
    }

    @Test(arguments: [
        (Permission.microphone, "Privacy_Microphone"), (.speech, "Privacy_SpeechRecognition"),
        (.accessibility, "Privacy_Accessibility"), (.screen, "Privacy_ScreenCapture"),
        (.calendar, "Privacy_Calendars"), (.camera, "Privacy_Camera"), (.automation, "Privacy_Automation"),
    ])
    func eachPermissionOpensItsOwnPane(permission: Permission, anchor: String) {
        #expect(Permissions.settingsURL(permission).absoluteString == "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
    }

    @Test func theSystemsAnswersBecomeOurFour() {
        #expect(Permissions.map(AVAuthorizationStatus.authorized) == .granted)
        #expect(Permissions.map(AVAuthorizationStatus.notDetermined) == .notDetermined)
        #expect(Permissions.map(AVAuthorizationStatus.denied) == .denied)
        #expect(Permissions.map(AVAuthorizationStatus.restricted) == .denied)

        #expect(Permissions.map(SFSpeechRecognizerAuthorizationStatus.authorized) == .granted)
        #expect(Permissions.map(SFSpeechRecognizerAuthorizationStatus.notDetermined) == .notDetermined)
        #expect(Permissions.map(SFSpeechRecognizerAuthorizationStatus.denied) == .denied)
        #expect(Permissions.map(SFSpeechRecognizerAuthorizationStatus.restricted) == .denied)

        #expect(Permissions.map(EKAuthorizationStatus.fullAccess) == .granted)
        #expect(Permissions.map(EKAuthorizationStatus.notDetermined) == .notDetermined)
        #expect(Permissions.map(EKAuthorizationStatus.denied) == .denied)
        #expect(Permissions.map(EKAuthorizationStatus.restricted) == .denied)
        #expect(Permissions.map(EKAuthorizationStatus.writeOnly) == .denied)   // he has to read the calendar
    }

    @Test func automationIsAnsweredPerRunningPlayer() {
        #expect(Permissions.automation([]) == nil)                 // no player runs: macOS has nothing to say
        #expect(Permissions.automation([0]) == .granted)
        #expect(Permissions.automation([-1743]) == .denied)        // errAEEventNotPermitted
        #expect(Permissions.automation([-1744]) == .notDetermined) // errAEEventWouldRequireUserConsent
        #expect(Permissions.automation([-600]) == .notDetermined)  // the player quit a moment ago
        #expect(Permissions.automation([-1743, 0]) == .granted)    // one player allowed is enough to show a song
        #expect(Permissions.automation([-1743, -1744]) == .notDetermined)   // one refused, one never asked: a prompt can still appear
    }

    /// What a click on a permission row does, with the system replaced by a script.
    private func allowing(_ before: PermissionStatus, answer: PermissionStatus = .notDetermined) async -> [String] {
        var steps: [String] = []
        await Permissions.allow(.microphone, status: { _ in before },
                                request: { _ in steps.append("ask"); return answer },
                                openSettings: { _ in steps.append("settings") })
        return steps
    }

    @Test func aPermissionNeverAskedForRaisesThePromptAndThePromptIsEnough() async {
        #expect(await allowing(.notDetermined, answer: .granted) == ["ask"])
        #expect(await allowing(.notDetermined, answer: .denied) == ["ask"])   // "no" was just said: do not push Settings at them
    }

    @Test func aPromptThatCannotBeAnsweredInPlaceIsFollowedBySettings() async {
        // Accessibility and Screen Recording: asking only adds Tishka to the list in System Settings.
        #expect(await allowing(.notDetermined, answer: .notDetermined) == ["ask", "settings"])
    }

    @Test func aRefusedPermissionGoesStraightToSettings() async {
        #expect(await allowing(.denied) == ["settings"])
    }

    @Test func nothingHappensForWhatIsGrantedOrCannotBeAsked() async {
        #expect(await allowing(.granted) == [])
        #expect(await allowing(.unavailable) == [])
    }

    @Test func theSetupCardOpensAccessibilityFirstThenTheScreen() {
        #expect(Permissions.firstMissing(SetupState(accessibility: false, screen: false)) == .accessibility)
        #expect(Permissions.firstMissing(SetupState(accessibility: false, screen: true)) == .accessibility)
        #expect(Permissions.firstMissing(SetupState(accessibility: true, screen: false)) == .screen)
        #expect(Permissions.firstMissing(SetupState(accessibility: true, screen: true)) == nil)
    }

    /// Since macOS 27.3 there is no switch to flip, and the button offered first does not do: he has to name the right one as it is written there.
    @Test func theButtonThatLetsHimUseTheWholeMacIsNamedByTheSystem() throws {
        guard #available(macOS 27.3, *) else { return #expect(Permissions.wholeMac == nil) }
        let name = try #require(Permissions.wholeMac)
        #expect(name.count > 3 && !name.contains("_") && name != "Choose Apps")
        #expect(Permissions.setup().wholeMac == name && MenuState(reading: Settings()).wholeMac == name)
    }

    @Test func aWatchHearsTheSystemsNotificationUntilItIsLetGo() async throws {
        // A name of our own: posting the real one would poke every app that listens for privacy changes.
        let name = "app.tishka.tests.\(UUID().uuidString)"
        var heard = 0
        var watch: PermissionWatch? = Permissions.watch(notification: name) { heard += 1 }
        notify_post(name)
        for _ in 0..<200 where heard == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(heard == 1)

        _ = watch
        watch = nil
        notify_post(name)
        try await Task.sleep(for: .milliseconds(150))
        #expect(heard == 1)
    }
}
