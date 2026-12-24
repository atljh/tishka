import AVFoundation
import TishkaCore

/// Converts a stream of audio buffers from one format to another. The converter's state is
/// kept between calls, so a change of sample rate does not click at every buffer's edge.
final class Resampler: @unchecked Sendable {   // one user at a time: the microphone's tap, or one recogniser
    /// What frames are in: 16 kHz, mono, Float32.
    static let speech = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Endpointer.sampleRate, channels: 1, interleaved: false)!

    private let converter: AVAudioConverter?
    private let output: AVAudioFormat

    init?(from input: AVAudioFormat, to output: AVAudioFormat) {
        self.output = output
        if input == output {
            converter = nil
        } else if let converter = AVAudioConverter(from: input, to: output) {
            self.converter = converter
        } else {
            return nil
        }
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let converter else { return buffer }
        let frames = (Double(buffer.frameLength) * output.sampleRate / buffer.format.sampleRate).rounded(.up)
        guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(frames) + 64) else { return nil }
        let input = Once(buffer)
        var error: NSError?
        let status = converter.convert(to: converted, error: &error) { _, status in
            let buffer = input.take()
            status.pointee = buffer == nil ? .noDataNow : .haveData   // "no more for now", never "the end"
            return buffer
        }
        return status == .error ? nil : converted
    }

    /// A frame as a buffer in `speech` format.
    static func buffer(_ frame: [Float]) -> AVAudioPCMBuffer? {
        guard !frame.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: speech, frameCapacity: AVAudioFrameCount(frame.count)),
              let samples = buffer.floatChannelData else { return nil }
        frame.withUnsafeBufferPointer { samples[0].update(from: $0.baseAddress!, count: frame.count) }
        buffer.frameLength = AVAudioFrameCount(frame.count)
        return buffer
    }
}

/// Carries a system object that is not marked sendable to the one place that uses it next.
struct Loose<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// Hands the converter its one buffer, once.
private final class Once: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?
    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
    func take() -> AVAudioPCMBuffer? {
        defer { buffer = nil }
        return buffer
    }
}
