import AppKit
import TishkaCore
import os

/// What the quick Mac commands do to the system, one call each. `HandsEngine` decides when, asks
/// first where it matters and words the reply; nothing here runs on the main thread for long.
@MainActor final class MacCommands: MacSystem {
    private let input: NativeInput

    init(input: NativeInput) { self.input = input }

    var userName: String { NSUserName() }
    var ownPID: Int32 { getpid() }

    /// ⌃⌘Q, the system's own shortcut: there is no public call that locks the screen.
    func lockScreen() async throws {
        try await input.key(KeyCombo(modifiers: [.control, .command], key: "q"), repeats: 1)
    }

    func screenText() async throws -> [String] {
        try await ScreenReader.text(in: ScreenCapture.image(longEdge: nil))
    }

    func screenCodes() async throws -> [String] {
        try await ScreenReader.codes(in: ScreenCapture.image(longEdge: nil))
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func sleepDisplay() async throws {
        try await Self.run("/usr/bin/pmset", ["displaysleepnow"])
    }

    func emptyTrash() async throws {
        try await Self.tell("Finder", "empty trash")
    }

    func setDarkMode(_ on: Bool?) async throws {
        try await Self.tell("System Events", "tell appearance preferences to set dark mode to \(on.map { $0 ? "true" : "false" } ?? "not dark mode")")
    }

    func ejectAll() async throws -> Int {
        try await Self.eject()
    }

    private nonisolated static func eject() async throws -> Int {
        let keys: Set<URLResourceKey> = [.volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey, .volumeIsLocalKey, .volumeIsRootFileSystemKey]
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? []
        var ejected = 0, busy = false
        for volume in volumes {
            guard let values = try? volume.resourceValues(forKeys: keys),
                  ejectable(root: values.volumeIsRootFileSystem, local: values.volumeIsLocal, ejects: values.volumeIsEjectable,
                            removable: values.volumeIsRemovable, inside: values.volumeIsInternal),
                  (try? volume.checkResourceIsReachable()) == true   // not gone already with another volume of the same disk
            else { continue }
            do {
                try await FileManager.default.unmountVolume(at: volume, options: [.allPartitionsAndEjectDisk, .withoutUI])
                ejected += 1
            } catch {
                busy = true
            }
        }
        if ejected == 0, busy {
            throw HandsError(tr("I couldn't eject the disk: something on it is still in use.", "Не получилось извлечь диск: что-то на нём ещё используется."))
        }
        return ejected
    }

    /// A disk someone plugged in or mounted: external drives, cards, disk images. Never the startup
    /// disk, and not network shares.
    nonisolated static func ejectable(root: Bool?, local: Bool?, ejects: Bool?, removable: Bool?, inside: Bool?) -> Bool {
        root != true && local == true && (ejects == true || removable == true || inside == false)
    }

    func setDesktopIcons(shown: Bool) async throws {
        let finder = "com.apple.finder" as CFString
        CFPreferencesSetAppValue("CreateDesktop" as CFString, shown ? kCFBooleanTrue : kCFBooleanFalse, finder)
        guard CFPreferencesAppSynchronize(finder) else { throw CocoaError(.fileWriteUnknown) }
        // Finder reads this only as it starts. Asked to end, it is started again by the system.
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder") {
            kill(running.processIdentifier, SIGTERM)
        }
    }

    /// As F11 does it: the windows go to the edges of the screen, and the next time they come back.
    func showDesktop() async throws {
        let how = NSWorkspace.OpenConfiguration()
        how.arguments = ["1"]
        how.createsNewApplicationInstance = true
        _ = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"), configuration: how)
    }

    func placeWindow(_ place: WindowPlace) async -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, let top = NSScreen.screens.first?.frame.maxY else { return false }
        // What the menu bar and the Dock leave of each screen, counted from the top as Accessibility does.
        let screens = NSScreen.screens.map { CGRect(x: $0.visibleFrame.minX, y: top - $0.visibleFrame.maxY, width: $0.visibleFrame.width, height: $0.visibleFrame.height) }
        return await offMain { [pid = app.processIdentifier] in AccessibilityReader.put(place, windowOf: pid, on: screens) }
    }

    func frontWindow() async -> Int {
        guard let app = NSWorkspace.shared.frontmostApplication else { return 0 }
        return await offMain { [pid = app.processIdentifier] in AccessibilityReader.window(of: pid).map { Int(bitPattern: CFHash($0)) } ?? 0 }
    }

    func setSound(_ sound: MacCommand.Sound) async throws -> Int? {
        func ask(_ lines: String...) async throws -> Int? {
            Int(try await Self.run("/usr/bin/osascript", (lines + ["output volume of (get volume settings)"]).flatMap { ["-e", $0] }).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard let now = try await ask() else { return nil }   // it says "missing value"
        return switch sound {
        case .louder: try await ask("set volume output volume \(min(now + 12, 100)) without output muted")
        case .quieter: try await ask("set volume output volume \(max(now - 12, 0)) without output muted")
        case .level(let level): try await ask("set volume output volume \(level) without output muted")
        case .off: try await ask("set volume with output muted")
        case .on: try await ask("set volume without output muted")
        }
    }

    func listeners(on port: Int) async throws -> [PortListener] {
        // lsof ends with 1 when nobody listens there.
        PortListener.parse(try await Self.run("/usr/sbin/lsof", ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-FpcL"], fine: [0, 1]))
    }

    func terminate(_ pid: Int32) {
        kill(pid, SIGTERM)
    }

    // MARK: - System tools

    /// One line of AppleScript to another app. macOS asks the user once per app whether Tishka may.
    private nonisolated static func tell(_ app: String, _ what: String) async throws {
        // Without its usage string macOS turns the request down without ever asking the user.
        guard Bundle.main.object(forInfoDictionaryKey: "NSAppleEventsUsageDescription") != nil else {
            throw HandsError(tr("That needs the \(AppInfo.name) app itself: a bare binary may not send commands to other apps.",
                                "Для этого нужно само приложение \(AppInfo.name): отдельный исполняемый файл не может управлять другими приложениями."))
        }
        try await run("/usr/bin/osascript", ["-e", "tell application \"\(app)\" to \(what)"])
    }

    /// Runs a system tool off the main thread and returns what it printed. When the task is cancelled it is ended: what it
    /// has already asked of another app goes on, only nobody waits for that any more.
    @discardableResult
    nonisolated static func run(_ tool: String, _ arguments: [String], fine: Set<Int32> = [0]) async throws -> String {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let stopped = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let output = Pipe()
                    process.standardOutput = output
                    do {
                        try process.run()
                        // The stop may have come while it was being started, and found nothing to end.
                        if stopped.withLock({ $0 }) { process.terminate() }
                        let printed = output.fileHandleForReading.readDataToEndOfFile()
                        process.waitUntilExit()
                        guard fine.contains(process.terminationStatus) else { throw CocoaError(.executableLoad) }
                        continuation.resume(returning: String(decoding: printed, as: UTF8.self))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            stopped.withLock { $0 = true }
            if process.isRunning { process.terminate() }
        }
    }
}
