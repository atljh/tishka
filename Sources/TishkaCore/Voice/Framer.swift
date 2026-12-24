import Foundation

/// Cuts a stream of samples that arrives in pieces of any size into frames of one size.
public struct Framer: Sendable {
    public let size: Int
    private var pending: [Float] = []

    public init(size: Int = Endpointer.frameSize) { self.size = max(1, size) }

    /// Add samples; returns the frames they complete, oldest first. What is left over waits
    /// for the next call.
    public mutating func add(_ samples: some Collection<Float>) -> [[Float]] {
        pending.append(contentsOf: samples)
        var frames: [[Float]] = []
        while pending.count >= size {
            frames.append(Array(pending.prefix(size)))
            pending.removeFirst(size)
        }
        return frames
    }
}
