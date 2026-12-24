import Foundation
import TishkaCore

/// Tishka's own folder for this test run: a fresh temporary directory, never the user's `~/.tishka`.
/// Anything that could log or remember goes through it, so every suite here touches it first.
enum AmbientSandbox {
    static let home: URL = {
        let fresh = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-ambient-tests-\(UUID().uuidString)", isDirectory: true)
        setenv("TISHKA_HOME", fresh.path, 0)   // an earlier suite's choice stands
        return Paths.home
    }()
}
