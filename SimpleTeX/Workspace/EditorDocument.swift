import Foundation
import Observation

struct CursorPosition: Equatable {
    var line = 1
    var column = 1
}

/// An open file. Each document owns its own text view, so switching tabs keeps
/// undo history, selection and scroll position.
@Observable
final class EditorDocument: Identifiable {
    enum ExternalChange: Equatable {
        case modified   // changed on disk while there are unsaved edits here
        case deleted
    }

    let id = UUID()
    let url: URL
    var isDirty = false
    var cursor = CursorPosition()
    private(set) var externalChange: ExternalChange?

    @ObservationIgnored let editor: EditorController
    @ObservationIgnored private let encoding: String.Encoding
    @ObservationIgnored private var knownModificationDate: Date?
    @ObservationIgnored private var backupTask: Task<Void, Never>?

    var name: String { url.lastPathComponent }

    init(url: URL) throws {
        self.url = url
        let data = try Data(contentsOf: url)
        if let text = String(data: data, encoding: .utf8) {
            encoding = .utf8
            editor = EditorController(text: text, fileExtension: url.pathExtension)
        } else {
            // Older projects are sometimes Latin-1; that decoding never fails.
            encoding = .isoLatin1
            editor = EditorController(text: String(data: data, encoding: .isoLatin1) ?? "", fileExtension: url.pathExtension)
        }
        knownModificationDate = Self.modificationDate(of: url)
        editor.document = self
    }

    func save() throws {
        try editor.text.write(to: url, atomically: true, encoding: encoding)
        isDirty = false
        externalChange = nil
        knownModificationDate = Self.modificationDate(of: url)
        backupTask?.cancel()
        BackupStore.remove(for: url)
    }

    /// Throws away unsaved edits (closing without saving).
    func discardChanges() {
        backupTask?.cancel()
        BackupStore.remove(for: url)
    }

    func textDidChange() {
        isDirty = true
        backupTask?.cancel()
        backupTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, self.isDirty else { return }
            BackupStore.save(self.editor.text, for: self.url)
        }
    }

    // MARK: - External changes

    /// Called when the file watcher sees this file change. Clean buffers reload silently.
    func checkForExternalChange() {
        guard FileManager.default.fileExists(atPath: url.path) else {
            externalChange = .deleted
            return
        }
        let date = Self.modificationDate(of: url)
        guard date != knownModificationDate else { return }
        guard let disk = readDisk() else { return }
        knownModificationDate = date
        if disk == editor.text {
            externalChange = nil
            return
        }
        if isDirty {
            externalChange = .modified
        } else {
            editor.replaceAllText(with: disk)
            isDirty = false
            externalChange = nil
        }
    }

    func reloadFromDisk() {
        guard let disk = readDisk() else { return }
        editor.replaceAllText(with: disk)
        knownModificationDate = Self.modificationDate(of: url)
        isDirty = false
        externalChange = nil
        BackupStore.remove(for: url)
    }

    func keepLocalVersion() {
        externalChange = nil
    }

    func readDisk() -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: encoding) ?? String(data: data, encoding: .isoLatin1)
    }

    private static func modificationDate(of url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}
