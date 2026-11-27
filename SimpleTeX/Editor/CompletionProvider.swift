import Foundation

nonisolated struct CompletionItem: Hashable, Sendable, Identifiable {
    enum Kind: Sendable, Hashable { case command, environment, label, citation, file }

    let kind: Kind
    let label: String          // shown in the list
    let insertText: String     // replaces the request range
    let cursorOffset: Int?     // UTF-16 offset into insertText for the cursor; nil = end
    var detail = ""

    var id: String { "\(kind)|\(label)" }
}

/// What the cursor is in the middle of typing.
nonisolated struct CompletionRequest: Equatable, Sendable {
    enum Context: Equatable, Sendable {
        case command                          // \sec|
        case argument(ArgumentKind, command: String)   // \ref{fig:|
    }

    enum ArgumentKind: Sendable, Equatable {
        case label, citation, beginEnvironment, endEnvironment, texFile, graphicsFile, bibFile, other
    }

    let context: Context
    let prefix: String
    let range: NSRange          // text to replace
}

/// Symbols available for completion, gathered from the project index.
nonisolated struct CompletionSymbols: Sendable {
    var userMacros: [Symbol] = []
    var packageCommands: [String] = []
    var environments: [String] = []
    var labels: [Symbol] = []
    var citations: [Symbol] = []
    var files: [URL] = []
    var baseDirectory: URL?
    var openEnvironment: String?          // innermost unclosed \begin before the cursor
}

