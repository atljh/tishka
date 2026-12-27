import AVFoundation
import TishkaCore

extension ChimeSynth {
    static func buffer(_ chime: Chime) -> AVAudioPCMBuffer? {
        let samples = samples(chime)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return buffer
    }
}

/// Plays the island's chimes. The sounds are synthesised once; the audio engine exists only
/// while one is playing, so nothing holds the output device at rest. Whether sound effects are on
/// is the island's decision: it asks for a chime only then.
///
/// All of it happens on a queue of its own: opening the output device takes tens of milliseconds, over Bluetooth
/// far more, and a chime comes at the very moment the card begins to move.
public final class Chimes: @unchecked Sendable {
    private let queue = DispatchQueue(label: "tishka.chimes")
    private let makeEngine: @Sendable () -> AVAudioEngine
    // The rest is touched on the queue only.
    private var buffers: [Chime: AVAudioPCMBuffer] = [:]
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var playing = 0

    public convenience init() { self.init(engine: { AVAudioEngine() }) }

    /// - Parameter engine: makes an engine that has not been started. Tests bring one that opens no device.
    init(engine: @escaping @Sendable () -> AVAudioEngine) { makeEngine = engine }

    public func play(_ chime: Chime) {
        queue.async { self.start(chime) }
    }

    private func start(_ chime: Chime) {
        guard let buffer = buffers[chime] ?? ChimeSynth.buffer(chime) else { return }
        buffers[chime] = buffer
        // An engine stopped under a chime (the output device changed) plays nothing more: start afresh.
        if let engine, !engine.isRunning { release() }
        guard let player = running(for: buffer.format), let engine else { return }
        let id = ObjectIdentifier(engine)
        playing += 1
        player.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.queue.async { self?.finished(id) }
        }
        player.play()
    }

    /// A started engine with a player on it. Made afresh after every silence: that way it always
    /// plays to the output device of the moment. Only the output side is touched, never the input
    /// node, which would ask for the microphone.
    private func running(for format: AVAudioFormat) -> AVAudioPlayerNode? {
        if let player { return player }
        let engine = makeEngine(), player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        do {
            try engine.start()
        } catch {
            Log.error("chimes: the audio engine did not start: \(error.localizedDescription)")
            return nil
        }
        self.engine = engine
        self.player = player
        return player
    }

    private func finished(_ id: ObjectIdentifier) {
        // A chime of an engine already given up does not count against the one playing now.
        guard let engine, ObjectIdentifier(engine) == id else { return }
        playing -= 1
        if playing <= 0 { release() }
    }

    private func release() {
        engine?.stop()
        engine = nil
        player = nil
        playing = 0
    }
}
