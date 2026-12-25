import Foundation

/// The one question that may be waiting for Allow or Cancel. It resolves exactly once: by an
/// answer, at its deadline (no answer is a no), when the task asking it is cancelled (a no), or when it is taken back.
@MainActor final class HandsQuestions {
    private var pending: (id: String, continuation: CheckedContinuation<Bool?, Never>)?
    private var timer: Task<Void, Never>?

    var isPending: Bool { pending != nil }

    /// - Parameter announce: called once the question can be answered, with its id.
    /// - Returns: nil when it was taken back.
    func ask(until deadline: Date, clock: any HandsClock, announce: (String) -> Void) async -> Bool? {
        guard !Task.isCancelled else { return false }
        let id = String(UUID().uuidString.prefix(8)).lowercased()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                pending = (id, continuation)
                timer = Task { [weak self] in
                    try? await clock.sleep(until: deadline)
                    if !Task.isCancelled { self?.resolve(id, false) }
                }
                announce(id)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.resolve(id, false) }
        }
    }

    /// false: that question is not waiting (answered already, timed out, or never asked).
    @discardableResult func resolve(_ id: String, _ approved: Bool?) -> Bool {
        guard let waiting = pending, waiting.id == id else { return false }
        pending = nil
        timer?.cancel()
        timer = nil
        waiting.continuation.resume(returning: approved)
        return true
    }

    /// Whatever is waiting gets a no.
    func cancel() { if let id = pending?.id { resolve(id, false) } }

    /// Whatever is waiting is not asked any more.
    func takeBack() { if let id = pending?.id { resolve(id, nil) } }
}
