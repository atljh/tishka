import AppKit
import TishkaCore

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
        try await Self.onScreen { try ScreenReader.text(in: $0) }
    }

    func screenCodes() async throws -> [String] {
        try await Self.onScreen { try ScreenReader.codes(in: $0) }
    }

    /// Every pixel of the main display, read off the main thread. The picture never leaves this function.
    private nonisolated static func onScreen(_ read: @Sendable (CGImage) throws -> [String]) async throws -> [String] {
        try read(try await ScreenCapture.image(longEdge: nil))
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
    // ponytail: a cancel in the instant before it runs is missed; then it ends by itself, AppleScript after two minutes at the latest.
    @discardableResult
    nonisolated static func run(_ tool: String, _ arguments: [String], fine: Set<Int32> = [0]) async throws -> String {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let output = Pipe()
                    process.standardOutput = output
                    do {
                        try process.run()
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
            if process.isRunning { process.terminate() }
        }
    }
}
