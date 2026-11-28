import AppKit

extension NSAttributedString.Key {
    /// Color of a wavy underline for a command or reference problem (drawn by LaTeXTextView).
    static let texIssue = NSAttributedString.Key("SimpleTeXIssue")
    /// Marks a misspelled word (drawn as a wavy underline by LaTeXTextView).
    static let texSpelling = NSAttributedString.Key("SimpleTeXSpelling")
}

/// What the highlighter knows about the project, for checking commands and references.
struct HighlightContext {
    var checkCommands = false        // only once packages are scanned, and only in .tex files
    var checkReferences = false
    var checkCitations = false
    var knownCommands: Set<String> = []
    var userMacros: [String: Symbol] = [:]
    var labelCounts: [String: Int] = [:]
    var citations: Set<String> = []
}

/// Regex-based LaTeX highlighting, applied per paragraph as you type. Also underlines unknown
/// commands, undefined references, duplicate labels and missing citations, and indents wrapped lines.
///
/// It doesn't understand math spanning several lines or verbatim environments; a tree-sitter
/// grammar would be the next step.
struct LaTeXHighlighter {
    private struct Rule {
        let regex: NSRegularExpression
        let group: Int
        let color: KeyPath<Theme, String>
    }

    private static let rules: [Rule] = [
        Rule(regex: try! NSRegularExpression(pattern: #"\$\$.*?\$\$|\$(?:\\.|[^$\\])+\$|\\\(.*?\\\)|\\\[.*?\\\]"#),
             group: 0, color: \.math),
        Rule(regex: try! NSRegularExpression(pattern: #"[{}\[\]]"#), group: 0, color: \.bracket),
        Rule(regex: try! NSRegularExpression(pattern: #"\\(?:[A-Za-z@]+\*?|.)"#), group: 0, color: \.command),
        Rule(regex: try! NSRegularExpression(pattern: #"\\(?:begin|end)\s*\{([^}]*)\}"#), group: 1, color: \.environment),
    ]
    private static let comment = try! NSRegularExpression(pattern: #"(?<!\\)(?:\\\\)*%.*$"#, options: .anchorsMatchLines)
    private static let commandName = try! NSRegularExpression(pattern: #"\\([A-Za-z@]+)"#)
    private static let reference = try! NSRegularExpression(
        pattern: #"\\(?:ref|eqref|pageref|autoref|cref|Cref|vref|Vref|nameref|cpageref|labelcref|subref)\*?\s*\{([^}]*)\}"#)
    private static let labelDefinition = try! NSRegularExpression(pattern: #"\\label\s*\{([^}]*)\}"#)
    private static let citation = try! NSRegularExpression(pattern: #"""
        \\(?:cite|citep|citet|citealp|citealt|citeauthor|citeyear|citeyearpar|nocite|parencite|textcite|\
        autocite|footcite|fullcite|smartcite|supercite|Cite|Citep|Citet|Parencite|Textcite|Autocite)\*?\
        \s*(?:\[[^\]]*\]\s*){0,2}\{([^}]*)\}
        """#.replacingOccurrences(of: "\\\n", with: ""))

    var theme: Theme
    var font: NSFont
    var context = HighlightContext()
    var checksFile = true   // false for .sty/.cls/.bib: no command or reference checks
    var lineSpacing = 1.2
    var tabWidth = 4

    /// Highlights the whole paragraphs touched by `range`.
    func highlight(_ storage: NSTextStorage, around range: NSRange) {
        let string = storage.string as NSString
        guard string.length > 0 else { return }
        let clamped = NSIntersectionRange(range, NSRange(location: 0, length: string.length))
        let target = string.paragraphRange(for: clamped)
        let text = storage.string

        // Reset what the highlighter owns; spelling marks belong to the spell checker and stay.
        for key: NSAttributedString.Key in [.foregroundColor, .underlineStyle, .underlineColor, .toolTip, .texIssue] {
            storage.removeAttribute(key, range: target)
        }
        storage.addAttributes([.font: font, .foregroundColor: theme.color(theme.foreground)], range: target)
        applyWrapIndent(storage, string: string, in: target)

        for rule in Self.rules {
            let color = theme.color(theme[keyPath: rule.color])
            rule.regex.enumerateMatches(in: text, range: target) { match, _, _ in
                guard let r = match?.range(at: rule.group), r.location != NSNotFound else { return }
                storage.addAttribute(.foregroundColor, value: color, range: r)
            }
        }

        var comments: [NSRange] = []
        let commentColor = theme.color(theme.comment)
        Self.comment.enumerateMatches(in: text, range: target) { match, _, _ in
            guard let r = match?.range else { return }
            comments.append(r)
            storage.addAttribute(.foregroundColor, value: commentColor, range: r)
        }

        guard checksFile else { return }
        checkCommands(storage, text: text, in: target, excluding: comments)
        checkReferences(storage, text: text, in: target, excluding: comments)
    }

    func highlightAll(_ storage: NSTextStorage) {
        storage.beginEditing()
        highlight(storage, around: NSRange(location: 0, length: storage.length))
        storage.endEditing()
    }

    // MARK: - Checks

    private func checkCommands(_ storage: NSTextStorage, text: String, in target: NSRange, excluding comments: [NSRange]) {
        let ns = text as NSString
        Self.commandName.enumerateMatches(in: text, range: target) { match, _, _ in
            guard let match, !Self.intersects(match.range, comments) else { return }
            // Skip "\\" line breaks followed by letters: "\\foo" is \\ then text.
            if match.range.location > 0, ns.character(at: match.range.location - 1) == 0x5C { return }
            let name = ns.substring(with: match.range(at: 1))
            if let macro = context.userMacros[name] {
                storage.addAttribute(.toolTip, value: "\(macro.detail)\n\(macro.file.lastPathComponent):\(macro.line)",
                                     range: match.range)
            } else if context.checkCommands, !name.contains("@"), !context.knownCommands.contains(name) {
                mark(storage, match.range, color: theme.warning, tip: "Unknown command \\\(name)")
            }
        }
    }

    private func checkReferences(_ storage: NSTextStorage, text: String, in target: NSRange, excluding comments: [NSRange]) {
        let ns = text as NSString
        if context.checkReferences {
            Self.reference.enumerateMatches(in: text, range: target) { match, _, _ in
                guard let match, !Self.intersects(match.range, comments) else { return }
                for (key, range) in Self.keys(in: ns, list: match.range(at: 1)) where context.labelCounts[key] == nil {
                    mark(storage, range, color: theme.error, tip: "Undefined reference “\(key)”")
                }
            }
            Self.labelDefinition.enumerateMatches(in: text, range: target) { match, _, _ in
                guard let match, !Self.intersects(match.range, comments) else { return }
                let r = match.range(at: 1)
                let key = ns.substring(with: r).trimmingCharacters(in: .whitespaces)
                if let count = context.labelCounts[key], count > 1 {
                    mark(storage, r, color: theme.warning, tip: "Label “\(key)” is defined \(count) times")
                }
            }
        }
        if context.checkCitations {
            Self.citation.enumerateMatches(in: text, range: target) { match, _, _ in
                guard let match, !Self.intersects(match.range, comments) else { return }
                for (key, range) in Self.keys(in: ns, list: match.range(at: 1))
                where key != "*" && !context.citations.contains(key) {
                    mark(storage, range, color: theme.error, tip: "No bibliography entry “\(key)”")
                }
            }
        }
    }

    private func mark(_ storage: NSTextStorage, _ range: NSRange, color: String, tip: String) {
        storage.addAttributes([
            .texIssue: theme.color(color),
            .toolTip: tip,
        ], range: range)
    }

    /// Splits "a, b,c" into keys with their ranges.
    private static func keys(in ns: NSString, list: NSRange) -> [(String, NSRange)] {
        var result: [(String, NSRange)] = []
        var start = list.location
        let end = NSMaxRange(list)
        var i = list.location
        while i <= end {
            if i == end || ns.character(at: i) == 0x2C {
                var s = start, e = i
                while s < e, ns.character(at: s) == 0x20 || ns.character(at: s) == 0x0A { s += 1 }
                while e > s, ns.character(at: e - 1) == 0x20 || ns.character(at: e - 1) == 0x0A { e -= 1 }
                if e > s {
                    let r = NSRange(location: s, length: e - s)
                    result.append((ns.substring(with: r), r))
                }
                start = i + 1
            }
            i += 1
        }
        return result
    }

    private static func intersects(_ range: NSRange, _ ranges: [NSRange]) -> Bool {
        ranges.contains { NSIntersectionRange($0, range).length > 0 || $0.location == range.location }
    }

    // MARK: - Wrapped-line indent

    /// Paragraph style for a line indented by `indentColumns`: wrapped continuation lines line up
    /// with the line's own indentation (plus two columns).
    func paragraphStyle(indentColumns: Int) -> NSParagraphStyle {
        let spaceWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
        let style = NSMutableParagraphStyle()
        style.defaultTabInterval = spaceWidth * CGFloat(max(1, tabWidth))
        style.tabStops = []
        style.headIndent = spaceWidth * CGFloat(indentColumns + 2)
        style.lineHeightMultiple = max(1, lineSpacing)
        return style
    }

    private func applyWrapIndent(_ storage: NSTextStorage, string: NSString, in target: NSRange) {
        var cache: [Int: NSParagraphStyle] = [:]
        var location = target.location
        while location < NSMaxRange(target) {
            let paragraph = string.paragraphRange(for: NSRange(location: location, length: 0))
            var columns = 0
            var i = paragraph.location
            while i < NSMaxRange(paragraph) {
                let c = string.character(at: i)
                if c == 0x20 { columns += 1 } else if c == 0x09 { columns += tabWidth } else { break }
                i += 1
            }
            let style = cache[columns] ?? paragraphStyle(indentColumns: columns)
            cache[columns] = style
            storage.addAttribute(.paragraphStyle, value: style, range: paragraph)
            location = NSMaxRange(paragraph)
            if paragraph.length == 0 { break }
        }
    }
}
