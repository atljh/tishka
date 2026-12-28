import Foundation

/// Only on this branch: when he got where, for `live/laps.py`.
public func lap(_ what: String) {
    FileHandle.standardError.write(Data("lap \(Date().timeIntervalSince1970) \(what)\n".utf8))
}
