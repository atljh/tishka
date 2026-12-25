import Foundation

/// Runs what may have to wait (for a disk, another app, a service of the system) on a thread that it is free to hold.
/// Swift's own threads are only as many as the Mac has cores, and shared by everything: who waits on one holds up the rest,
/// and a service that needs one itself to finish, as Vision does to read text, never finishes once all of them wait.
public func offMain<T: Sendable, Failure: Error>(_ work: @escaping @Sendable () throws(Failure) -> T) async throws(Failure) -> T {
    try await withCheckedContinuation { done in
        DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: Result(catching: work)) }
    }.get()
}
