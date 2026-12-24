import AppKit
import CoreServices
import TishkaCore

/// Asking a player what it holds, and telling it what to do: the two things that take Apple
/// events, and with them the user's consent ("Automation"), given once per player.
///
/// The events are built here instead of compiled from AppleScript text: sending one is safe on
/// any thread and takes its own time limit, which `NSAppleScript` (main thread only, two minutes)
/// does not offer. Each goes to the player's running process, so nothing is ever launched, and
/// waits at most two seconds for its answer on a queue of its own.
enum PlayerLink {
    /// The Info.plist text macOS shows when it asks for that consent. Without it the system
    /// refuses the events (and may end the process), so none is sent.
    static let usageKey = "NSAppleEventsUsageDescription"
    static var allowed: Bool { Bundle.main.object(forInfoDictionaryKey: usageKey) != nil }

    /// The player's process. nil: it is not running.
    @MainActor static func process(of player: MusicPlayer) -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).first?.processIdentifier
    }

    /// What the player holds: a track, or nothing (`.some(nil)`: it is stopped). nil: it could not be asked.
    /// - Parameter asking: false never brings up the consent question; without consent already
    ///   given, nothing is sent. true is for what the user asked for themselves.
    static func read(_ player: MusicPlayer, in process: pid_t, asking: Bool) async -> Track?? {
        guard allowed else { return nil }
        return await onQueue {
            guard asking || consented(process) else { return nil }
            guard let state = send(get(property("pPlS"), from: process))?.enumCodeValue else { return nil }
            guard let word = stateWords[state] else { return .some(nil) }
            let track = property("pTrk")
            return .some(player.track(state: word, name: send(get(property("pnam", of: track), from: process))?.stringValue,
                                      artist: send(get(property("pArt", of: track), from: process))?.stringValue))
        }
    }

    /// - Returns: false when the player could not be told.
    @discardableResult
    static func send(_ command: MusicCommand, to player: MusicPlayer, in process: pid_t) async -> Bool {
        guard allowed else { return false }
        return await onQueue { send(event(command, for: player, to: process)) != nil }
    }

    // MARK: The events

    /// The words both players' scripting dictionaries use, as their four-letter codes.
    static let suites: [MusicPlayer: String] = [.spotify: "spfy", .music: "hook"]
    static let commands: [MusicCommand: String] = [.play: "Play", .pause: "Paus", .playPause: "PlPs", .next: "Next", .previous: "Prev"]
    static let stateWords = [code("kPSP"): "playing", code("kPSp"): "paused"]

    static func code(_ letters: String) -> FourCharCode { letters.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }

    static func event(_ command: MusicCommand, for player: MusicPlayer, to process: pid_t) -> NSAppleEventDescriptor {
        event(code(suites[player] ?? ""), code(commands[command] ?? ""), to: process)
    }

    /// "get" of one property.
    static func get(_ object: NSAppleEventDescriptor, from process: pid_t) -> NSAppleEventDescriptor {
        let event = event(AEEventClass(kAECoreSuite), AEEventID(kAEGetData), to: process)
        event.setParam(object, forKeyword: keyDirectObject)
        return event
    }

    /// A property of the application, or of another of its properties ("name of current track").
    static func property(_ letters: String, of container: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: typeProperty), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(letters)), forKeyword: AEKeyword(keyAEKeyData))
        return record.coerce(toDescriptorType: typeObjectSpecifier) ?? record
    }

    private static func event(_ eventClass: AEEventClass, _ eventID: AEEventID, to process: pid_t) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(eventClass: eventClass, eventID: eventID, targetDescriptor: NSAppleEventDescriptor(processIdentifier: process),
                               returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    // MARK: Sending

    private static let queue = DispatchQueue(label: "tishka.player-link", qos: .userInitiated)

    private static func onQueue<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in queue.async { continuation.resume(returning: work()) } }
    }

    /// Whether the user has already allowed commanding this process. Asks the system, never the user.
    private static func consented(_ process: pid_t) -> Bool {
        let address = NSAppleEventDescriptor(processIdentifier: process)
        return withExtendedLifetime(address) {   // `aeDesc` points into it
            guard let target = address.aeDesc else { return false }
            return AEDeterminePermissionToAutomateTarget(target, typeWildCard, typeWildCard, false) == noErr
        }
    }

    /// The answer's value (the answer itself when it carries none). nil: refused, failed, or late.
    private static func send(_ event: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
        do {
            let reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 2)
            let failure = reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value ?? 0
            guard failure == 0 else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(failure)) }
            return reply.paramDescriptor(forKeyword: keyDirectObject) ?? reply
        } catch {
            Log.error("music: a player did not answer (\((error as NSError).code))")
            return nil
        }
    }
}
