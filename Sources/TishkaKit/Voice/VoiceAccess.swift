import AVFoundation
import Carbon.HIToolbox
import CoreGraphics
import Speech
import TishkaCore

/// What stands between Tishka and the microphone, the recogniser or the keyboard. It only reads
/// what was already decided: asking is `Permissions`', and nothing here ever shows a prompt.
enum VoiceAccess {
    // The Info.plist keys voice needs. A process that touches the microphone or the recogniser
    // without its key is killed by the system, so a bare binary is told apart before anything else.
    static let microphoneUsage = "NSMicrophoneUsageDescription"
    static let speechUsage = "NSSpeechRecognitionUsageDescription"

    static func microphone() -> VoiceProblem? {
        guard Bundle.main.object(forInfoDictionaryKey: microphoneUsage) != nil else { return .needsAppBundle }
        return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized ? nil : .microphone
    }

    static func speech() -> VoiceProblem? {
        guard Bundle.main.object(forInfoDictionaryKey: speechUsage) != nil else { return .needsAppBundle }
        return SFSpeechRecognizer.authorizationStatus() == .authorized ? nil : .speechRecognition
    }

    /// Typing into another app: a password field takes nothing from anyone, and pressing ⌘V
    /// needs Accessibility.
    static func typing() -> VoiceProblem? {
        if IsSecureEventInputEnabled() { return .secureInput }
        return CGPreflightPostEventAccess() ? nil : .accessibility
    }
}
