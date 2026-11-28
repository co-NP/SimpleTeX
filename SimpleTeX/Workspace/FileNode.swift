import Foundation

/// A file or folder in the project tree. `children` is nil for files so `OutlineGroup` treats them as leaves.
nonisolated struct FileNode: Identifiable, Hashable, Sendable {
    let url: URL
    let isDirectory: Bool
    var children: [FileNode]?

    var id: URL { url }
    var name: String { url.lastPathComponent }

    static func scan(_ directory: URL, depth: Int = 0) -> [FileNode] {
        guard depth < 12 else { return [] }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return [] }

        return contents
            .filter { !FileTypes.isAuxiliary($0) }
            .map { url in
                let values = try? url.resourceValues(forKeys: Set(keys))
                let isDir = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
                return FileNode(url: url, isDirectory: isDir, children: isDir ? scan(url, depth: depth + 1) : nil)
            }
            .sorted { a, b in
                if a.isDirectory != b.isDirectory { return a.isDirectory }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
    }
}

nonisolated enum FileTypes {
    static let editableExtensions: Set<String> = [
        "tex", "ltx", "sty", "cls", "bib", "bst", "dtx", "ins", "cfg", "def", "clo",
        "txt", "md", "latexmkrc", "bbx", "cbx", "lbx", "tikz", "pgf",
    ]

    static let auxiliarySuffixes = [
        ".aux", ".log", ".out", ".toc", ".lof", ".lot", ".fls", ".fdb_latexmk", ".synctex.gz",
        ".synctex(busy)", ".bbl", ".blg", ".bcf", ".run.xml", ".nav", ".snm", ".vrb", ".xdv",
        ".idx", ".ilg", ".ind", ".glo", ".gls", ".glg", ".ist", ".loa", ".thm", ".dvi",
    ]

    static func isEditable(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return editableExtensions.contains(ext) || url.lastPathComponent == "latexmkrc" || url.lastPathComponent == ".latexmkrc"
    }

    static func isAuxiliary(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return auxiliarySuffixes.contains { name.hasSuffix($0) }
    }
}

nonisolated extension URL {
    /// Compares two file URLs after resolving symlinks (e.g. `~/Dropbox` vs `~/Library/CloudStorage/Dropbox`).
    func isSameFile(as other: URL) -> Bool {
        canonicalPath == other.canonicalPath
    }

    var canonicalPath: String {
        standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// Resolves a path as TeX would: absolute paths as-is, relative ones against this directory.
    func resolving(_ path: String) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded).standardizedFileURL }
        return appendingPathComponent(expanded).standardizedFileURL
    }
}

/// Recently opened project folders and files, shown on the welcome screen.
enum RecentFolders {
    private static let key = "recentFolders"

    static var all: [URL] {
        (UserDefaults.standard.stringArray(forKey: key) ?? [])
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func add(_ url: URL) {
        // Tests run inside the app; keep their temporary folders out of the user's list.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              ProcessInfo.processInfo.environment["XCTestBundlePath"] == nil else { return }
        #if DEBUG
        if ScreenshotMode.isRequested { return }
        #endif
        var paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        paths.removeAll { $0 == url.path }
        paths.insert(url.path, at: 0)
        UserDefaults.standard.set(Array(paths.prefix(10)), forKey: key)
    }
}
