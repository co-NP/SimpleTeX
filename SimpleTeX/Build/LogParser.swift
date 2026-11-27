import Foundation

nonisolated struct BuildIssue: Identifiable, Hashable, Sendable {
    enum Severity: Sendable, Hashable {
        case error, warning, badBox

        /// Lower is more severe.
        var rank: Int {
            switch self {
            case .error: 0
            case .warning: 1
            case .badBox: 2
            }
        }
    }

    let id = UUID()
    let severity: Severity
    let message: String
    let file: URL?
    let line: Int?

    static func == (a: BuildIssue, b: BuildIssue) -> Bool {
        a.severity == b.severity && a.message == b.message && a.file == b.file && a.line == b.line
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(severity)
        hasher.combine(message)
        hasher.combine(file)
        hasher.combine(line)
    }
}

/// Parses a TeX `.log` file produced with `-file-line-error`.
///
/// Errors carry their own `file:line:` prefix. Warnings and bad boxes only say "on input line N",
/// so the parser follows the `(file ... )` nesting in the log to know which file is current.
nonisolated enum LogParser {
    private static let fileLineError = try! NSRegularExpression(
        pattern: #"^(.*?\.(?:tex|ltx|sty|cls|bib|bbl|def|cfg|clo|dtx|aux|toc)):(\d+): (.*)$"#)
    private static let warning = try! NSRegularExpression(
        pattern: #"^(?:LaTeX|Package|Class|pdfTeX|LuaTeX|XeTeX)(?: (\S+))?(?: (\S+))? [Ww]arning: (.*)$"#)
    private static let badBox = try! NSRegularExpression(
        pattern: #"^(?:Overfull|Underfull) \\[hv]box .*"#)
    private static let inputLine = try! NSRegularExpression(pattern: #"on input line (\d+)"#)
    private static let boxLine = try! NSRegularExpression(pattern: #"lines? (\d+)"#)
    private static let contextLine = try! NSRegularExpression(pattern: #"^l\.(\d+) (.*)$"#)
    private static let lastCommand = try! NSRegularExpression(pattern: #"(\\[A-Za-z@]+|\\.)\s*$"#)

    static func parse(_ log: String, baseDirectory: URL) -> [BuildIssue] {
        let lines = log.components(separatedBy: .newlines)
        var stack: [String?] = []
        var issues: [BuildIssue] = []
        var seen: Set<BuildIssue> = []
        var skipUntilBlank = false

        func currentFile() -> URL? {
            guard let path = stack.last(where: { $0 != nil }) ?? nil else { return nil }
            return resolve(path, base: baseDirectory)
        }

        func add(_ issue: BuildIssue) {
            if seen.insert(issue).inserted { issues.append(issue) }
        }

        var i = 0
        while i < lines.count {
            let line = lines[i]
            defer { i += 1 }

            // Bad boxes are followed by a dump of the box contents, which contains stray parentheses.
            if skipUntilBlank {
                if line.trimmingCharacters(in: .whitespaces).isEmpty { skipUntilBlank = false }
                continue
            }

            if let m = match(fileLineError, line) {
                var message = m[3]
                if message.hasPrefix("Undefined control sequence"),
                   let command = offendingCommand(lines, after: i) {
                    message = "Undefined control sequence \(command)"
                }
                if message.hasPrefix("Emergency stop"), issues.contains(where: { $0.severity == .error }) {
                    continue
                }
                add(BuildIssue(severity: .error, message: message,
                               file: resolve(m[1], base: baseDirectory), line: Int(m[2])))
                continue
            }

            if line.hasPrefix("! ") {
                // An error without a file:line prefix (e.g. from a package that bypasses -file-line-error).
                let message = String(line.dropFirst(2))
                if message.hasPrefix("Emergency stop"), issues.contains(where: { $0.severity == .error }) { continue }
                add(BuildIssue(severity: .error, message: message, file: currentFile(),
                               line: contextLineNumber(lines, after: i)))
                continue
            }

            if let m = match(warning, line) {
                var message = m[3]
                // Package warnings continue on lines that start with "(pkgname)".
                if !m[1].isEmpty {
                    let prefix = "(\(m[1]))"
                    while i + 1 < lines.count, lines[i + 1].hasPrefix(prefix) {
                        i += 1
                        message += " " + lines[i].dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
                    }
                }
                let lineNumber = match(inputLine, message).flatMap { Int($0[1]) }
                add(BuildIssue(severity: .warning, message: clean(message), file: currentFile(), line: lineNumber))
                continue
            }

            if match(badBox, line) != nil {
                let lineNumber = match(boxLine, line).flatMap { Int($0[1]) }
                add(BuildIssue(severity: .badBox, message: line, file: currentFile(), line: lineNumber))
                skipUntilBlank = true
                continue
            }

            trackFiles(in: line, stack: &stack)
        }

        return issues.enumerated()
            .sorted { ($0.element.severity.rank, $0.offset) < ($1.element.severity.rank, $1.offset) }
            .map(\.element)
    }

    // MARK: - File stack

    /// `(` followed by a path opens a file; `)` closes the most recent one.
    static func trackFiles(in line: String, stack: inout [String?]) {
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            switch chars[i] {
            case "(":
                var j = i + 1
                while j < chars.count, !" ()\t[]{}".contains(chars[j]) { j += 1 }
                let token = String(chars[(i + 1)..<j])
                stack.append(looksLikePath(token) ? token : nil)
                i = j
                continue
            case ")":
                if !stack.isEmpty { stack.removeLast() }
            default:
                break
            }
            i += 1
        }
    }

    private static func looksLikePath(_ token: String) -> Bool {
        guard token.count > 2 else { return false }
        let ext = (token as NSString).pathExtension
        return !ext.isEmpty && ext.count <= 12 && (token.hasPrefix(".") || token.hasPrefix("/") || token.contains("/") || token.contains("."))
    }

    private static func resolve(_ path: String, base: URL) -> URL {
        base.resolving(path)
    }

    // MARK: - Helpers

    private static func offendingCommand(_ lines: [String], after index: Int) -> String? {
        for line in lines.dropFirst(index + 1).prefix(4) {
            if let m = match(contextLine, line), let cmd = match(lastCommand, m[2]) { return cmd[1] }
        }
        return nil
    }

    private static func contextLineNumber(_ lines: [String], after index: Int) -> Int? {
        for line in lines.dropFirst(index + 1).prefix(8) {
            if let m = match(contextLine, line) { return Int(m[1]) }
        }
        return nil
    }

    private static func clean(_ message: String) -> String {
        message.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Returns the capture groups of the first match (index 0 = whole match, empty string for unmatched groups).
    private static func match(_ regex: NSRegularExpression, _ string: String) -> [String]? {
        let ns = string as NSString
        guard let m = regex.firstMatch(in: string, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { idx in
            let r = m.range(at: idx)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }
}
