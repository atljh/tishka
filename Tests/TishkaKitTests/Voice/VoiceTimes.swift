import AVFoundation
import Foundation
import Speech
import Testing
@testable import TishkaCore
@testable import TishkaKit

/// How long it takes from the last sound of a command to its text: the pause, and the recogniser. Files with speech in TISHKA_SPEECH.
@MainActor @Suite struct VoiceTimes {
    nonisolated static let folder = ProcessInfo.processInfo.environment["TISHKA_SPEECH"]

    @Test(.enabled(if: folder != nil), .timeLimit(.minutes(10))) func fromTheLastSoundToTheText() async throws {
        if #available(macOS 26.0, *) {
            print("VOICE transcriber available:", SpeechTranscriber.isAvailable, "| installed:", await SpeechTranscriber.installedLocales.map(\.identifier).sorted(),
                  "| dictation installed:", await DictationTranscriber.installedLocales.map(\.identifier).sorted())
        }
        for (name, language) in [("open", "en-US"), ("press", "en-US"), ("chain", "en-US"), ("question", "en-US"), ("ru-open", "ru-RU"), ("ru-press", "ru-RU"), ("ru-chain", "ru-RU")] {
            guard let speech = try? samples(name) else { print("VOICE no file", name); continue }
            for turn in 1...3 { await take(name, language, speech, turn) }
        }
    }

    private func samples(_ name: String) throws -> [Float] {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: Self.folder!).appendingPathComponent(name + ".wav"), commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        #expect(file.processingFormat.sampleRate == Endpointer.sampleRate)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }

    private final class Notes { var partials: [(at: Double, text: String)] = [] }

    /// As a microphone gives it: a frame when it is over, the room before the words and after them.
    private func take(_ name: String, _ language: String, _ speech: [Float], _ turn: Int) async {
        let size = Endpointer.frameSize, notes = Notes(), begun = Date()
        func passed() -> Double { Date().timeIntervalSince(begun) }
        let last = (speech.lastIndex { abs($0) > 0.01 } ?? 0) + 8000
        let sound = (0..<8000).map { _ in Float.random(in: -0.001...0.001) } + speech
        let (frames, sink) = AsyncStream<[Float]>.makeStream()
        let reading = Task { await Recognition.run(frames, language: language, vocabulary: [], onPartial: { notes.partials.append((passed(), $0)) }) }
        var endpointer = Endpointer(), n = 0, ended = 0.0
        while n < 400 {
            let frame = (n * size..<(n + 1) * size).map { $0 < sound.count ? sound[$0] : Float.random(in: -0.001...0.001) }
            n += 1
            let due = Double(n) * Endpointer.frameMs / 1000 - passed()
            if due > 0 { try? await Task.sleep(nanoseconds: UInt64(due * 1e9)) }
            sink.yield(frame)
            endpointer.whole = notes.partials.last.map { InstantCommand.isWhole($0.text) } ?? false
            if endpointer.feed(rms: Double(Endpointer.rms(frame))).done { break }
        }
        ended = passed()
        sink.finish()
        let result = await reading.value, text = passed(), silent = Double(last) / Endpointer.sampleRate
        let whole = notes.partials.first { InstantCommand.isWhole($0.text) }
        print(String(format: "VOICE %@ %@ %d: last sound %.2f s; read as a whole command %@; pause over +%.0f ms; text +%.0f ms after that, +%.0f ms after the last sound", name, language, turn, silent,
                     whole.map { String(format: "%+.0f ms", ($0.at - silent) * 1000) } ?? "never", (ended - silent) * 1000, (text - ended) * 1000, (text - silent) * 1000), "|", result, "|",
              notes.partials.map { String(format: "%+.0f ", ($0.at - silent) * 1000) + $0.text }.suffix(6))
    }
}
