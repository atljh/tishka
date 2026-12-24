import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The real transport: one `URLSession` for the app, read through its delegate
/// (`URLSession.bytes(for:)` does not exist on Linux).
///
/// Nothing is kept: no cache, no cookies. The session is made on first use, so building a client
/// costs nothing, and it does nothing between requests.
final class URLSessionWire: NSObject, WireTransport, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = URLSessionWire()

    private let lock = NSLock()
    private(set) var session: URLSession?
    private var calls: [Int: Call] = [:]
    /// What answers in place of the network: a test's `URLProtocol`. nil: the network.
    private let protocols: [AnyClass]?

    init(protocols: [AnyClass]? = nil) { self.protocols = protocols }

    /// One request in flight. Touched only on the session's serial delegate queue once the task runs.
    private final class Call {
        var head: CheckedContinuation<WireResponse, Error>?
        /// Held until the caller has it: after that only the caller keeps the stream alive, so
        /// dropping it ends the transfer.
        var body: AsyncThrowingStream<Data, Error>?
        let feed: AsyncThrowingStream<Data, Error>.Continuation

        init(head: CheckedContinuation<WireResponse, Error>, body: AsyncThrowingStream<Data, Error>,
             feed: AsyncThrowingStream<Data, Error>.Continuation) {
            self.head = head; self.body = body; self.feed = feed
        }
    }

    /// How far the start of a call has got. Under `lock`.
    private final class Start: @unchecked Sendable {
        var cancelled = false
        var registered = false
    }

    func send(_ request: WireRequest) async throws -> WireResponse {
        // The request's timeout is URLSession's idle timer: it starts over whenever data arrives.
        var urlRequest = URLRequest(url: request.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: request.timeout)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        for (name, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }

        let task = currentSession().dataTask(with: urlRequest)
        let (body, feed) = AsyncThrowingStream<Data, Error>.makeStream()
        feed.onTermination = { _ in task.cancel() }
        // A cancel that comes before the call is registered is answered here, not by the URL
        // task: its completion would find no call to answer, and the caller would wait for ever.
        let start = Start()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { head in
                lock.lock()
                if start.cancelled {
                    lock.unlock()
                    task.cancel()   // never started: only so the session lets go of it
                    head.resume(throwing: CancellationError())
                    return
                }
                calls[task.taskIdentifier] = Call(head: head, body: body, feed: feed)
                start.registered = true
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            lock.lock()
            start.cancelled = true
            let registered = start.registered
            lock.unlock()
            if registered { task.cancel() }
        }
    }

    private func currentSession() -> URLSession {
        lock.lock()
        defer { lock.unlock() }
        if let session { return session }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        // The idle timer starts over with every byte, so a server that never comes to an end would hold a turn for ever.
        // Ten minutes for a whole reply leave room for a slow local model.
        configuration.timeoutIntervalForResource = 600
        if let protocols { configuration.protocolClasses = protocols }
        let made = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        session = made
        return made
    }

    // MARK: URLSessionDataDelegate

    // The status is read from the task when its first bytes (or its end) arrive, not in the
    // "did receive response" callback: that callback's signature differs between Apple's
    // Foundation and the open one, and a method that does not match is silently never called.

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        let call = calls[dataTask.taskIdentifier]
        lock.unlock()
        guard let call else { return }
        announce(call, dataTask)
        call.feed.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let call = calls.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        guard let call else { return }
        if let error {
            let failure = URLSessionWire.failure(error)
            if let head = call.head {
                call.head = nil
                call.body = nil
                head.resume(throwing: failure)
            }
            call.feed.finish(throwing: failure)
        } else {
            announce(call, task)   // a response without a body
            call.feed.finish()
        }
    }

    /// A redirect is not followed: the key and the prompt go to the address in the settings and
    /// nowhere a server points. The redirect itself comes back as the response, with its status.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    private func announce(_ call: Call, _ task: URLSessionTask) {
        guard let head = call.head, let body = call.body else { return }
        call.head = nil
        call.body = nil
        guard let response = task.response as? HTTPURLResponse else {
            head.resume(throwing: WireFailure.unreachable)
            return
        }
        var headers: [String: String] = [:]
        for (name, value) in response.allHeaderFields { headers["\(name)".lowercased()] = "\(value)" }
        head.resume(returning: WireResponse(status: response.statusCode, headers: headers, body: body))
    }

    /// By number, not by `URLError.Code`: the numbers are the same on every platform.
    private static func failure(_ error: Error) -> Error {
        let error = error as NSError
        guard error.domain == NSURLErrorDomain else { return WireFailure.unreachable }
        switch error.code {
        case -999: return CancellationError()
        case -1001: return WireFailure.timedOut
        case -1005: return WireFailure.connectionLost
        case -1022: return WireFailure.needsHTTPS
        default: return WireFailure.unreachable
        }
    }
}
