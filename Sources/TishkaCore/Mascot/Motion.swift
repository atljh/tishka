import Foundation

/// The few curves every form's motion is made of. All of them are pure functions of time:
/// no state, no randomness, so a frame can be drawn in any order, twice, or on another machine.
public enum Motion {
    public static func clamp(_ x: Double, _ low: Double = 0, _ high: Double = 1) -> Double { min(max(x, low), high) }

    /// 0 → 1 with zero slope at both ends (smoothstep), clamped outside 0…1.
    public static func smooth(_ x: Double) -> Double {
        let t = clamp(x)
        return t * t * (3 - 2 * t)
    }

    /// Smoother still (zero slope and curvature at both ends): for motion the eye follows.
    public static func smoother(_ x: Double) -> Double {
        let t = clamp(x)
        return t * t * t * (t * (t * 6 - 15) + 10)
    }

    /// Fast, then settling: 0 → 1.
    public static func easeOut(_ x: Double, power: Double = 3) -> Double { 1 - pow(1 - clamp(x), power) }

    /// 0 → 1 → 0 over 0…1, smooth at both ends: one swell.
    public static func swell(_ x: Double) -> Double {
        guard x > 0, x < 1 else { return 0 }   // exactly nothing outside: a finished swell leaves no trace
        let s = sin(Double.pi * x)
        return s * s
    }

    /// A spring let go at 0 and settling at 1: `x` in seconds. Overshoots when `damping` is below 1.
    public static func spring(_ x: Double, frequency: Double = 3, damping: Double = 0.6) -> Double {
        guard x > 0 else { return 0 }
        let w = 2 * Double.pi * frequency
        if damping >= 1 { return 1 - exp(-w * x) * (1 + w * x) }
        let wd = w * (1 - damping * damping).squareRoot()
        return 1 - exp(-damping * w * x) * (cos(wd * x) + damping * w / wd * sin(wd * x))
    }

    public static func mix(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }

    /// A value in 0…1 that depends only on the two numbers: the same on every machine.
    public static func hash(_ a: Int, _ b: Int = 0) -> Double {
        var x = UInt64(bitPattern: Int64(a)) &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(bitPattern: Int64(b)) &* 0xC2B2_AE3D_27D4_EB4F
        x ^= x >> 31; x = x &* 0xBF58_476D_1CE4_E5B9; x ^= x >> 29; x = x &* 0x94D0_49BB_1331_11EB; x ^= x >> 32
        return Double(x >> 11) / Double(1 << 53)
    }

    /// Smooth wandering in -1…1: value noise, one new value per second of `x`. Different `seed`s wander apart.
    public static func noise(_ x: Double, seed: Int = 0) -> Double {
        let cell = x.rounded(.down)
        let a = hash(Int(cell), seed), b = hash(Int(cell) + 1, seed)
        return mix(a, b, smoother(x - cell)) * 2 - 1
    }

    /// Something that happens for `length` seconds once every `period` seconds of the clock `time`.
    /// - Returns: how far through it is (0…1) while it happens, otherwise nil; and how long until the next change
    ///   (0 while it happens).
    public static func window(_ time: Double, period: Double, length: Double, offset: Double = 0) -> (progress: Double?, next: Double) {
        guard period > 0, length > 0 else { return (nil, .infinity) }
        var phase = (time - offset).truncatingRemainder(dividingBy: period)
        if phase < 0 { phase += period }
        return phase < length ? (phase / length, 0) : (nil, period - phase)
    }
}
