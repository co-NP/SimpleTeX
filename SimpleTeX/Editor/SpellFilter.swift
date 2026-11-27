import Foundation

/// Decides which spelling results to keep, so only prose is checked:
/// command names, math, and arguments such as `\label{...}` or `\usepackage{...}` are skipped.
///
/// Spell checking of command names (flagging unknown macros) comes later, once the editor
/// knows the commands defined by loaded packages and by the project.
nonisolated enum SpellFilter {
    static let nonProseArguments: Set<String> = [
        "label", "ref", "eqref", "pageref", "autoref", "cref", "Cref", "cite", "citep", "citet", "nocite",
        "usepackage", "RequirePackage", "documentclass", "input", "include", "includeonly", "subfile",
        "includegraphics", "bibliography", "bibliographystyle", "addbibresource", "begin", "end",
        "url", "href", "newcommand", "renewcommand", "providecommand", "newenvironment", "renewenvironment",
        "DeclareMathOperator", "def", "let", "color", "textcolor", "hypersetup", "graphicspath", "pgfplotsset",
        "tikzset", "usetikzlibrary", "setlength", "addtolength", "newtheorem", "verb",
    ]

    static func shouldCheck(_ range: NSRange, in string: NSString) -> Bool {
        guard range.location != NSNotFound, range.location <= string.length else { return true }
        // Part of a command name: \foo
        if range.location > 0, string.character(at: range.location - 1) == 0x5C { return false }

        let paragraph = string.paragraphRange(for: NSRange(location: range.location, length: 0))
        let before = string.substring(with: NSRange(location: paragraph.location,
                                                    length: range.location - paragraph.location))
        if isInComment(before) || isInInlineMath(before) { return false }
        if let command = enclosingCommand(before), nonProseArguments.contains(command) { return false }
        return true
    }

    private static func isInComment(_ before: String) -> Bool {
        OutlineParser.stripComment(before).count < before.count
    }

    /// Odd number of unescaped `$` before the word on this paragraph.
    private static func isInInlineMath(_ before: String) -> Bool {
        var count = 0
        var escaped = false
        for c in before {
            if c == "\\" { escaped.toggle(); continue }
            if c == "$" && !escaped { count += 1 }
            escaped = false
        }
        return count % 2 == 1
    }

    /// Name of the command whose `{...}` or `[...]` argument contains the word, if any.
    private static func enclosingCommand(_ before: String) -> String? {
        let chars = Array(before)
        var depth = 0
        var i = chars.count - 1
        while i >= 0 {
            let c = chars[i]
            if c == "}" || c == "]" { depth += 1 }
            if c == "{" || c == "[" {
                if depth == 0 {
                    // Skip earlier argument groups like \newcommand{\x}[1]{...}
                    var j = i - 1
                    while j >= 0, chars[j] == "}" || chars[j] == "]" || chars[j] == "*" {
                        j = skipGroupBackwards(chars, from: j)
                    }
                    let end = j
                    while j >= 0, chars[j].isLetter || chars[j] == "@" { j -= 1 }
                    if j >= 0, chars[j] == "\\", end > j {
                        return String(chars[(j + 1)...end])
                    }
                    return nil
                }
                depth -= 1
            }
            i -= 1
        }
        return nil
    }

    /// Given the index of a closing `}`/`]` (or `*`), returns the index just before its matching opener.
    private static func skipGroupBackwards(_ chars: [Character], from index: Int) -> Int {
        if chars[index] == "*" { return index - 1 }
        let close = chars[index]
        let open: Character = close == "}" ? "{" : "["
        var depth = 0
        var i = index
        while i >= 0 {
            if chars[i] == close { depth += 1 }
            if chars[i] == open {
                depth -= 1
                if depth == 0 { return i - 1 }
            }
            i -= 1
        }
        return -1
    }
}
