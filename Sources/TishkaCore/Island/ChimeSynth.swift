import Foundation

/// The island's three sounds as plain numbers: short sine notes with a soft attack and a long tail.
public enum ChimeSynth {
    public static let sampleRate = 44_100.0
    /// Each note starts this long after the one before.
    static let spacing = 0.11
    /// A note rises for `attack`, has faded by `fade`, and is cut at `length`.
    static let attack = 0.01, fade = 0.25, length = 0.26
    static let peak = 0.15, floor = 0.0001

    /// The notes in hertz, in order.
    static func notes(_ chime: Chime) -> [Double] {
        switch chime {
        case .needsYou: return [880, 1175]
        case .done: return [660, 880, 1320]
        case .failed: return [330, 247]
        }
    }

    static func duration(_ chime: Chime) -> TimeInterval {
        Double(notes(chime).count - 1) * spacing + length
    }

    /// A note's loudness `time` seconds after it starts: up to `peak` and down again, both along exponential curves.
    static func gain(at time: Double) -> Double {
        switch time {
        case ..<0, length...: return 0
        case ..<attack: return floor * pow(peak / floor, time / attack)
        case ..<fade: return peak * pow(floor / peak, (time - attack) / (fade - attack))
        default: return floor
        }
    }

    /// The whole chime: mono samples in -1…1.
    public static func samples(_ chime: Chime) -> [Float] {
        let notes = notes(chime)
        return (0..<Int((duration(chime) * sampleRate).rounded())).map { index in
            let time = Double(index) / sampleRate
            return Float(notes.enumerated().reduce(0.0) { sum, note in
                let since = time - Double(note.offset) * spacing
                return sum + gain(at: since) * sin(2 * .pi * note.element * since)
            })
        }
    }

    /// The chime as a WAV file, for a system that plays those: 16 bits, mono.
    public static func wave(_ chime: Chime) -> [UInt8] {
        let samples = samples(chime), bytes = samples.count * 2, rate = Int(sampleRate)
        var file: [UInt8] = []
        func write(_ text: String) { file += Array(text.utf8) }
        func write(_ value: Int, _ count: Int) { for byte in 0..<count { file.append(UInt8(truncatingIfNeeded: value >> (8 * byte))) } }
        write("RIFF"); write(36 + bytes, 4); write("WAVEfmt ")
        write(16, 4); write(1, 2); write(1, 2); write(rate, 4); write(rate * 2, 4); write(2, 2); write(16, 2)
        write("data"); write(bytes, 4)
        for sample in samples { write(Int((sample * 32_767).rounded()), 2) }
        return file
    }
}
