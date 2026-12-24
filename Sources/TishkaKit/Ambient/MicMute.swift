import CoreAudio
import Foundation
import TishkaCore

/// Mutes the microphone for every app, and unmutes it.
///
/// It works on whichever device is the default input at that moment, and a mute goes with the user from one to the
/// next: muted before, muted after. The system tells when another one comes into use; nothing runs until then.
@MainActor
public final class MicMute {
    /// Another microphone came into use, and with it `state` changed: it would not be muted, or somebody else had muted it.
    public var onChange: (@MainActor () -> Void)?

    private let memoryFile: URL?
    private let find: (String?) -> (any Microphone)?

    /// The microphone in use, and how he left it.
    private var used: String?, left = MicState.unavailable
    /// What the next one is to be, and what the user believes this one is.
    private var muted = false, told = false
    private var settling: Task<Void, Never>?

    public convenience init() {
        self.init(memoryFile: AmbientMemory.file, find: InputDevice.find)
        // CoreAudio takes some 40 ms to answer a process's first question and well under one
        // after that. The first is asked here, off the main thread, so the first press of the
        // shortcut does not wait for it.
        Task.detached(priority: .utility) { [weak self] in
            _ = InputDevice.find(nil)
            await self?.listen()
        }
    }

    /// - Parameters:
    ///   - memoryFile: where he keeps which microphones he has muted, and the level each had.
    ///   - find: a microphone by its id; nil asks for the one in use.
    init(memoryFile: URL?, find: @escaping (String?) -> (any Microphone)?) { self.memoryFile = memoryFile; self.find = find }

    private func listen() {
        InputDevice.onChange { [weak self] in self?.deviceChanged() }
        start()
    }

    func start() {
        used = find(nil)?.id
        look()
    }

    /// The state of the microphone in use right now. `.unavailable` also when it has a switch and did not obey it.
    public var state: MicState {
        guard let mic = find(nil) else { return .unavailable }
        let state = mic.reading.state
        return state == .on && muted && left == .on && mic.id == used ? .unavailable : state
    }

    /// Mute, or unmute. Returns the state afterwards; `.unavailable` when this microphone cannot be muted.
    public func toggle() -> MicState {
        guard let mic = find(nil) else { return .unavailable }
        let before = mic.reading.state
        guard before != .unavailable else { return .unavailable }
        (used, left) = (mic.id, set(mic, muted: before == .on))
        muted = before == .on && left == .muted
        told = left == .muted
        // An app may use another one than the default: whatever he has muted is to be heard again.
        if left == .on, before == .muted { for id in AmbientMemory.load(memoryFile).mutedMics.keys { find(id).map { _ = set($0, muted: false) } } }
        if left == before { settle() }
        return left == before && before == .on ? .unavailable : left   // it refused, or needs a moment
    }

    // MARK: From one microphone to the next

    func deviceChanged() {
        look()
        follow()
        settle()
    }

    /// Somebody else may have muted or unmuted the one before since. One that was pulled out no longer tells.
    // ponytail: then it counts as he last saw it. Listen to its own switch as well, should that ever matter.
    private func look() {
        guard let now = used.flatMap(find)?.reading.state, now != .unavailable, now != left else { return }
        left = now
        muted = now == .muted
        told = muted
    }

    /// The one in use becomes what the one before was. If somebody else has muted it, it stays muted: that may be meant.
    private func follow() {
        let mic = find(nil)
        used = mic?.id
        guard let mic else { return }
        left = muted || AmbientMemory.load(memoryFile).mutedMics[mic.id] != nil ? set(mic, muted: muted) : mic.reading.state
        if left == .muted { muted = true }
    }

    private func settle() {
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.settled() }
        }
    }

    /// Once more, a moment later: CoreAudio says itself that a change may take a while to show, and one that has just
    /// been connected may still be setting its own level.
    func settled() {
        follow()
        guard used != nil, told != (left == .muted) else { return }
        told = left == .muted
        onChange?()
    }

    /// - Returns: its state now, which need not be what was asked for.
    private func set(_ mic: any Microphone, muted: Bool) -> MicState {
        func remember(_ level: Double?) { AmbientMemory.update(memoryFile) { $0.mutedMics[mic.id] = level } }
        let before = mic.reading
        if before.state == (muted ? .on : .muted), let change = before.toggled(savedLevel: AmbientMemory.load(memoryFile).mutedMics[mic.id]) {
            if muted { remember(before.level ?? 1) }   // first: should he be gone in the middle of this, the level is still known
            mic.apply(change)
        }
        let after = mic.reading.state
        if after != .muted { remember(nil) }
        return after
    }
}

