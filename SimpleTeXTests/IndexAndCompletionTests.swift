import Foundation
import Testing
@testable import SimpleTeX

struct SymbolParserTests {
    let file = URL(fileURLWithPath: "/p/macros.tex")

    @Test func findsMacroDefinitionsWithArgumentCounts() {
        let text = """
        \\newcommand{\\R}{\\mathbb{R}}
        \\newcommand\\norm[1]{\\lVert #1 \\rVert}
        \\DeclareMathOperator{\\Tr}{Tr}
        \\def\\pair#1#2{(#1,#2)}
        \\NewDocumentCommand \\abs {m} {|#1|}
        % \\newcommand{\\hidden}{x}
        \\newif\\ifdraft
        \\newcounter{step}
        """
        let symbols = SymbolParser.parseTeX(text, file: file)
        let byName = Dictionary(symbols.macros.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        #expect(byName["R"]?.line == 1)
        #expect(byName["norm"]?.arguments == 1)
        #expect(byName["Tr"] != nil)
        #expect(byName["pair"]?.arguments == 2)
        #expect(byName["abs"] != nil)
        #expect(byName["hidden"] == nil)
        #expect(byName["ifdraft"] != nil && byName["drafttrue"] != nil)
        #expect(byName["thestep"] != nil)
    }

    @Test func findsLabelsEnvironmentsAndPackages() {
        let text = """
        \\documentclass[11pt]{article}
        \\usepackage[utf8]{inputenc}
        \\usepackage{amsmath,
          amssymb}
        \\newtheorem{theorem}{Theorem}
        \\newenvironment{note}{\\begin{quote}}{\\end{quote}}
        \\section{Intro}\\label{sec:intro}
        """
        let symbols = SymbolParser.parseTeX(text, file: file)
        #expect(symbols.documentClass == "article")
        #expect(symbols.packages == ["inputenc", "amsmath", "amssymb"])
        #expect(symbols.environments.map(\.name) == ["theorem", "note"])
        #expect(symbols.labels.first?.name == "sec:intro")
        #expect(symbols.labels.first?.line == 7)
    }

    @Test func parsesBibEntries() {
        let bib = """
        @book{knuth1984,
          author = {Donald E. Knuth and Someone Else},
          title = {The {\\TeX}book},
          year = 1984,
        }
        @comment{ignored,}
        @article{lamport94, title="LaTeX", author="Leslie Lamport"}
        """
        let symbols = SymbolParser.parseBib(bib, file: URL(fileURLWithPath: "/p/refs.bib"))
        #expect(symbols.citations.map(\.name) == ["knuth1984", "lamport94"])
        #expect(symbols.citations[0].detail == "Donald E. Knuth — The \\TeXbook")
        #expect(symbols.citations[1].line == 7)
    }

    @Test func stripCommentsKeepsOffsets() {
        let text = "a % b\n50\\% c"
        let stripped = SymbolParser.stripComments(text)
        #expect((stripped as NSString).length == (text as NSString).length)
        #expect(stripped == "a    \n50\\% c")
    }
}

struct CompletionProviderTests {
    private func request(_ text: String) -> CompletionRequest? {
        let ns = text.replacingOccurrences(of: "|", with: "") as NSString
        let cursor = (text as NSString).range(of: "|").location
        return CompletionProvider.request(in: ns, at: cursor)
    }

    @Test func commandContext() {
        let r = request("Some \\sec|")
        #expect(r?.context == .command)
        #expect(r?.prefix == "sec")
        #expect(r?.range == NSRange(location: 5, length: 4))
        #expect(request("line break \\\\|")?.context != .command)
    }

    @Test func argumentContexts() {
        #expect(request("see \\ref{fig:|")?.context == .argument(.label, command: "ref"))
        #expect(request("see \\ref{fig:|")?.prefix == "fig:")
        #expect(request("\\cite[p.~4]{knuth, lam|")?.prefix == "lam")
        #expect(request("\\cite[p.~4]{knuth, lam|")?.context == .argument(.citation, command: "cite"))
        #expect(request("\\begin{ali|")?.context == .argument(.beginEnvironment, command: "begin"))
        #expect(request("\\includegraphics[width=3cm]{fig|")?.context == .argument(.graphicsFile, command: "includegraphics"))
        #expect(request("\\textbf{bold|")?.context == .argument(.other, command: "textbf"))
        #expect(request("plain text|") == nil)
    }

