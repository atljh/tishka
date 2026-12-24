import Foundation

/// A small append-only log at `~/.tishka/tishka.log`. Never log raw hook payloads, prompts, transcripts or keys.
public enum Log {
    private static let queue = DispatchQueue(label: "tishka.log")
    private static let maxBytes = 1_000_000
    /// Also print to stderr (set by `TISHKA_DEBUG=1`, or by the CLI).
    nonisolated(unsafe) public static var echo = ProcessInfo.processInfo.environment["TISHKA_DEBUG"] != nil

    public static func info(_ message: @autoclosure () -> String) { write("info", message()) }
    public static func error(_ message: @autoclosure () -> String) { write("error", message()) }

    private static func write(_ level: String, _ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(level) \(message)\n"
        if echo { FileHandle.standardError.write(Data(line.utf8)) }
        queue.async {
            let url = Paths.log
            try? Paths.ensureHome()
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            if size > maxBytes {   // one generation is enough: this is for "what happened just now"
                let old = url.appendingPathExtension("1")
                try? FileManager.default.removeItem(at: old)
                try? FileManager.default.moveItem(at: url, to: old)
            }
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(line.utf8))
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }

    /// Blocks until everything logged so far is on disk (before exit, and in tests).
    public static func flush() { queue.sync {} }
}
