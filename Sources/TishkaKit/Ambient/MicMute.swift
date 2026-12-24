import CoreAudio
import Foundation
import TishkaCore

/// Mutes the microphone for every app, and unmutes it.
///
/// It works on whichever device is the default input at that moment, and a mute goes with the user from one to the
/// next: muted before, muted after, whoever did it. What counts is what happens to the one in use. One that he only
/// finds muted, at launch or when it comes into use, may have been so for years: that says nothing of the next.
/// The system tells him of every change; nothing runs until then.
@MainActor
public final class MicMute {
    /// Something to tell the user, who has not called `toggle()`: another hand has undone their mute, or another microphone
    /// is not what the one before was. What else another hand does with the switch it knows itself.
    public var onChange: (@MainActor () -> Void)?

    private let memoryFile: URL?
    private let find: (String?) -> (any Microphone)?

    /// The microphone in use, and how he last saw it.
    private var used: String?, left = MicState.unavailable
    /// The user is muted, and the next one is to be too.
    private var muted: Bool
    /// He was asked for that, or has said that he goes along with it. This is kept for the next launch, and so is the
    /// level of each one he has muted, until it has been seen live again.
    private var asked: Bool { didSet { save() } }
    private var levels: [String: Double] { didSet { save() } }
    /// What the user takes the one in use to be.
    private var told = MicState.on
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
    init(memoryFile: URL?, find: @escaping (String?) -> (any Microphone)?) {
        self.memoryFile = memoryFile
        self.find = find
        let memory = AmbientMemory.load(memoryFile)
        levels = memory.mutedMics ?? [:]
        asked = memory.micMuted ?? !levels.isEmpty   // a version before kept only the levels
        muted = asked
    }

    private func save() { AmbientMemory.update(memoryFile) { $0.mutedMics = levels; $0.micMuted = asked } }

    private func listen() {
        InputDevice.onChange({ [weak self] in self?.deviceChanged() }, list: { [weak self] in self?.rang() })
        start()
    }

    func start() {
        if find(nil)?.reading.state == .muted { told = .muted }
        deviceChanged()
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
        (used, left) = (mic.id, set(mic, muted: before == .on))
        if before == .muted { (muted, asked) = (false, false); release() } else if left == .muted { (muted, asked) = (true, true) }
        told = now
        if left == before { settle() }   // it refused, or needs a moment
        return left == before && before == .on ? .unavailable : left
    }

    // MARK: From one microphone to the next

    /// Another one came into use.
    func deviceChanged() {
        if settling == nil { look() }   // the last word of the one before may still be on its way
        follow()
        settle()
    }

    /// One was plugged in or pulled out, or one that was ever in use has been muted, unmuted, turned up or down.
    func rang() {
        // While it settles that may be the device itself, or what he has just set: `settled()` sees to it.
        guard settling == nil else { return }
        let his = asked
        look()
        if !muted { release() }
        if his { tell() } else { told = now }   // a key held down to talk, in another program, rings twice every time
    }

    /// Whoever has muted the one in use, or unmuted it, did so for the user.
    private func look() {
        guard let state = used.flatMap(find)?.reading.state, state != .unavailable, state != left else { return }
        left = state
        muted = state == .muted
        if !muted { asked = false }
    }

    /// An app may use another one than the default: whatever he has muted is to be heard again, as soon as it is there.
    private func release() { for id in levels.keys { if let mic = find(id) { _ = set(mic, muted: false) } } }

    /// The one in use becomes what the one before was. If another hand has muted it already it stays so: that may be meant.
    private func follow() {
        let mic = find(nil)
        mic?.watch { [weak self] in self?.rang() }
        used = mic?.id
        if !muted { release() }
        guard let mic else { return }
        left = mic.reading.state
        guard muted, left == .on || levels[mic.id] != nil else { return }
        if !asked { (asked, told) = (true, .on) }   // another hand muted the one before: nobody expects this of him, so he says it
        left = set(mic, muted: true)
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
        settling = nil
        // The user pressed, and only now it shows.
        if left == .on, let used, levels[used] != nil, find(used)?.reading.state == .muted { (muted, asked) = (true, true) }
        follow()
        tell()
    }

    /// The one in use, as far as the user cares: that it is live is news only if he thinks he is muted.
    private var now: MicState { left == .muted ? .muted : muted ? .unavailable : .on }

    private func tell() {
        guard used != nil, now != told else { return }
        told = now
        onChange?()
    }

    /// - Returns: its state now, which need not be what was asked for.
    private func set(_ mic: any Microphone, muted: Bool) -> MicState {
        let before = mic.reading
        if before.state == (muted ? .on : .muted), let change = before.toggled(savedLevel: levels[mic.id]) {
            if muted { levels[mic.id] = before.level ?? 1 }   // first: should he be gone in the middle of this, the level is still known
            mic.apply(change)
        }
        let after = mic.reading.state
        if !muted, after == .on { levels[mic.id] = nil }
        return after
    }
}

/// A microphone's mute switch and level: a real one, or one made up for a test, for none may touch the real ones.
protocol Microphone {
    /// Stays the same from one connection to the next.
    var id: String { get }
    var reading: MicReading { get }
    func apply(_ change: MicReading.Change)
    /// Rings a moment after its switch or its level was changed, by whoever. Asked for again, it still rings once.
    @MainActor func watch(_ ring: @escaping @MainActor () -> Void)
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

    /// Rings when another device becomes the default input; `list`, when one is plugged in or pulled out.
    @MainActor static func onChange(_ ring: @escaping @MainActor () -> Void, list: @escaping @MainActor () -> Void) {
        listen(AudioObjectID(kAudioObjectSystemObject), system(kAudioHardwarePropertyDefaultInputDevice), ring)
        listen(AudioObjectID(kAudioObjectSystemObject), system(kAudioHardwarePropertyDevices), list)
    }

    @MainActor func watch(_ ring: @escaping @MainActor () -> Void) {
        for selector in [kAudioDevicePropertyMute, kAudioDevicePropertyVolumeScalar] {
            for element in elements(selector) { Self.listen(device, address(selector, element), ring) }
        }
    }

    /// Whose bells he has, by object, selector and element. They ring for as long as the app runs.
    // ponytail: not past a crash of coreaudiod, which forgets them; then a mute stays with its microphone until the next
    // launch. kAudioHardwarePropertyServiceRestarted tells when to ask for them again.
    @MainActor private static var bells: Set<[UInt32]> = []

    @MainActor private static func listen(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ ring: @escaping @MainActor () -> Void) {
        guard bells.insert([object, address.mSelector, address.mElement]).inserted else { return }
        var address = address
        let status = AudioObjectAddPropertyListenerBlock(object, &address, .main) { _, _ in MainActor.assumeIsolated { ring() } }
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
