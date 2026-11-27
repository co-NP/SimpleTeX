import Foundation

/// Something defined somewhere in the project: a macro, environment, label or bibliography entry.
nonisolated struct Symbol: Hashable, Sendable {
    enum Kind: Sendable, Hashable { case macro, environment, label, citation }

    let kind: Kind
    let name: String
    let file: URL
    let line: Int          // 1-based
    var detail = ""        // definition source line, or "Author — Title" for citations
    var arguments = 0      // for macros: number of mandatory arguments
}

nonisolated struct FileSymbols: Sendable, Equatable {
    var macros: [Symbol] = []
    var environments: [Symbol] = []
    var labels: [Symbol] = []
    var citations: [Symbol] = []
    var packages: [String] = []
    var documentClass: String?
}

/// Extracts definitions from `.tex`/`.sty`/`.cls` and `.bib` sources with regular expressions.
nonisolated enum SymbolParser {
    // \newcommand{\foo}, \newcommand\foo, \DeclareMathOperator{\foo}, \NewDocumentCommand \foo, \newlength{\foo}, ...
    static let commandDefinition = try! NSRegularExpression(pattern: #"""
        \\(?:newcommand|renewcommand|providecommand|DeclareRobustCommand|NewDocumentCommand|RenewDocumentCommand|\
        ProvideDocumentCommand|DeclareDocumentCommand|NewExpandableDocumentCommand|DeclareExpandableDocumentCommand|\
        NewCommandCopy|RenewCommandCopy|DeclareCommandCopy|DeclareMathOperator|newrobustcmd|renewrobustcmd|\
        DeclarePairedDelimiterXPP|DeclarePairedDelimiterX|DeclarePairedDelimiter|DeclareTextFontCommand|\
        DeclareOldFontCommand|DeclareMathSymbol|DeclareTextCommandDefault|DeclareTextCommand|DeclareTextSymbol|\
        DeclareMathAlphabet|DeclareSymbolFontAlphabet|DeclareMathDelimiter|DeclareMathAccent|DeclareMathRadical|\
        DeclareTextAccent|DeclareTextCompositeCommand|DeclareTextComposite|ProvideTextCommandDefault|\
        newlength|newsavebox|newcount|newdimen|newskip|newmuskip|newtoks|newbox|newread|newwrite|newfam|\
        newlanguage|newinsert|newcolumntype|newfontfamily|setmainfont|newacronym|newglossaryentry)\
        \*?\s*\{?\s*\\([A-Za-z@]+)
        """#.replacingOccurrences(of: "\\\n", with: ""))

    // \def\foo, \gdef\foo, \let\foo, \chardef\foo, ...
    static let primitiveDefinition = try! NSRegularExpression(
        pattern: #"\\(?:[gex]?def|let|futurelet|chardef|mathchardef|countdef|dimendef|skipdef|toksdef|font)\s*\\([A-Za-z@]+)"#)
    static let newif = try! NSRegularExpression(pattern: #"\\newif\s*\\if([A-Za-z@]+)"#)
    // Package-specific definers: \lst@UserCommand\lstset, \DeclareCiteCommand{\parencite}, \newrobustcmd\foo
    static let genericDefinition = try! NSRegularExpression(
        pattern: #"\\[A-Za-z@]*(?:Command|command|cmd|Macro)[A-Za-z@]*\*?\s*\{?\s*\\([A-Za-z@]+)"#)
    // \@namedef{foo}, \csdef{foo}, \csgdef{foo}
    static let namedDefinition = try! NSRegularExpression(
        pattern: #"\\(?:@namedef|csdef|csgdef|csedef|csxdef|cslet|csletcs)\s*\{([A-Za-z@]+)\}"#)
    static let newcounter = try! NSRegularExpression(pattern: #"\\newcounter\s*\{([A-Za-z@]+)\}"#)

    static let environmentDefinition = try! NSRegularExpression(pattern: #"""
        \\(?:newenvironment|renewenvironment|NewDocumentEnvironment|RenewDocumentEnvironment|\
        ProvideDocumentEnvironment|DeclareDocumentEnvironment|newtheorem|declaretheorem|newmdenv|newtcolorbox|\
        newtcbtheorem|NewTColorBox|lstnewenvironment|newfloat|DeclareFloatingEnvironment|newmintedfile|newminted)\
        \*?\s*(?:\[[^\]]*\])?\s*\{([^}\\]+)\}
        """#.replacingOccurrences(of: "\\\n", with: ""))

    static let argumentCount = try! NSRegularExpression(pattern: #"^\s*\}?\s*\[(\d)\]"#)
    static let label = try! NSRegularExpression(pattern: #"\\label\s*\{([^}]+)\}"#)
    static let bibitem = try! NSRegularExpression(pattern: #"\\bibitem\s*(?:\[[^\]]*\])?\s*\{([^}]+)\}"#)
    static let package = try! NSRegularExpression(
        pattern: #"\\(?:usepackage|RequirePackage|RequirePackageWithOptions)\s*(?:\[[^\]]*\])?\s*\{([^}]+)\}"#)
    static let documentClass = try! NSRegularExpression(
        pattern: #"\\(?:documentclass|LoadClass|LoadClassWithOptions)\s*(?:\[[^\]]*\])?\s*\{([^}]+)\}"#)
    static let input = try! NSRegularExpression(
        pattern: #"\\(?:input|InputIfFileExists|@input|@@input)\s*\{?\s*([A-Za-z0-9_.\-/]+\.(?:tex|ltx|def|cfg|fd|code\.tex))"#)

    static let bibEntry = try! NSRegularExpression(pattern: #"@\s*([A-Za-z]+)\s*[{(]\s*([^,\s{}()]+)\s*,"#)
    static let bibField = try! NSRegularExpression(
        pattern: #"\b(title|author)\s*=\s*[{"]((?:[^{}"]|\{(?:[^{}]|\{[^{}]*\})*\})*)[}"]"#, options: .caseInsensitive)

    // MARK: - TeX sources

    static func parseTeX(_ text: String, file: URL) -> FileSymbols {
        let stripped = stripComments(text)
        let ns = stripped as NSString
        let index = LineIndex(ns)
        let all = NSRange(location: 0, length: ns.length)
        var result = FileSymbols()

        func lineOf(_ location: Int) -> Int { index.line(at: location) + 1 }
        func sourceLine(_ location: Int) -> String {
            let r = index.range(ofLine: index.line(at: location))
            return String(ns.substring(with: r).trimmingCharacters(in: .whitespaces).prefix(140))
        }

        for m in commandDefinition.matches(in: stripped, range: all) {
            let nameRange = m.range(at: 1)
            let rest = NSRange(location: NSMaxRange(nameRange), length: min(12, ns.length - NSMaxRange(nameRange)))
            let args = argumentCount.firstMatch(in: stripped, range: rest).map { Int(ns.substring(with: $0.range(at: 1))) ?? 0 } ?? 0
            result.macros.append(Symbol(kind: .macro, name: ns.substring(with: nameRange), file: file,
                                        line: lineOf(m.range.location), detail: sourceLine(m.range.location),
                                        arguments: args))
        }
        for m in primitiveDefinition.matches(in: stripped, range: all) {
            let nameRange = m.range(at: 1)
            // \def\foo#1#2 → two arguments
            var args = 0
            var i = NSMaxRange(nameRange)
            while i + 1 < ns.length, ns.character(at: i) == 0x23 /* # */ { args += 1; i += 2 }
            result.macros.append(Symbol(kind: .macro, name: ns.substring(with: nameRange), file: file,
                                        line: lineOf(m.range.location), detail: sourceLine(m.range.location),
                                        arguments: args))
        }
        for m in newif.matches(in: stripped, range: all) {
            let base = ns.substring(with: m.range(at: 1))
            for name in ["if" + base, base + "true", base + "false"] {
                result.macros.append(Symbol(kind: .macro, name: name, file: file, line: lineOf(m.range.location),
                                            detail: sourceLine(m.range.location)))
            }
        }
        for m in newcounter.matches(in: stripped, range: all) {
            result.macros.append(Symbol(kind: .macro, name: "the" + ns.substring(with: m.range(at: 1)), file: file,
                                        line: lineOf(m.range.location), detail: sourceLine(m.range.location)))
        }
        for m in environmentDefinition.matches(in: stripped, range: all) {
            let name = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            result.environments.append(Symbol(kind: .environment, name: name, file: file,
                                              line: lineOf(m.range.location), detail: sourceLine(m.range.location)))
        }
        for m in label.matches(in: stripped, range: all) {
            let name = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            result.labels.append(Symbol(kind: .label, name: name, file: file,
                                        line: lineOf(m.range.location), detail: sourceLine(m.range.location)))
        }
        for m in bibitem.matches(in: stripped, range: all) {
            let name = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            result.citations.append(Symbol(kind: .citation, name: name, file: file,
                                           line: lineOf(m.range.location), detail: sourceLine(m.range.location)))
        }
        for m in package.matches(in: stripped, range: all) {
            result.packages += splitList(ns.substring(with: m.range(at: 1)))
        }
        if let m = documentClass.firstMatch(in: stripped, range: all) {
            result.documentClass = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
        }
        return result
    }

    /// Names defined by a package or class file, plus the files it loads. Used for known-command checks.
    static func definitions(inPackageSource text: String) -> (commands: Set<String>, environments: Set<String>,
                                                             packages: [String], classes: [String], inputs: [String]) {
        let stripped = stripComments(text)
        let ns = stripped as NSString
        let all = NSRange(location: 0, length: ns.length)
        var commands = Set<String>()
        var environments = Set<String>()
        for regex in [commandDefinition, primitiveDefinition, genericDefinition, namedDefinition] {
            for m in regex.matches(in: stripped, range: all) { commands.insert(ns.substring(with: m.range(at: 1))) }
        }
        for m in newif.matches(in: stripped, range: all) {
            let base = ns.substring(with: m.range(at: 1))
            commands.formUnion(["if" + base, base + "true", base + "false"])
        }
        for m in newcounter.matches(in: stripped, range: all) {
            commands.insert("the" + ns.substring(with: m.range(at: 1)))
        }
        for m in environmentDefinition.matches(in: stripped, range: all) {
            environments.insert(ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces))
        }
        // \newenvironment{foo} makes \foo and \endfoo; LaTeX also defines environments as \def\foo + \def\endfoo.
        for name in commands where name.hasPrefix("end") && name.count > 3 {
            let env = String(name.dropFirst(3))
            if commands.contains(env) { environments.insert(env) }
        }
        let packages = package.matches(in: stripped, range: all).flatMap { splitList(ns.substring(with: $0.range(at: 1))) }
        let classes = documentClass.matches(in: stripped, range: all).map {
            ns.substring(with: $0.range(at: 1)).trimmingCharacters(in: .whitespaces)
        }
        let inputs = input.matches(in: stripped, range: all).map { ns.substring(with: $0.range(at: 1)) }
        return (commands, environments, packages, classes, inputs)
    }

    // MARK: - BibTeX

    static func parseBib(_ text: String, file: URL) -> FileSymbols {
        let ns = text as NSString
        let index = LineIndex(ns)
        var result = FileSymbols()
        let matches = bibEntry.matches(in: text, range: NSRange(location: 0, length: ns.length))
        for (i, m) in matches.enumerated() {
            let type = ns.substring(with: m.range(at: 1)).lowercased()
            guard !["comment", "string", "preamble"].contains(type) else { continue }
            let key = ns.substring(with: m.range(at: 2))
            let end = i + 1 < matches.count ? matches[i + 1].range.location : ns.length
            let body = NSRange(location: NSMaxRange(m.range), length: end - NSMaxRange(m.range))
            var fields: [String: String] = [:]
            for f in bibField.matches(in: text, range: body) {
                let value = ns.substring(with: f.range(at: 2))
                    .replacingOccurrences(of: "[{}]", with: "", options: .regularExpression)
                    .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                fields[ns.substring(with: f.range(at: 1)).lowercased()] = value
            }
            let author = fields["author"].map { $0.components(separatedBy: " and ").first ?? $0 } ?? ""
            let detail = [author, fields["title"] ?? ""].filter { !$0.isEmpty }.joined(separator: " — ")
            result.citations.append(Symbol(kind: .citation, name: key, file: file,
                                           line: index.line(at: m.range.location) + 1, detail: detail))
        }
        return result
    }

    // MARK: - Helpers

    /// Blanks out comments while keeping offsets and line numbers intact.
    static func stripComments(_ text: String) -> String {
        guard text.contains("%") else { return text }
        var output = String()
        output.reserveCapacity(text.utf8.count)
        var inComment = false
        var backslashes = 0
        for char in text {
            if char == "\n" {
                inComment = false
                backslashes = 0
                output.append(char)
                continue
            }
            if inComment {
                output.append(char.utf16.count == 1 ? " " : char)   // keep UTF-16 length
                continue
            }
            if char == "%" && backslashes % 2 == 0 {
                inComment = true
                output.append(" ")
                continue
            }
            backslashes = char == "\\" ? backslashes + 1 : 0
            output.append(char)
        }
        return output
    }

    private static func splitList(_ list: String) -> [String] {
        list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
