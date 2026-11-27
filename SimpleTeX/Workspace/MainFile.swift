import Foundation

/// Picks the root `.tex` file of a project folder.
nonisolated enum MainFileDetector {
    static func detect(in folder: URL) -> URL? {
        let fm = FileManager.default
        let preferred = ["main.tex", "\(folder.lastPathComponent).tex"]
        for name in preferred {
            let url = folder.appendingPathComponent(name)
            if fm.fileExists(atPath: url.path), hasDocumentClass(url) { return url }
        }

        let topLevel = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let candidates = topLevel
            .filter { $0.pathExtension == "tex" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        return candidates.first(where: hasDocumentClass) ?? candidates.first
    }

    /// The nearest folder (up to three levels above `file`) holding a `.tex` file with `\documentclass`.
    static func projectFolder(containing file: URL) -> URL {
        var folder = file.deletingLastPathComponent()
        for _ in 0..<4 {
            let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            if items.contains(where: { $0.pathExtension == "tex" && hasDocumentClass($0) }) { return folder }
            let parent = folder.deletingLastPathComponent()
            if parent.path == folder.path { break }
            folder = parent
        }
        return file.deletingLastPathComponent()
    }

    private static func hasDocumentClass(_ url: URL) -> Bool {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return false }
        return text.range(of: #"(?m)^[^%\n]*\\documentclass"#, options: .regularExpression) != nil
    }
}

/// TeXShop-style magic comments at the top of a file:
/// `%!TEX root = ../main.tex` and `%!TEX program = xelatex`.
nonisolated enum MagicComments {
    static func root(in text: String, relativeTo file: URL) -> URL? {
        guard let value = value(for: "root", in: text) else { return nil }
        let url = file.deletingLastPathComponent().resolving(value)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func program(in text: String) -> TeXEngine? {
        guard let value = value(for: "program", in: text)?.lowercased() else { return nil }
        return TeXEngine.allCases.first { $0.rawValue == value }
    }

    private static func value(for key: String, in text: String) -> String? {
        for line in text.split(separator: "\n", maxSplits: 20, omittingEmptySubsequences: false).prefix(20) {
            let pattern = #"^\s*%\s*!\s*TEX\s+"# + key + #"\s*=\s*(.+?)\s*$"#
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
            let s = String(line)
            if let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
               let r = Range(m.range(at: 1), in: s) {
                return String(s[r])
            }
        }
        return nil
    }
}
