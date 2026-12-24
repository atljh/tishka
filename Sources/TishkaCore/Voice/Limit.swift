import Foundation

/// The value of `work`, or nil when it takes longer than `seconds`. Unlike a task group it does
/// not wait for work that ignores cancellation: the caller moves on at the limit, whatever happens.
public func withLimit<T: Sendable>(
    _ seconds: TimeInterval,
    sleep: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
    _ work: @escaping @Sendable () async -> T
) async -> T? {
    await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
        let race = Race(continuation)
        let job = Task { race.finish(await work()) }
        race.arm(Task {
            await sleep(seconds)
            guard !Task.isCancelled else { return }
            job.cancel()
            race.finish(nil)
        })
    }
}

/// Resumes its continuation once, with whichever result comes first, and stops the clock.
private final class Race<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?
    private var timer: Task<Void, Never>?

    init(_ continuation: CheckedContinuation<T?, Never>) { self.continuation = continuation }

    func arm(_ timer: Task<Void, Never>) {
        lock.lock()
        let over = continuation == nil
        if !over { self.timer = timer }
        lock.unlock()
        if over { timer.cancel() }
    }

    func finish(_ value: T?) {
        lock.lock()
        let continuation = self.continuation, timer = self.timer
        self.continuation = nil
        self.timer = nil
        lock.unlock()
        timer?.cancel()
        continuation?.resume(returning: value)
    }
}
