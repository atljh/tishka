import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif os(Windows)
import WinSDK
#endif

/// Reading and replacing a settings file that belongs to the user: nothing is lost if we fail half way,
/// a symlinked file stays a symlink, the mode stays, and what was there before is kept in a backup.
enum ClaudeSettingsFile {
    /// Backups are `<name>.tishka-backup-<UTC time>` next to the file; only these are ever pruned.
    static let backupTag = ".tishka-backup-"
    static let backupsKept = 3
    /// Settings are a few kilobytes. Anything this large is some other file.
    static let sizeLimit = 10 * 1024 * 1024

    struct Original: Equatable {
        var data: Data
        var mode: Int
    }

    /// The file `file` stands for: itself, or where its chain of symbolic links ends (which need not exist).
    static func resolved(_ file: URL) throws -> URL {
        var url = file
        for _ in 0..<16 {
            guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) else { return url }
            // Not standardized: "link/../x" means what the system says it means.
            #if os(Windows)
            let whole = destination.hasPrefix("\\") || destination.hasPrefix("/") || destination.dropFirst().hasPrefix(":")
            #else
            let whole = destination.hasPrefix("/")
            #endif
            url = URL(fileURLWithPath: whole ? destination : url.deletingLastPathComponent().path + "/" + destination)
        }
        throw HooksInstaller.Failure.unreadable(file: file.path, detail: tr("too many symbolic links", "слишком много символических ссылок"))
    }

    /// What `target` holds. nil: there is no such file, and nothing else but that: a new one would be written over what we could not see.
    static func contents(of target: URL, named file: URL) throws -> Original? {
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: target.path)
        } catch let error as CocoaError where [.fileReadNoSuchFile, .fileNoSuchFile].contains(error.code) {
            return nil
        } catch {
            throw HooksInstaller.Failure.unreadable(file: file.path, detail: error.localizedDescription)
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw HooksInstaller.Failure.unreadable(file: file.path, detail: tr("not a regular file", "это не обычный файл"))
        }
        guard (attributes[.size] as? NSNumber)?.intValue ?? 0 <= sizeLimit else {
            throw HooksInstaller.Failure.unreadable(file: file.path, detail: tr("too large to be a settings file", "слишком большой для файла настроек"))
        }
        do {
            return Original(data: try Data(contentsOf: target), mode: (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0o600)
        } catch {
            throw HooksInstaller.Failure.unreadable(file: file.path, detail: error.localizedDescription)
        }
    }

    /// Replaces what `file` holds with what `replacement` makes of it (nil in: no file; nil out: leave it).
    /// - Parameter now: the time the backup is named after.
    static func rewrite(_ file: URL, now: @autoclosure () -> Date = Date(), _ replacement: (Data?) throws -> Data?) throws -> HooksInstaller.Outcome {
        let target = try resolved(file)
        // Claude Code writes this file too. If it did while we were deciding, decide again rather than undo its change.
        for _ in 0..<2 {
            let original = try contents(of: target, named: file)
            guard let data = try replacement(original?.data) else { return .unchanged }
            do {
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                let temporary = target.deletingLastPathComponent()
                    .appendingPathComponent(".\(target.lastPathComponent).tishka-\(String(UInt32.random(in: 0...UInt32.max), radix: 16))")
                try create(temporary, data, mode: original?.mode ?? 0o600)
                defer { try? FileManager.default.removeItem(at: temporary) }
                // An empty file has nothing worth keeping.
                let backup = try original.flatMap { $0.data.isEmpty ? nil : try backUp($0, of: file, now: now()) }
                var changed = false
                // A copy of what we did not change is a backup of nothing. Older ones are pruned only after a change that happened.
                defer { if !changed, let backup { try? FileManager.default.removeItem(at: backup) } }
                // The last look, with everything slow behind us.
                // ponytail: a save in the instant before the move is still lost; swapping the two files (RENAME_SWAP) and looking at
                // what came out would close that too.
                guard try contents(of: target, named: file) == original else { continue }
                try move(temporary, over: target)
                changed = true
                prune(backupsOf: file)
                return .changed(backup: backup)
            } catch let failure as HooksInstaller.Failure {
                throw failure
            } catch {
                throw HooksInstaller.Failure.unwritable(file: file.path, detail: error.localizedDescription)
            }
        }
        throw HooksInstaller.Failure.changing(file: file.path)
    }

    /// A new file with exactly `mode`, never readable by more people than that on the way.
    private static func create(_ url: URL, _ data: Data, mode: Int) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: url.path])
        }
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    private static func move(_ temporary: URL, over target: URL) throws {
        #if os(Windows)
        let moved = temporary.path.withCString(encodedAs: UTF16.self) { from in
            target.path.withCString(encodedAs: UTF16.self) { MoveFileExW(from, $0, DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) }
        }
        guard moved else { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: target.path]) }
        #else
        guard rename(temporary.path, target.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        #endif
    }

    /// Copies `original` next to `file`, under a name that sorts by time.
    private static func backUp(_ original: Original, of file: URL, now: Date) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmssSSS'Z'"
        let folder = file.deletingLastPathComponent(), prefix = file.lastPathComponent + backupTag
        var name = prefix + formatter.string(from: now), again = 0
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) {
            again += 1
            name = prefix + formatter.string(from: now) + "-\(again)"
        }
        let backup = folder.appendingPathComponent(name)
        try create(backup, original.data, mode: original.mode)
        return backup
    }

    /// Keeps the newest few of our backups of `file`.
    private static func prune(backupsOf file: URL) {
        let folder = file.deletingLastPathComponent(), prefix = file.lastPathComponent + backupTag
        let ours = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix(prefix) }.sorted()
        for old in ours.dropLast(backupsKept) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(old)) }
    }
}
