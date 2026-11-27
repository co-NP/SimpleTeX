import Foundation

/// Computes the edits for renaming a label, citation key, macro or environment in one file.
nonisolated enum RenameRefactor {
    enum Kind: Sendable { case label, citation, macro, environment }

    private static let labelCommands = try! NSRegularExpression(pattern: #"""
        \\(?:label|ref|eqref|pageref|autoref|cref|Cref|vref|Vref|nameref|cpageref|labelcref|crefrange|Crefrange|\
        subref|zlabel|zref)\*?\s*\{([^}]*)\}
        """#.replacingOccurrences(of: "\\\n", with: ""))
    private static let citeCommands = try! NSRegularExpression(pattern: #"""
        \\(?:cite|citep|citet|citealp|citealt|citeauthor|citeyear|citeyearpar|nocite|parencite|textcite|\
        autocite|footcite|fullcite|smartcite|supercite|Cite|Citep|Citet|Parencite|Textcite|Autocite|cites|\
        parencites|textcites|bibitem)\*?\s*(?:\[[^\]]*\]\s*){0,2}\{([^}]*)\}
        """#.replacingOccurrences(of: "\\\n", with: ""))
    private static let environmentCommands = try! NSRegularExpression(pattern: #"""
        \\(?:begin|end|newenvironment|renewenvironment|NewDocumentEnvironment|RenewDocumentEnvironment|\
        ProvideDocumentEnvironment|newtheorem|declaretheorem|newtcolorbox|newmdenv)\*?\s*\{([^}]*)\}
        """#.replacingOccurrences(of: "\\\n", with: ""))
    private static let bibEntry = try! NSRegularExpression(pattern: #"@\s*[A-Za-z]+\s*[{(]\s*([^,\s{}()]+)\s*,"#)

    static func edits(in text: String, kind: Kind, old: String, new: String, isBib: Bool = false) -> [(NSRange, String)] {
        let ns = text as NSString
        let all = NSRange(location: 0, length: ns.length)
        var result: [(NSRange, String)] = []

        func replaceKeys(in list: NSRange) {
            var start = list.location
            for i in list.location...NSMaxRange(list) {
                guard i == NSMaxRange(list) || ns.character(at: i) == 0x2C else { continue }
                var s = start, e = i
                while s < e, [0x20, 0x0A, 0x09].contains(ns.character(at: s)) { s += 1 }
                while e > s, [0x20, 0x0A, 0x09].contains(ns.character(at: e - 1)) { e -= 1 }
                let r = NSRange(location: s, length: e - s)
                if r.length > 0, ns.substring(with: r) == old { result.append((r, new)) }
                start = i + 1
            }
        }

        switch kind {
        case .macro:
            let pattern = #"\\"# + NSRegularExpression.escapedPattern(for: old) + #"(?![A-Za-z@])"#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
            for m in regex.matches(in: text, range: all) {
                // Skip "\\old": that's a line break followed by text.
                var backslashes = 0
                var i = m.range.location - 1
                while i >= 0, ns.character(at: i) == 0x5C { backslashes += 1; i -= 1 }
                guard backslashes % 2 == 0 else { continue }
                result.append((NSRange(location: m.range.location + 1, length: m.range.length - 1), new))
            }
        case .label:
            for m in labelCommands.matches(in: text, range: all) { replaceKeys(in: m.range(at: 1)) }
        case .citation:
            if isBib {
                for m in bibEntry.matches(in: text, range: all) where ns.substring(with: m.range(at: 1)) == old {
                    result.append((m.range(at: 1), new))
                }
            } else {
                for m in citeCommands.matches(in: text, range: all) { replaceKeys(in: m.range(at: 1)) }
            }
        case .environment:
            for m in environmentCommands.matches(in: text, range: all) {
                let r = m.range(at: 1)
                if ns.substring(with: r).trimmingCharacters(in: .whitespaces) == old { result.append((r, new)) }
            }
        }
        return result
    }

    static func isValid(_ name: String, for kind: Kind) -> Bool {
        guard !name.isEmpty else { return false }
        switch kind {
        case .macro: return name.allSatisfy { $0.isASCII && ($0.isLetter || $0 == "@") }
        case .label, .citation: return !name.contains(where: { "{},%\\ \n#".contains($0) })
        case .environment: return !name.contains(where: { "{}\\%\n ".contains($0) })
        }
    }
}
