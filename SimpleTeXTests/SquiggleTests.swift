import AppKit
import Testing
@testable import SimpleTeX

@MainActor
struct SquiggleTests {
    @Test func problemsAreMarkedForWavyLinesNotDottedUnderlines() {
        let storage = NSTextStorage(string: "See \\foo and \\ref{nolabel}.")
        var highlighter = LaTeXHighlighter(theme: .light, font: .monospacedSystemFont(ofSize: 13, weight: .regular))
        highlighter.context.checkCommands = true
        highlighter.context.checkReferences = true
        highlighter.context.knownCommands = ["ref"]
        highlighter.highlightAll(storage)
        let ns = storage.string as NSString
        #expect(storage.attribute(.texIssue, at: ns.range(of: "foo").location, effectiveRange: nil) != nil)
        #expect(storage.attribute(.texIssue, at: ns.range(of: "nolabel").location, effectiveRange: nil) != nil)
        #expect(storage.attribute(.underlineStyle, at: ns.range(of: "foo").location, effectiveRange: nil) == nil)
    }

    @Test func rehighlightingKeepsSpellingMarks() {
        let storage = NSTextStorage(string: "A misspeled word")
        let highlighter = LaTeXHighlighter(theme: .light, font: .monospacedSystemFont(ofSize: 13, weight: .regular))
        let word = (storage.string as NSString).range(of: "misspeled")
        storage.addAttribute(.texSpelling, value: true, range: word)
        highlighter.highlightAll(storage)
        #expect(storage.attribute(.texSpelling, at: word.location, effectiveRange: nil) != nil)
    }

    @Test func spellingResultsBecomeMarksAndSkipCommands() {
        let editor = EditorController(text: "Teh \\textbf{wrods} and \\mispeledcommand")
        let ns = editor.text as NSString
        let results = ["Teh", "wrods", "mispeledcommand"].map {
            NSTextCheckingResult.spellCheckingResult(range: ns.range(of: $0))
        }
        let returned = editor.textView(editor.textView, didCheckTextIn: NSRange(location: 0, length: ns.length),
                                       types: NSTextCheckingResult.CheckingType.spelling.rawValue, options: [:],
                                       results: results, orthography: NSOrthography.defaultOrthography(forLanguage: "en"),
                                       wordCount: 4)
        // AppKit gets no spelling results (so it draws no dotted line); we mark prose words only.
        #expect(returned.isEmpty)
        let storage = editor.textView.textStorage!
        #expect(storage.attribute(.texSpelling, at: ns.range(of: "Teh").location, effectiveRange: nil) != nil)
        #expect(storage.attribute(.texSpelling, at: ns.range(of: "wrods").location, effectiveRange: nil) != nil)
        #expect(storage.attribute(.texSpelling, at: ns.range(of: "mispeledcommand").location, effectiveRange: nil) == nil)
        #expect(editor.textView.misspelledRange(at: ns.range(of: "wrods").location + 2) == ns.range(of: "wrods"))
    }
}
