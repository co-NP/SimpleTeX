import AppKit
import Testing
@testable import SimpleTeX

/// Drives a real EditorController/NSTextView (the tests run inside the app).
@MainActor
struct EditorBehaviorTests {
    private func editor(_ text: String, cursor: Int? = nil) -> EditorController {
        let editor = EditorController(text: text)
        editor.textView.setSelectedRange(NSRange(location: cursor ?? (text as NSString).length, length: 0))
        return editor
    }

    private func type(_ text: String, in editor: EditorController) {
        for char in text { editor.textView.insertText(String(char), replacementRange: NSRange(location: NSNotFound, length: 0)) }
    }

    @Test func newlineAfterBeginInsertsEnd() {
        let e = editor("  \\begin{itemize}")
        _ = e.handleNewline()
        #expect(e.text == "  \\begin{itemize}\n    \\item \n  \\end{itemize}")
        #expect(e.textView.selectedRange().location == ("  \\begin{itemize}\n    \\item " as NSString).length)
    }

    @Test func newlineDoesNotDuplicateExistingEnd() {
        let text = "\\begin{equation}\n\\end{equation}"
        let e = editor(text, cursor: ("\\begin{equation}" as NSString).length)
        _ = e.handleNewline()
        #expect(e.text == "\\begin{equation}\n\n\\end{equation}")
    }

    @Test func newlineKeepsIndentation() {
        let e = editor("    indented")
        _ = e.handleNewline()
        #expect(e.text == "    indented\n    ")
    }

    @Test func bracesArePairedAndSkipped() {
        let e = editor("\\textbf")
        type("{x}", in: e)
        #expect(e.text == "\\textbf{x}")
        #expect(e.textView.selectedRange().location == 10)
    }

    @Test func escapedBraceIsNotPaired() {
        let e = editor("\\")
        type("{", in: e)
        #expect(e.text == "\\{")
    }

    @Test func toggleCommentRoundTrip() {
        let text = "one\n  two\n\nthree"
        let e = editor(text, cursor: 0)
        e.textView.setSelectedRange(NSRange(location: 0, length: (text as NSString).length))
        e.toggleComment()
        #expect(e.text == "% one\n%   two\n\n% three")
        e.textView.setSelectedRange(NSRange(location: 0, length: (e.text as NSString).length))
        e.toggleComment()
        #expect(e.text == text)
    }

    @Test func multipleCursorsTypeAndDelete() {
        let e = editor("a\nb\nc", cursor: 1)
        e.textView.setCursors([NSRange(location: 1, length: 0), NSRange(location: 3, length: 0), NSRange(location: 5, length: 0)])
        type("X", in: e)
        #expect(e.text == "aX\nbX\ncX")
        e.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(e.text == "a\nb\nc")
        #expect(e.textView.allSelections.count == 3)
    }

    @Test func selectNextOccurrenceAddsCursor() {
        let e = editor("foo bar foo baz foo", cursor: 0)
        e.textView.setSelectedRange(NSRange(location: 0, length: 3))
        e.textView.selectNextOccurrence()
        e.textView.selectNextOccurrence()
        #expect(e.textView.allSelections.count == 3)
        type("x", in: e)
        #expect(e.text == "x bar x baz x")
    }

    @Test func linkedEnvironmentRename() async throws {
        let text = "\\begin{itemize}\n\\item a\n\\end{itemize}"
        let e = editor(text, cursor: ("\\begin{itemize" as NSString).length)
        e.updateLinkedEnvironment()
        #expect(e.linkedEnvironment != nil)
        // Rename "itemize" -> "itemizex": the mirror edit is applied on the next run-loop turn.
        type("x", in: e)
        try await Task.sleep(for: .milliseconds(50))
        #expect(e.text == "\\begin{itemizex}\n\\item a\n\\end{itemizex}")
    }

    @Test func bracketMatching() {
        let e = editor("\\frac{a}{b{c}}", cursor: 9)   // just after the second "{"
        e.updateBracketMatch()
        #expect(e.textView.bracketRanges == [NSRange(location: 8, length: 1), NSRange(location: 13, length: 1)])
    }

    @Test func regexReplaceAllIsOneUndoStep() {
        let e = editor("x1 x22 y3")
        let find = e.find
        find.isVisible = true
        find.isRegex = true
        find.query = #"x(\d+)"#
        find.replacement = "n$1"
        find.refresh(selectNearest: false)
        #expect(find.matchCount == 2)
        find.replaceAll()
        #expect(e.text == "n1 n22 y3")
        e.textView.undoManager?.undo()
        #expect(e.text == "x1 x22 y3")
    }

    @Test func beginCompletionInsertsEnvironment() {
        let e = editor("\\begin{al")
        let request = CompletionProvider.request(in: e.text as NSString, at: (e.text as NSString).length)!
        let item = CompletionItem(kind: .environment, label: "align", insertText: "align", cursorOffset: nil)
        e.insertCompletion(item, for: request)
        #expect(e.text == "\\begin{align}\n  \n\\end{align}")
        #expect(e.textView.selectedRange().location == ("\\begin{align}\n  " as NSString).length)
    }
}
