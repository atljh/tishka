import Foundation
import os
import TishkaCore

/// The engine inside the Mac's own Chess: a program that speaks xboard's language. What it is told and what its answer means
/// is `ChessBoard`'s business.
enum ChessEngine {
    static let path = "/System/Applications/Chess.app/Contents/Resources/sjeng.ChessEngine"
    /// It answers within three seconds.
    private static let patience: TimeInterval = 10

    static func answer(_ script: String) async throws -> String {
        guard FileManager.default.isExecutableFile(atPath: path) else { throw HandsError("this Mac has no chess engine: its Chess app is missing; do not work out a move yourself") }
        // It writes what it has learned, which is nothing, into the folder it is started in.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-chess")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.currentDirectoryURL = folder
        (process.standardInput, process.standardOutput, process.standardError) = (input, output, FileHandle.nullDevice)
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)   // it may be gone before it has read anything
        let stopped = OSAllocatedUnfairLock(initialState: false)
        let line: String? = try await withTaskCancellationHandler {
            try await offMain { () throws(any Error) -> String? in
                try process.run()
                if stopped.withLock({ $0 }) { process.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + patience) { if process.isRunning { process.terminate() } }
                defer { if process.isRunning { process.terminate() } }
                try input.fileHandleForWriting.write(contentsOf: Data(script.utf8))
                var printed = Data()
                while case let more = output.fileHandleForReading.availableData, !more.isEmpty {   // until it has answered, or is gone
                    printed += more
                    let lines = String(decoding: printed, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).dropLast()
                    if let answer = lines.first(where: { ChessBoard.isAnswer(String($0)) }) { return String(answer) }
                }
                return nil
            }
        } onCancel: {
            stopped.withLock { $0 = true }
            if process.isRunning { process.terminate() }
        }
        try Task.checkCancellation()
        guard let line else { throw HandsError("the chess engine gave no move; do not work one out yourself") }
        return line
    }
}
