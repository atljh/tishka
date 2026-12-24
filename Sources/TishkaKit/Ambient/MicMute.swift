import CoreAudio
import Foundation
import TishkaCore

/// Mutes the microphone for every app, and unmutes it.
///
/// It works on whichever device is the default input at that moment, and reads the device each
/// time it is asked: the state always describes the microphone in use now, also right after
/// another one was plugged in, with nothing listening in between.
@MainActor
public final class MicMute {
    private let memoryFile: URL?

    /// Opens nothing and listens to nothing: the microphone is only ever asked about its switch and level.
    public init() {
        memoryFile = AmbientMemory.file
        // CoreAudio takes some 40 ms to answer a process's first question and well under one
        // after that. The first is asked here, off the main thread, so the first press of the
        // shortcut does not wait for it.
        Task.detached(priority: .utility) { _ = InputDevice.current }
    }

    /// - Parameter memoryFile: where the level of a microphone without a mute switch is remembered.
    init(memoryFile: URL?) { self.memoryFile = memoryFile }

    /// The default input device's state right now.
    public var state: MicState { InputDevice.current?.reading.state ?? .unavailable }

    /// Mute, or unmute. Returns the state afterwards; `.unavailable` when this microphone cannot be muted.
    public func toggle() -> MicState {
        guard let device = InputDevice.current else { return .unavailable }
        let before = device.reading
        guard let change = before.toggled(savedLevel: AmbientMemory.load(memoryFile).micLevel) else { return .unavailable }
        if let level = change.remember { AmbientMemory.update(memoryFile) { $0.micLevel = level } }
        device.apply(change)
        let after = device.reading.state
        return after == before.state ? .unavailable : after   // the device refused
    }
}

/// An input device's mute switch and level.
struct InputDevice {
    let id: AudioDeviceID

    /// The default input device. nil: there is none.
    static var current: InputDevice? {
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return status == noErr && id != AudioDeviceID(kAudioObjectUnknown) ? InputDevice(id: id) : nil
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
            return AudioObjectHasProperty(id, &address) && AudioObjectIsPropertySettable(id, &address, &answer) == noErr && answer.boolValue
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
        let status = withUnsafeMutableBytes(of: &value) { AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0.baseAddress!) }
        return status == noErr ? value : nil
    }

    private func set<Value>(_ selector: AudioObjectPropertySelector, _ element: AudioObjectPropertyElement, _ value: Value) {
        var address = self.address(selector, element)
        let status = withUnsafeBytes(of: value) { AudioObjectSetPropertyData(id, &address, 0, nil, UInt32($0.count), $0.baseAddress!) }
        if status != noErr { Log.error("mic: the input device refused a change (\(status))") }
    }
}