/// A microphone's mute switch and level: a real one, or one made up for a test, for none may touch the real ones.
protocol Microphone {
    /// Stays the same from one connection to the next.
    var id: String { get }
    var reading: MicReading { get }
    func apply(_ change: MicReading.Change)
}

struct InputDevice: Microphone {
    let device: AudioDeviceID

    /// - Parameter id: nil asks for the default input device.
    static func find(_ id: String?) -> (any Microphone)? {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = system(id == nil ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyTranslateUIDToDevice)
        var name = id as CFString?
        let status = withUnsafeBytes(of: &name) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, id == nil ? 0 : UInt32($0.count), $0.baseAddress, &size, &device)
        }
        return status == noErr && device != AudioDeviceID(kAudioObjectUnknown) ? InputDevice(device: device) : nil
    }

    /// Rings when another device becomes the default input. For as long as the app runs.
    @MainActor static func onChange(_ ring: @escaping @MainActor () -> Void) {
        var address = system(kAudioHardwarePropertyDefaultInputDevice)
        let status = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { _, _ in MainActor.assumeIsolated { ring() } }
        if status != noErr { Log.error("mic: cannot watch the input device (\(status))") }
    }

    private static func system(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    var id: String {
        var address = Self.system(kAudioDevicePropertyDeviceUID)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr, let name else { return "\(device)" }
        return name.takeRetainedValue() as String
    }

    var reading: MicReading {
        let mutes = elements(kAudioDevicePropertyMute).compactMap { get(kAudioDevicePropertyMute, $0, UInt32(0)) }
        let levels = elements(kAudioDevicePropertyVolumeScalar).compactMap { get(kAudioDevicePropertyVolumeScalar, $0, Float32(0)) }
        // Muted means every channel is; the level is the loudest channel's, so zero means all are down.
        return MicReading(muted: mutes.isEmpty ? nil : mutes.allSatisfy { $0 != 0 }, level: levels.max().map(Double.init))
    }

    func apply(_ change: MicReading.Change) {
        if let muted = change.muted {
            for element in elements(kAudioDevicePropertyMute) { set(kAudioDevicePropertyMute, element, UInt32(muted ? 1 : 0)) }
        }
        if let level = change.level {
            for element in elements(kAudioDevicePropertyVolumeScalar) { set(kAudioDevicePropertyVolumeScalar, element, Float32(level)) }
        }
    }

    /// Where a control exists and can be set: on the device as a whole, else on its channels.
    // ponytail: the first two channels. A microphone with more that has only per-channel controls
    // keeps the rest live; read the channel count from its stream configuration if one turns up.
    private func elements(_ selector: AudioObjectPropertySelector) -> [AudioObjectPropertyElement] {
        func settable(_ element: AudioObjectPropertyElement) -> Bool {
            var address = self.address(selector, element)
            var answer: DarwinBoolean = false
            return AudioObjectHasProperty(device, &address) && AudioObjectIsPropertySettable(device, &address, &answer) == noErr && answer.boolValue
        }
        if settable(kAudioObjectPropertyElementMain) { return [kAudioObjectPropertyElementMain] }
        return [1, 2].filter(settable)
    }

    private func address(_ selector: AudioObjectPropertySelector, _ element: AudioObjectPropertyElement) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeInput, mElement: element)
    }

    private func get<Value>(_ selector: AudioObjectPropertySelector, _ element: AudioObjectPropertyElement, _ zero: Value) -> Value? {
        var address = self.address(selector, element)
        var value = zero
        var size = UInt32(MemoryLayout<Value>.size)
        let status = withUnsafeMutableBytes(of: &value) { AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0.baseAddress!) }
        return status == noErr ? value : nil
    }

    private func set<Value>(_ selector: AudioObjectPropertySelector, _ element: AudioObjectPropertyElement, _ value: Value) {
        var address = self.address(selector, element)
        let status = withUnsafeBytes(of: value) { AudioObjectSetPropertyData(device, &address, 0, nil, UInt32($0.count), $0.baseAddress!) }
        if status != noErr { Log.error("mic: the input device refused a change (\(status))") }
    }
}
