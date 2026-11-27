import Foundation
import Testing
@testable import SimpleTeX

struct LogParserTests {
    let base = URL(fileURLWithPath: "/tmp/thesis")

    @Test func fileLineErrorWithUndefinedCommand() {
        let log = """
        (./main.tex
        (./chapters/intro.tex
        ./chapters/intro.tex:15: Undefined control sequence.
        l.15   \\norm{x}_2 \\leq \\cnst

        ))
        """
        let issues = LogParser.parse(log, baseDirectory: base)
        #expect(issues.count == 1)
        #expect(issues[0].severity == .error)
        #expect(issues[0].message == "Undefined control sequence \\cnst")
        #expect(issues[0].file?.path == "/tmp/thesis/chapters/intro.tex")
        #expect(issues[0].line == 15)
    }

    @Test func warningIsAttributedToCurrentFile() {
        let log = """
        (./main.tex (/usr/local/texlive/tex/latex/base/article.cls
        Document Class: article 2024/06/29 v1.4n Standard LaTeX document class
        ) (./chapters/methods.tex
        LaTeX Warning: Reference `fig:setup' on page 3 undefined on input line 42.
        ) (./chapters/results.tex)
        """
        let issues = LogParser.parse(log, baseDirectory: base)
        #expect(issues.count == 1)
        #expect(issues[0].severity == .warning)
        #expect(issues[0].file?.lastPathComponent == "methods.tex")
        #expect(issues[0].line == 42)
    }

    @Test func packageWarningContinuationLines() {
        let log = """
        (./main.tex
        Package hyperref Warning: Token not allowed in a PDF string (Unicode):
        (hyperref)                removing `math shift' on input line 7.
        )
        """
        let issues = LogParser.parse(log, baseDirectory: base)
        #expect(issues.count == 1)
        #expect(issues[0].message.contains("removing `math shift'"))
        #expect(issues[0].line == 7)
        #expect(issues[0].file?.lastPathComponent == "main.tex")
    }

    @Test func badBoxContentsDoNotBreakFileStack() {
        let log = """
        (./main.tex (./intro.tex
        Overfull \\hbox (12.3pt too wide) in paragraph at lines 10--12
        []\\OT1/cmr/m/n/10 some text with ) a stray paren

        LaTeX Warning: Citation `knuth' on page 1 undefined on input line 20.
        ))
        """
        let issues = LogParser.parse(log, baseDirectory: base)
        let warning = issues.first { $0.severity == .warning }
        let badBox = issues.first { $0.severity == .badBox }
        #expect(warning?.file?.lastPathComponent == "intro.tex")
        #expect(badBox?.line == 10)
        // Errors and warnings sort before bad boxes.
        #expect(issues.first?.severity == .warning)
    }

    @Test func emergencyStopIsDroppedWhenARealErrorExists() {
        let log = """
        (./main.tex
        ./main.tex:3: LaTeX Error: File `missing.sty' not found.
        ./main.tex:3: Emergency stop.
        )
        """
        let issues = LogParser.parse(log, baseDirectory: base)
        #expect(issues.count == 1)
        #expect(issues[0].message.contains("missing.sty"))
    }
}

struct OutlineParserTests {
    @Test func followsIncludesInOrder() {
        let files: [String: String] = [
            "/p/main.tex": "\\documentclass{book}\n\\chapter{One}\n\\input{ch/two}\n\\section{Three} % \\section{Hidden}",
            "/p/ch/two.tex": "\\section*{Two}\n",
        ]
        let items = OutlineParser.outline(startingAt: URL(fileURLWithPath: "/p/main.tex")) { files[$0.path] }
        #expect(items.map(\.title) == ["One", "Two", "Three"])
        #expect(items[1].file.path == "/p/ch/two.tex")
        #expect(items[2].line == 4)
    }

    @Test func stripCommentKeepsEscapedPercent() {
        #expect(OutlineParser.stripComment("50\\% done % note") == "50\\% done ")
    }
}

struct SpellFilterTests {
    private func shouldCheck(_ word: String, in text: String) -> Bool {
        let ns = text as NSString
        return SpellFilter.shouldCheck(ns.range(of: word), in: ns)
    }

    @Test func skipsNonProse() {
        #expect(!shouldCheck("textbf", in: "Some \\textbf{bold} text"))
        #expect(!shouldCheck("seclabel", in: "See \\ref{seclabel} here"))
        #expect(!shouldCheck("alpha", in: "where $x = alpha$ holds"))
        #expect(!shouldCheck("teh", in: "text % teh comment"))
    }

    @Test func checksProse() {
        #expect(shouldCheck("teh", in: "This is teh text"))
        #expect(shouldCheck("bold", in: "Some \\textbf{bold} text"))
    }
}

struct LineIndexTests {
    @Test func lookups() {
        let index = LineIndex("ab\ncd\n\nef" as NSString)
        #expect(index.lineCount == 4)
        #expect(index.line(at: 0) == 0)
        #expect(index.line(at: 3) == 1)
        #expect(index.line(at: 6) == 2)
        #expect(index.range(ofLine: 3) == NSRange(location: 7, length: 2))
        #expect(index.range(ofLine: 2).length == 0)
    }
}