nonisolated enum CompletionProvider {
    static let referenceCommands: Set<String> = [
        "ref", "eqref", "pageref", "autoref", "cref", "Cref", "vref", "Vref", "nameref", "cpageref",
        "labelcref", "crefrange", "Crefrange", "subref", "label",
    ]
    static let citationCommands: Set<String> = [
        "cite", "citep", "citet", "citealp", "citealt", "citeauthor", "citeyear", "citeyearpar", "nocite",
        "parencite", "textcite", "autocite", "footcite", "fullcite", "smartcite", "supercite", "Cite",
        "Citep", "Citet", "Parencite", "Textcite", "Autocite", "cites", "parencites", "textcites",
    ]

    static func argumentKind(for command: String) -> CompletionRequest.ArgumentKind {
        if referenceCommands.contains(command) { return .label }
        if citationCommands.contains(command) { return .citation }
        switch command {
        case "begin": return .beginEnvironment
        case "end": return .endEnvironment
        case "input", "include", "subfile", "includeonly": return .texFile
        case "includegraphics", "includesvg", "includepdf": return .graphicsFile
        case "bibliography", "addbibresource": return .bibFile
        default: return .other
        }
    }

    // MARK: - Context

    static func request(in text: NSString, at cursor: Int) -> CompletionRequest? {
        guard cursor >= 0, cursor <= text.length else { return nil }

        // \command
        var start = cursor
        while start > 0, isCommandCharacter(text.character(at: start - 1)) { start -= 1 }
        if start > 0, text.character(at: start - 1) == backslash, !isEscapedBackslash(text, at: start - 1) {
            let prefix = text.substring(with: NSRange(location: start, length: cursor - start))
            return CompletionRequest(context: .command, prefix: prefix,
                                     range: NSRange(location: start - 1, length: cursor - start + 1))
        }

        // \command{arg1,arg|
        guard let argument = argument(in: text, at: cursor) else { return nil }
        var itemStart = cursor
        while itemStart > argument.contentStart {
            let c = text.character(at: itemStart - 1)
            if c == comma { break }
            itemStart -= 1
        }
        while itemStart < cursor, isSpace(text.character(at: itemStart)) { itemStart += 1 }
        let prefix = text.substring(with: NSRange(location: itemStart, length: cursor - itemStart))
        let kind = argumentKind(for: argument.command)
        // Only labels and citations take comma-separated lists.
        if prefix.contains(",") && kind != .label && kind != .citation { return nil }
        return CompletionRequest(context: .argument(kind, command: argument.command), prefix: prefix,
                                 range: NSRange(location: itemStart, length: cursor - itemStart))
    }

    /// The command whose brace argument contains `cursor`, and where that argument starts.
    static func argument(in text: NSString, at cursor: Int) -> (command: String, contentStart: Int)? {
        var i = cursor
        var depth = 0
        var scanned = 0
        while i > 0, scanned < 400 {
            let c = text.character(at: i - 1)
            if c == newline { return nil }
            if c == closeBrace { depth += 1 }
            if c == openBrace {
                if depth == 0 { break }
                depth -= 1
            }
            i -= 1
            scanned += 1
        }
        guard i > 0, text.character(at: i - 1) == openBrace else { return nil }
        let contentStart = i
        var k = i - 2   // character before "{"

        // Skip optional arguments: \cite[p.~4]{  \includegraphics[width=3cm]{
        while k >= 0, isSpace(text.character(at: k)) { k -= 1 }
        while k >= 0, text.character(at: k) == closeBracket {
            var d = 0
            while k >= 0 {
                let c = text.character(at: k)
                if c == closeBracket { d += 1 }
                if c == openBracket { d -= 1; if d == 0 { break } }
                k -= 1
            }
            k -= 1
            while k >= 0, isSpace(text.character(at: k)) { k -= 1 }
        }
        if k >= 0, text.character(at: k) == star { k -= 1 }
        let end = k
        while k >= 0, isLetter(text.character(at: k)) { k -= 1 }
        guard k >= 0, end > k, text.character(at: k) == backslash else { return nil }
        let command = text.substring(with: NSRange(location: k + 1, length: end - k))
        return (command, contentStart)
    }

    // MARK: - Items

    static func items(for request: CompletionRequest, symbols: CompletionSymbols, limit: Int = 60) -> [CompletionItem] {
        switch request.context {
        case .command:
            return commandItems(prefix: request.prefix, symbols: symbols, limit: limit)
        case .argument(let kind, _):
            return argumentItems(kind: kind, prefix: request.prefix, symbols: symbols, limit: limit)
        }
    }

    private static func commandItems(prefix: String, symbols: CompletionSymbols, limit: Int) -> [CompletionItem] {
        var candidates: [(item: CompletionItem, source: Int)] = []
        var seen = Set<String>()

        for macro in symbols.userMacros where !macro.name.contains("@") && seen.insert(macro.name).inserted {
            let args = String(repeating: "{}", count: macro.arguments)
            let text = "\\" + macro.name + args
            candidates.append((CompletionItem(kind: .command, label: "\\" + macro.name, insertText: text,
                                              cursorOffset: macro.arguments > 0 ? macro.name.utf16.count + 2 : nil,
                                              detail: "\(macro.file.lastPathComponent):\(macro.line)"), 0))
        }
        for (name, template) in BuiltinCommands.completions where seen.insert(name).inserted {
            let (body, offset) = expand(template)
            candidates.append((CompletionItem(kind: .command, label: "\\" + name, insertText: "\\" + name + body,
                                              cursorOffset: offset.map { $0 + name.utf16.count + 1 }), 1))
        }
        if !prefix.isEmpty {
            for name in symbols.packageCommands where !name.contains("@") && seen.insert(name).inserted {
                candidates.append((CompletionItem(kind: .command, label: "\\" + name, insertText: "\\" + name,
                                                  cursorOffset: nil), 2))
            }
        }
        return rank(candidates, prefix: prefix, name: { String($0.label.dropFirst()) }, limit: limit)
    }

    private static func argumentItems(kind: CompletionRequest.ArgumentKind, prefix: String,
                                      symbols: CompletionSymbols, limit: Int) -> [CompletionItem] {
        var candidates: [(item: CompletionItem, source: Int)] = []
        switch kind {
        case .label:
            for l in symbols.labels {
                candidates.append((CompletionItem(kind: .label, label: l.name, insertText: l.name, cursorOffset: nil,
                                                  detail: "\(l.file.lastPathComponent):\(l.line)"), 0))
            }
        case .citation:
            for c in symbols.citations {
                candidates.append((CompletionItem(kind: .citation, label: c.name, insertText: c.name, cursorOffset: nil,
                                                  detail: c.detail), 0))
            }
        case .beginEnvironment, .endEnvironment:
            var seen = Set<String>()
            if kind == .endEnvironment, let open = symbols.openEnvironment, seen.insert(open).inserted {
                candidates.append((CompletionItem(kind: .environment, label: open, insertText: open, cursorOffset: nil,
                                                  detail: "open environment"), -1))
            }
            for env in BuiltinCommands.environments + symbols.environments where seen.insert(env).inserted {
                candidates.append((CompletionItem(kind: .environment, label: env, insertText: env, cursorOffset: nil), 1))
            }
        case .texFile, .graphicsFile, .bibFile:
            guard let base = symbols.baseDirectory else { return [] }
            let extensions: Set<String> = switch kind {
            case .texFile: ["tex"]
            case .graphicsFile: ["pdf", "png", "jpg", "jpeg", "eps", "svg"]
            default: ["bib"]
            }
            let basePath = base.canonicalPath + "/"
            for file in symbols.files where extensions.contains(file.pathExtension.lowercased()) {
                let path = file.canonicalPath
                guard path.hasPrefix(basePath) else { continue }
                var relative = String(path.dropFirst(basePath.count))
                if kind == .texFile { relative = String(relative.dropLast(4)) }
                candidates.append((CompletionItem(kind: .file, label: relative, insertText: relative, cursorOffset: nil), 0))
            }
        case .other:
            return []
        }
        return rank(candidates, prefix: prefix, name: \.label, limit: limit)
    }

    /// Prefix matches first (exact case, then any case), then substring matches; ties by source then length.
    private static func rank(_ candidates: [(item: CompletionItem, source: Int)], prefix: String,
                             name: (CompletionItem) -> String, limit: Int) -> [CompletionItem] {
        let lower = prefix.lowercased()
        let scored: [(CompletionItem, Int, Int)] = candidates.compactMap { candidate in
            let n = name(candidate.item)
            let score: Int
            if prefix.isEmpty || n.hasPrefix(prefix) { score = 0 }
            else if n.lowercased().hasPrefix(lower) { score = 1 }
            else if prefix.count >= 2, n.lowercased().contains(lower) { score = 2 }
            else { return nil }
            return (candidate.item, score, candidate.source)
        }
        return scored.sorted { a, b in
            if a.1 != b.1 { return a.1 < b.1 }
            if a.2 != b.2 { return a.2 < b.2 }
            if a.0.label.count != b.0.label.count { return a.0.label.count < b.0.label.count }
            return a.0.label < b.0.label
        }
        .prefix(limit)
        .map(\.0)
    }

    /// `{$1}{$2}` → (`{}{}`, offset of $1)
    static func expand(_ template: String) -> (String, Int?) {
        var output = ""
        var cursor: Int?
        var chars = Array(template)
        if chars == ["$", "1"] { chars = [] }
        var i = 0
        while i < chars.count {
            if chars[i] == "$", i + 1 < chars.count, chars[i + 1].isNumber {
                if chars[i + 1] == "1" { cursor = output.utf16.count }
                i += 2
                continue
            }
            output.append(chars[i])
            i += 1
        }
        return (output, output.isEmpty ? nil : cursor)
    }

    // MARK: - Token under the cursor (for jump to definition)

    nonisolated enum Token: Equatable, Sendable {
        case command(String)
        case label(String)
        case citation(String)
        case environment(String)
        case file(String, CompletionRequest.ArgumentKind)
    }

    static func token(in text: NSString, at location: Int) -> Token? {
        guard location >= 0, location <= text.length else { return nil }

        // A command: cursor anywhere inside "\name" (or right after it).
        var start = location
        if start < text.length, text.character(at: start) == backslash { start += 1 }
        while start > 0, isCommandCharacter(text.character(at: start - 1)) { start -= 1 }
        var end = max(start, location)
        while end < text.length, isCommandCharacter(text.character(at: end)) { end += 1 }
        if start > 0, text.character(at: start - 1) == backslash, end > start {
            return .command(text.substring(with: NSRange(location: start, length: end - start)))
        }

        // A word inside a brace argument.
        guard let argument = argument(in: text, at: location) else { return nil }
        var wordStart = location
        while wordStart > argument.contentStart, ![comma, openBrace].contains(text.character(at: wordStart - 1)) {
            wordStart -= 1
        }
        var wordEnd = location
        while wordEnd < text.length, ![comma, closeBrace, newline].contains(text.character(at: wordEnd)) { wordEnd += 1 }
        let word = text.substring(with: NSRange(location: wordStart, length: wordEnd - wordStart))
            .trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return nil }

        switch argumentKind(for: argument.command) {
        case .label: return .label(word)
        case .citation: return .citation(word)
        case .beginEnvironment, .endEnvironment: return .environment(word)
        case .texFile: return .file(word, .texFile)
        case .graphicsFile: return .file(word, .graphicsFile)
        case .bibFile: return .file(word, .bibFile)
        case .other: return nil
        }
    }

    // MARK: - Characters

    private static let backslash: unichar = 0x5C
    private static let openBrace: unichar = 0x7B
    private static let closeBrace: unichar = 0x7D
    private static let openBracket: unichar = 0x5B
    private static let closeBracket: unichar = 0x5D
    private static let comma: unichar = 0x2C
    private static let newline: unichar = 0x0A
    private static let star: unichar = 0x2A

    static func isLetter(_ c: unichar) -> Bool {
        (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)
    }

    static func isCommandCharacter(_ c: unichar) -> Bool {
        isLetter(c) || c == 0x40 /* @ */
    }

    private static func isSpace(_ c: unichar) -> Bool { c == 0x20 || c == 0x09 }

    /// `\\` (line break) followed by letters is not a command.
    private static func isEscapedBackslash(_ text: NSString, at index: Int) -> Bool {
        var count = 0
        var i = index - 1
        while i >= 0, text.character(at: i) == backslash { count += 1; i -= 1 }
        return count % 2 == 1
    }
}
