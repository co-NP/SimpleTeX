import Foundation

nonisolated struct OutlineItem: Identifiable, Hashable, Sendable {
    let id = UUID()
    let level: Int          // 0 = part, 1 = chapter, 2 = section, ...
    let title: String
    let file: URL
    let line: Int           // 1-based
}

/// Builds a section outline across the whole project by following `\input`, `\include` and `\subfile`.
/// A regex pass is enough for now; it can move onto the tree-sitter parse tree later.
nonisolated enum OutlineParser {
    private static let levels = ["part": 0, "chapter": 1, "section": 2, "subsection": 3, "subsubsection": 4]

    private static let sectionRegex = try! NSRegularExpression(
        pattern: #"\\(part|chapter|section|subsection|subsubsection)\*?\s*(?:\[[^\]]*\])?\s*\{([^}]*)\}"#)
    private static let includeRegex = try! NSRegularExpression(
        pattern: #"\\(?:input|include|subfile)\s*\{([^}]+)\}"#)

    private enum Event {
        case section(level: Int, title: String)
        case include(URL)
    }

    static func outline(startingAt main: URL, text: (URL) -> String?) -> [OutlineItem] {
        var items: [OutlineItem] = []
        var visited: Set<String> = []
        walk(main, base: main.deletingLastPathComponent(), depth: 0, visited: &visited, items: &items, text: text)
        return items
    }

    private static func walk(_ file: URL, base: URL, depth: Int, visited: inout Set<String>,
                             items: inout [OutlineItem], text: (URL) -> String?) {
        guard depth < 16, visited.insert(file.canonicalPath).inserted, let content = text(file) else { return }

        for (index, rawLine) in content.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = stripComment(String(rawLine))
            guard line.contains("\\") else { continue }
            let ns = line as NSString
            let range = NSRange(location: 0, length: ns.length)

            // Sections and includes, in the order they appear on the line.
            var events: [(position: Int, event: Event)] = []
            for m in sectionRegex.matches(in: line, range: range) {
                let kind = ns.substring(with: m.range(at: 1))
                let title = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                events.append((m.range.location, .section(level: levels[kind] ?? 2, title: title)))
            }
            for m in includeRegex.matches(in: line, range: range) {
                var path = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                if (path as NSString).pathExtension.isEmpty { path += ".tex" }
                // TeX resolves included paths against the main file's directory.
                events.append((m.range.location, .include(base.resolving(path))))
            }

            for (_, event) in events.sorted(by: { $0.position < $1.position }) {
                switch event {
                case let .section(level, title):
                    items.append(OutlineItem(level: level, title: title, file: file, line: index + 1))
                case let .include(child):
                    walk(child, base: base, depth: depth + 1, visited: &visited, items: &items, text: text)
                }
            }
        }
    }

    /// Removes everything from the first unescaped `%`.
    static func stripComment(_ line: String) -> String {
        var backslashRun = 0
        for (index, char) in zip(line.indices, line) {
            if char == "%" && backslashRun % 2 == 0 { return String(line[..<index]) }
            backslashRun = char == "\\" ? backslashRun + 1 : 0
        }
        return line
    }
}