    @Test func rankingAndTemplates() {
        var symbols = CompletionSymbols()
        symbols.userMacros = [Symbol(kind: .macro, name: "norm", file: URL(fileURLWithPath: "/p/m.tex"), line: 2, arguments: 1)]
        let r = CompletionRequest(context: .command, prefix: "fr", range: NSRange(location: 0, length: 3))
        let items = CompletionProvider.items(for: r, symbols: symbols)
        #expect(items.first?.label == "\\frac")
        #expect(items.first?.insertText == "\\frac{}{}")
        #expect(items.first?.cursorOffset == 6)

        let n = CompletionRequest(context: .command, prefix: "no", range: NSRange(location: 0, length: 3))
        let user = CompletionProvider.items(for: n, symbols: symbols).first
        #expect(user?.label == "\\norm")
        #expect(user?.insertText == "\\norm{}")
        #expect(user?.cursorOffset == 6)
    }

    @Test func templateExpansion() {
        #expect(CompletionProvider.expand("{$1}{$2}") == ("{}{}", 1))
        #expect(CompletionProvider.expand("$1") == ("", nil))
    }

    @Test func tokenUnderCursor() {
        let text = "\\norm{x} see \\ref{sec:a,sec:b} \\cite{knuth}" as NSString
        #expect(CompletionProvider.token(in: text, at: 3) == .command("norm"))
        #expect(CompletionProvider.token(in: text, at: 0) == .command("norm"))
        #expect(CompletionProvider.token(in: text, at: 26) == .label("sec:b"))
        #expect(CompletionProvider.token(in: text, at: 40) == .citation("knuth"))
    }
}

struct QuickPickerTests {
    @Test func fuzzyMatching() {
        #expect(QuickPicker.fuzzyScore("intro", "introduction.tex") != nil)
        #expect(QuickPicker.fuzzyScore("itx", "intro.tex") != nil)
        #expect(QuickPicker.fuzzyScore("zz", "intro.tex") == nil)
        let prefix = QuickPicker.fuzzyScore("main", "main.tex")!
        let scattered = QuickPicker.fuzzyScore("main", "my_animation.tex")!
        #expect(prefix > scattered)
    }
}

/// Runs against the installed TeX distribution; skipped if kpsewhich isn't available.
struct PackageScannerTests {
    @Test(.enabled(if: TeXEnvironment.find("kpsewhich") != nil))
    func commonCommandsAreKnown() async {
        let defs = await PackageScanner.shared.definitions(
            documentClass: "article", packages: ["amsmath", "amssymb", "graphicx", "hyperref"])
        var known = BuiltinCommands.primitives
        known.formUnion(defs.commands)
        let common = [
            "section", "subsection", "textbf", "emph", "item", "label", "ref", "cite", "frac", "sqrt", "alpha",
            "sum", "int", "left", "right", "mathbb", "mathcal", "begin", "end", "includegraphics", "href", "url",
            "caption", "centering", "footnote", "maketitle", "tableofcontents", "textit", "eqref", "leq", "infty",
            "quad", "hspace", "vspace", "newpage", "today", "LaTeX", "cdot", "ldots", "mathrm", "text", "operatorname",
        ]
        let missing = common.filter { !known.contains($0) }
        #expect(missing.isEmpty, "Not recognised: \(missing)")
        #expect(defs.environments.isSuperset(of: ["align", "equation", "itemize", "figure"]))
    }

    @Test(.enabled(if: TeXEnvironment.find("kpsewhich") != nil))
    func popularPackageCommandsAreKnown() async {
        let packages = ["tikz", "siunitx", "booktabs", "cleveref", "xcolor", "enumitem", "geometry", "listings",
                        "biblatex", "subcaption", "mathtools", "amsthm", "microtype", "fontenc", "babel"]
        let defs = await PackageScanner.shared.definitions(documentClass: "article", packages: packages)
        var known = BuiltinCommands.primitives
        known.formUnion(defs.commands)
        let used = [
            "draw", "node", "fill", "usetikzlibrary", "tikzset", "SI", "qty", "num", "unit", "toprule", "midrule",
            "bottomrule", "cref", "Cref", "textcolor", "definecolor", "color", "setlist", "geometry", "lstinline",
            "lstset", "addbibresource", "printbibliography", "parencite", "textcite", "autocite", "mathclap",
            "coloneqq", "DeclarePairedDelimiter", "newtheorem", "theoremstyle", "qedhere", "subcaptionbox",
        ]
        let missing = used.filter { !known.contains($0) }
        #expect(missing.isEmpty, "Not recognised: \(missing)")
    }
}
