import AppKit
import TishkaCore
import UniformTypeIdentifiers

/// The file API keys are typed into: `~/.tishka/.env`, one `NAME=value` per line.
public enum KeysFile {
    /// Ready to fill in: a key goes after the `=`. Lines that started commented out would swallow the key pasted into them.
    static var template: String {
        """
        # \(tr("Tishka's keys. Paste a key after the = of the brain you use, then save.",
               "Ключи Тишки. Вставьте ключ после = у нужного мозга и сохраните файл."))
        # \(tr("He reads this file again on your next message. It stays on this Mac, readable only by you.",
               "Он перечитает файл при следующем сообщении. Файл остаётся на этом Mac и доступен только вам."))

        # Claude
        ANTHROPIC_API_KEY=
        # Gemini
        GEMINI_API_KEY=
        # \(tr("A local model (Ollama, LM Studio) needs no key. Fill this in only if your server asks for one.",
               "Локальной модели (Ollama, LM Studio) ключ не нужен. Заполните, только если ваш сервер его требует."))
        LOCAL_API_KEY=

        """
    }

    /// Creates the keys file from the template if there is none, for this user only, and returns its place.
    /// A file that exists keeps every byte; it is only closed to other accounts.
    @discardableResult
    public static func ensure(at file: URL = Paths.keys) throws -> URL {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        // O_EXCL: the file is born with its final permissions, and never in place of one that is already there.
        let descriptor = Darwin.open(file.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        let failure = errno
        if descriptor >= 0 {
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            try handle.write(contentsOf: Data(template.utf8))
            try handle.close()
        } else if failure == EEXIST {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } else {
            throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
        }
        return file
    }

    /// Opens the keys file in the user's editor for plain text. The file has no type of its own, so
    /// macOS is asked for that editor rather than for whatever it would guess.
    @MainActor public static func open(_ file: URL = Paths.keys) {
        if let editor = NSWorkspace.shared.urlForApplication(toOpen: UTType.plainText) {
            NSWorkspace.shared.open([file], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(file)
        }
    }
}
