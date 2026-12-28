import AVFoundation
import Foundation
import Testing
@testable import TishkaCore
@testable import TishkaKit

/// The microphone's path from device audio to frames, on audio made in memory. No device is opened.
@Suite struct AudioCaptureTests {
    /// Collects what a `MicrophoneTap` delivers.
    private final class Frames: @unchecked Sendable {
        private let lock = NSLock()
        private var frames: [(samples: [Float], rms: Double)] = []
        func add(_ samples: [Float], _ rms: Double) { lock.withLock { frames.append((samples, rms)) } }
        var all: [(samples: [Float], rms: Double)] { lock.withLock { frames } }
    }

    /// `seconds` of a 440 Hz tone per channel at the given amplitudes, cut into buffers the way a device delivers them.
    private func tone(rate: Double, amplitudes: [Float], seconds: Double = 1, chunk: Int = 4800) -> [AVAudioPCMBuffer] {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: AVAudioChannelCount(amplitudes.count), interleaved: false) else { return [] }
        let total = Int(rate * seconds)
        return stride(from: 0, to: total, by: chunk).compactMap { start in
            let count = min(chunk, total - start)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)), let data = buffer.floatChannelData else { return nil }
            for (channel, amplitude) in amplitudes.enumerated() {
                for index in 0..<count { data[channel][index] = amplitude * Float(sin(2 * Double.pi * 440 * Double(start + index) / rate)) }
            }
            buffer.frameLength = AVAudioFrameCount(count)
            return buffer
        }
    }

    private func delivered(rate: Double, amplitudes: [Float]) -> [(samples: [Float], rms: Double)] {
        let collected = Frames()
        let buffers = tone(rate: rate, amplitudes: amplitudes)
        guard let format = buffers.first?.format, let tap = MicrophoneTap(from: format, deliver: { collected.add($0, $1) }) else { return [] }
        buffers.forEach(tap.take)
        return collected.all
    }

    /// The Mac's own microphone is dead under a shut lid, and only that one.
    @Test @MainActor func aShutLidCutsOnlyTheMacsOwnMicrophoneOff() {
        #expect(AudioCapture.isCutOff(input: "BuiltInMicrophoneDevice", lidShut: true))
        #expect(!AudioCapture.isCutOff(input: "BuiltInMicrophoneDevice", lidShut: false))
        #expect(!AudioCapture.isCutOff(input: "BuiltInHeadphoneInputDevice", lidShut: true) && !AudioCapture.isCutOff(input: nil, lidShut: true))
    }

    @Test(arguments: [48_000.0, 44_100.0, 16_000.0, 96_000.0])
    func deviceAudioBecomesFramesOf1024SamplesAt16kHz(rate: Double) {
        let frames = delivered(rate: rate, amplitudes: [0.5])
        // One second is 15.6 frames; the converter may keep a few samples back.
        #expect(frames.count == 15)
        #expect(frames.filter { $0.samples.count != Endpointer.frameSize }.isEmpty)
        // The loudness of a tone is its amplitude over the root of two, whatever the device's rate.
        for frame in frames.dropFirst() { #expect(abs(frame.rms - 0.5 / 2.0.squareRoot()) < 0.02) }
        #expect(Endpointer.level(rms: frames.last?.rms ?? 0) == 1)
    }

    @Test func aMicrophoneOnOneInputOfAnInterfaceIsHeardAtFullLevel() {
        // Averaging the channels would halve it; taking the first would hear nothing.
        let frames = delivered(rate: 48_000, amplitudes: [0, 0.5])
        #expect(frames.count == 15)
        for frame in frames.dropFirst() { #expect(abs(frame.rms - 0.5 / 2.0.squareRoot()) < 0.02) }
    }

    @Test func twoCapsulesOfAStereoMicrophoneAreNotSplicedTogether() {
        // The second channel is a little louder, but not clearly: it stays on the first.
        let frames = delivered(rate: 48_000, amplitudes: [0.4, 0.5])
        for frame in frames.dropFirst() { #expect(abs(frame.rms - 0.4 / 2.0.squareRoot()) < 0.02) }
    }

    @Test func aFormatNothingCanBeReadFromIsRefused() {
        // A Mac without an input device reports 0 Hz; a tap on that would trap.
        let none = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 0, channels: 1, interleaved: false)
        let integers = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, channels: 1, interleaved: false)
        let interleaved = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true)
        for format in [none, integers, interleaved].compactMap({ $0 }) {
            #expect(MicrophoneTap(from: format, deliver: { _, _ in }) == nil)
        }
    }

    @Test func aFrameSurvivesTheTripToARecognisersFormat() throws {
        // The new transcriber asks for 16-bit integers.
        let frame = (0..<Endpointer.frameSize).map { Float(sin(Double($0) / 10)) * 0.5 }
        let buffer = try #require(Resampler.buffer(frame))
        #expect(buffer.frameLength == 1024)
        #expect(Resampler.buffer([]) == nil)
        let integers = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: false))
        let converted = try #require(Resampler(from: Resampler.speech, to: integers)?.convert(buffer))
        #expect(converted.frameLength == 1024)
        let samples = try #require(converted.int16ChannelData)[0]
        #expect(abs(Float(samples[100]) / 32_768 - frame[100]) < 0.001)
        // The same format in and out is not converted at all.
        #expect(Resampler(from: Resampler.speech, to: Resampler.speech)?.convert(buffer) === buffer)
    }

    /// Speech made by the system's synthesiser straight into memory (nothing is played), then
    /// through the same resampling, framing and endpointing a recording gets.
    @MainActor @Test func synthesizedSpeechIsHeardAsSpeechAndEndsAfterItsPause() async {
        let speech = await SynthesizedSpeech.samples(of: "Hello there. This is a test of what the microphone hears.")
        guard !speech.isEmpty else {
            print("voice tests: the synthesiser produced no audio here; the end-to-end check did not run")
            return
        }
        print("voice tests: synthesised \(speech.count) samples of speech at 16 kHz")
        let room = [Float](repeating: 0.0005, count: 8000)   // half a second before, as when a recording starts
        var framer = Framer()
        var endpointer = Endpointer()
        var endedAt: Int?
        let frames = framer.add(room + speech + [Float](repeating: 0.0005, count: 32_000))
        for (index, frame) in frames.enumerated() {
            if endpointer.feed(rms: Endpointer.rms(frame)).done {
                endedAt = index
                break
            }
        }
        #expect(endpointer.spoke)
        let spoken = (room.count + speech.count) / Endpointer.frameSize
        // Done about a second after the last word, and not before it.
        #expect(endedAt.map { $0 >= spoken && $0 <= spoken + 20 } == true)
    }
}

/// Speech from `AVSpeechSynthesizer.write`: silent, offline, as 16 kHz mono samples.
@MainActor enum SynthesizedSpeech {
    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var collected: [Float] = []
        private var resampler: Resampler?

        var samples: [Float] { lock.withLock { collected } }

        func take(_ buffer: AVAudioBuffer) {
            lock.lock()
            defer { lock.unlock() }
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else { return }
            if resampler == nil { resampler = Resampler(from: pcm.format, to: Resampler.speech) }
            guard let converted = resampler?.convert(pcm), let data = converted.floatChannelData else { return }
            collected += UnsafeBufferPointer(start: data[0], count: Int(converted.frameLength))
        }
    }

    /// Empty when the synthesiser gives nothing within ten seconds. The end is when no more
    /// audio comes: the synthesiser does not reliably say so itself.
    static func samples(of text: String) async -> [Float] {
        let collector = Collector()
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.write(AVSpeechUtterance(string: text)) { collector.take($0) }
        var before = -1
        for _ in 0..<40 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            let count = collector.samples.count
            if count > 0, count == before { break }
            before = count
        }
        withExtendedLifetime(synthesizer) {}
        return collector.samples
    }
}
