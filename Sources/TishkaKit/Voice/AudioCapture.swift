import AVFoundation
import IOKit
import TishkaCore

/// The microphone, as the frames the endpointer understands: 16 kHz, mono, 1024 samples each,
/// with the loudness of each (about 15 a second).
///
/// There is one of these and it runs at most one audio engine. Who records, and the half second
/// kept from before the first sound, are `VoiceFlow`'s and `Take`'s business: this only delivers.
@MainActor final class AudioCapture {
    var onFrame: (([Float], Double) -> Void)?
    /// The input device changed or went away. The microphone is closed; open it again to go on.
    var onLost: (() -> Void)?

    private let engine = Engine()
    /// Tells frames of the microphone as it is open now from stragglers of an earlier opening.
    private var opening = 0

    /// Returns once frames are on their way, or with the reason they are not.
    func open() async -> VoiceProblem? {
        if let problem = VoiceAccess.microphone() { return problem }
        if Self.isCutOff(input: InputDevice.find(nil)?.id, lidShut: Self.lidShut) {
            Log.info("voice: the lid is shut")
            return .lidShut
        }
        opening += 1
        let opening = self.opening
        // An input device that hangs would have him listen to nothing for good.
        let result = await withLimit(5) { [engine, weak self] in
            await engine.start(
                frame: { [weak self] frame, rms in
                    DispatchQueue.main.async { [weak self] in
                        MainActor.assumeIsolated { if let self, self.opening == opening { self.onFrame?(frame, rms) } }
                    }
                },
                lost: { [weak self] in
                    DispatchQueue.main.async { [weak self] in
                        MainActor.assumeIsolated { if let self, self.opening == opening { self.onLost?() } }
                    }
                })
        }
        if let result { return result }
        if self.opening == opening { close() }   // should it open after all: this waits in the same queue
        return .noMicrophone
    }

    // ponytail: a lid that is shut while he listens goes unnoticed until the next time.
    static func isCutOff(input: String?, lidShut: Bool) -> Bool { lidShut && input == "BuiltInMicrophoneDevice" }

    /// false on a Mac without a lid.
    private static var lidShut: Bool {
        let power = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard power != 0 else { return false }
        defer { IOObjectRelease(power) }
        return IORegistryEntryCreateCFProperty(power, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool ?? false
    }

    func close() {
        opening += 1
        engine.stop()
    }
}

/// The audio engine, on its own queue: opening an input device takes hundreds of milliseconds
/// (a Bluetooth one, longer) and must not hold up the main actor.
private final class Engine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "tishka.voice.microphone", qos: .userInitiated)
    // Touched on `queue` only.
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?

    func start(frame: @escaping @Sendable ([Float], Double) -> Void, lost: @escaping @Sendable () -> Void) async -> VoiceProblem? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.open(frame: frame, lost: lost)) }
        }
    }

    func stop() { queue.async { self.close() } }

    private func open(frame: @escaping @Sendable ([Float], Double) -> Void, lost: @escaping @Sendable () -> Void) -> VoiceProblem? {
        close()   // never more than one engine
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // A Mac with no input device reports a format of 0 Hz; installing a tap on it would trap.
        guard let tap = MicrophoneTap(from: format, deliver: frame) else {
            Log.error("voice: no usable input device")
            return .noMicrophone
        }
        let wanted = AVAudioFrameCount(format.sampleRate * Endpointer.frameMs / 1000)
        input.installTap(onBus: 0, bufferSize: wanted, format: format) { buffer, _ in tap.take(buffer) }
        self.engine = engine
        // Headphones plugged in, a device unplugged: the engine has stopped and its format is stale. Watched from
        // before the start: a headset changes to call mode, and with that its format, as its microphone opens.
        let id = ObjectIdentifier(engine)
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.queue.async { [weak self] in
                guard let self, self.engine.map(ObjectIdentifier.init) == id else { return }
                self.close()
                lost()
            }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            close()
            Log.error("voice: the microphone did not start")
            return .noMicrophone
        }
        return nil
    }

    private func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }
}

/// Device audio in, frames out. Runs on the engine's tap thread, one buffer at a time.
final class MicrophoneTap: @unchecked Sendable {
    private let mono: AVAudioFormat
    private let resampler: Resampler
    private let deliver: @Sendable ([Float], Double) -> Void
    private var framer = Framer()
    private var channel = 0

    /// nil for a format nothing can be read from.
    init?(from format: AVAudioFormat, deliver: @escaping @Sendable ([Float], Double) -> Void) {
        guard format.sampleRate > 0, format.channelCount > 0, format.commonFormat == .pcmFormatFloat32, !format.isInterleaved,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false),
              let resampler = Resampler(from: mono, to: Resampler.speech) else { return nil }
        self.mono = mono
        self.resampler = resampler
        self.deliver = deliver
    }

    func take(_ buffer: AVAudioPCMBuffer) {
        guard let voice = loudest(of: buffer), let converted = resampler.convert(voice), let samples = converted.floatChannelData else { return }
        for frame in framer.add(UnsafeBufferPointer(start: samples[0], count: Int(converted.frameLength))) {
            deliver(frame, Endpointer.rms(frame))
        }
    }

    /// One channel of the buffer: the one the voice is on. An audio interface has the microphone
    /// on one input and silence on the rest, so averaging would halve it, and which input it is
    /// cannot be known. It changes channel only for one that is clearly louder, so two capsules
    /// of a stereo microphone are never spliced together.
    private func loudest(of buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let channels = Int(buffer.format.channelCount), count = Int(buffer.frameLength)
        guard count > 0, let data = buffer.floatChannelData else { return nil }
        if channels == 1 { return buffer }
        let energy = (0..<channels).map { index in (0..<count).reduce(Float(0)) { $0 + data[index][$1] * data[index][$1] } }
        if channel >= channels { channel = 0 }
        if let best = energy.indices.max(by: { energy[$0] < energy[$1] }), energy[best] > 2 * energy[channel] { channel = best }
        guard let voice = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength), let samples = voice.floatChannelData else { return nil }
        samples[0].update(from: data[channel], count: count)
        voice.frameLength = buffer.frameLength
        return voice
    }
}
