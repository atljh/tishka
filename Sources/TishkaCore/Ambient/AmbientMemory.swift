import Foundation

/// The little this feature remembers across launches. One small file beside the settings.
/// Every field is optional: the file of a version before lacks the later ones, and is to be read all the same.
public struct AmbientMemory: Codable, Equatable, Sendable {
    /// The local day of the last "disk almost full", so a relaunch does not repeat it.
    public var diskWarnedDay: String?
    /// The microphones he has muted, by the system's id for each, and the level each had, 0…1.
    public var mutedMics: [String: Double]?
    /// The user is still muted. If not, those above are only waiting to be plugged in again.
    public var micMuted: Bool?

    public init() {}

    /// `ambient.json` in Tishka's own folder.
    public static var file: URL { Paths.ambient }

    /// - Parameter file: nil remembers nothing (tests).
    public static func load(_ file: URL?) -> AmbientMemory {
        guard let file, let data = try? Data(contentsOf: file) else { return AmbientMemory() }
        return (try? JSONDecoder().decode(AmbientMemory.self, from: data)) ?? AmbientMemory()
    }

    /// Read, change, write back: whoever else keeps a value here does not lose it.
    public static func update(_ file: URL?, _ change: (inout AmbientMemory) -> Void) {
        guard let file else { return }
        var memory = load(file)
        change(&memory)
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(memory).write(to: file, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            Log.error("ambient: could not save \(file.lastPathComponent): \(error.localizedDescription)")
        }
    }
}
