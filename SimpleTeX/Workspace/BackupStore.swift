import CryptoKit
import Foundation

/// Copies of unsaved buffers, written a few seconds after each edit, so a crash or forced quit
/// doesn't lose work. Removed when the file is saved or the changes are discarded.
nonisolated enum BackupStore {
    struct Backup: Codable {
        let path: String
        let date: Date
        let text: String
    }

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SimpleTeX/Backups", isDirectory: true)
    }

    private static func location(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.canonicalPath.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(name + ".json")
    }

    static func save(_ text: String, for url: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let backup = Backup(path: url.path, date: Date(), text: text)
        if let data = try? JSONEncoder().encode(backup) {
            try? data.write(to: location(for: url), options: .atomic)
        }
    }

    static func remove(for url: URL) {
        try? FileManager.default.removeItem(at: location(for: url))
    }

    /// A backup that is newer than the file on disk and differs from it.
    static func recoverable(for url: URL, diskText: String) -> Backup? {
        guard let data = try? Data(contentsOf: location(for: url)),
              let backup = try? JSONDecoder().decode(Backup.self, from: data) else { return nil }
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        guard backup.date > modified, backup.text != diskText else {
            remove(for: url)
            return nil
        }
        return backup
    }
}
