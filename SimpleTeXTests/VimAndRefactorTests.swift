import AppKit
import Testing
@testable import SimpleTeX

@MainActor
struct VimTests {
    /// Creates an editor with Vim on, cursor at `|`.
    private func vim(_ text: String) -> (EditorController, VimController) {
        let cursor = (text as NSString).range(of: "|").location
        let e = EditorController(text: text.replacingOccurrences(of: "|", with: ""))
        e.textView.setSelectedRange(NSRange(location: cursor, length: 0))
        e.vim.isEnabled = true
        e.textView.setSelectedRange(NSRange(location: cursor, length: 0))
        VimTests.registry[ObjectIdentifier(e.vim)] = e
        return (e, e.vim)
    }

    /// Feeds keys to Vim; in insert mode they're typed into the text view like real keystrokes.
    private func keys(_ sequence: String, _ vim: VimController) {
        for c in sequence {
            if vim.mode == .insert, let textView = vimEditors[ObjectIdentifier(vim)]?.textView {
                textView.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0))
            } else {
                vim.feed(String(c))
            }
        }
    }

    private var vimEditors: [ObjectIdentifier: EditorController] { VimTests.registry }
    nonisolated(unsafe) static var registry: [ObjectIdentifier: EditorController] = [:]

    private func cursor(_ e: EditorController) -> Int { e.textView.selectedRange().location }

    @Test func motions() {
        let (e, v) = vim("|one two three\nfour five")
        keys("w", v); #expect(cursor(e) == 4)
        keys("e", v); #expect(cursor(e) == 6)
        keys("$", v); #expect(cursor(e) == 12)
        keys("0", v); #expect(cursor(e) == 0)
        keys("j", v); #expect(cursor(e) == 14)
        keys("gg", v); #expect(cursor(e) == 0)
        keys("G", v); #expect(cursor(e) == 14)
        keys("w", v); #expect(cursor(e) == 19)
        keys("fv", v); #expect(cursor(e) == 21)
    }

    @Test func deleteChangeYankPaste() {
        let (e, v) = vim("|alpha beta gamma")
        keys("dw", v)
        #expect(e.text == "beta gamma")
        keys("cwBETA", v)
        #expect(e.text == "BETA gamma")
        #expect(v.mode == .insert)
        v.feed("<Esc>")
        #expect(v.mode == .normal)
        keys("0yiw$p", v)
        #expect(e.text == "BETA gammaBETA")
    }

    @Test func undoRedo() {
        // Without a running event loop AppKit puts all edits in one undo group, so test a single change.
        let (e, v) = vim("|abc")
        keys("x", v)
        #expect(e.text == "bc")
        keys("u", v)
        #expect(e.text == "abc")
        v.feed("<C-r>")
        #expect(e.text == "bc")
    }

    @Test func linewiseOperations() {
        let (e, v) = vim("|first\nsecond\nthird")
        keys("dd", v)
        #expect(e.text == "second\nthird")
        keys("p", v)
        #expect(e.text == "second\nfirst\nthird")
        keys("ggyyP", v)
        #expect(e.text == "second\nsecond\nfirst\nthird")
        keys("G", v)
        keys("dd", v)
        #expect(e.text == "second\nsecond\nfirst")
        keys("gg2dd", v)
        #expect(e.text == "first")
    }

    @Test func textObjectsForLaTeX() {
        let (e, v) = vim("\\frac{a+|b}{c} and $x^2$")
        keys("ci{", v)
        #expect(e.text == "\\frac{}{c} and $x^2$")
        v.feed("<Esc>")
        keys("$", v)
        keys("di$", v)
        #expect(e.text == "\\frac{}{c} and $$")
    }

    @Test func visualModeAndIndent() {
        let (e, v) = vim("|a\nb\nc")
        keys("Vj>", v)
        #expect(e.text == "  a\n  b\nc")
        keys("vld", v)
        #expect(e.text == "  \n  b\nc")
    }

    @Test func openLineAndJoin() {
        let (e, v) = vim("  |item")
        keys("oNext", v)
        v.feed("<Esc>")
        #expect(e.text == "  item\n  Next")
        keys("kJ", v)
        #expect(e.text == "  item Next")
    }

    @Test func countsAndReplace() {
        let (e, v) = vim("|abcdef")
        keys("3x", v)
        #expect(e.text == "def")
        keys("rX", v)
        #expect(e.text == "Xef")
    }
}

struct RenameRefactorTests {
    private func apply(_ text: String, _ kind: RenameRefactor.Kind, _ old: String, _ new: String, bib: Bool = false) -> String {
        let ns = NSMutableString(string: text)
        for (range, replacement) in RenameRefactor.edits(in: text, kind: kind, old: old, new: new, isBib: bib)
            .sorted(by: { $0.0.location > $1.0.location }) {
            ns.replaceCharacters(in: range, with: replacement)
        }
        return ns as String
    }

    @Test func renamesLabelsInLists() {
        let text = "\\label{fig:a} see \\ref{fig:a}, \\cref{fig:b, fig:a} and \\ref{fig:ab}"
        #expect(apply(text, .label, "fig:a", "fig:z") == "\\label{fig:z} see \\ref{fig:z}, \\cref{fig:b, fig:z} and \\ref{fig:ab}")
    }

    @Test func renamesMacrosButNotPrefixesOrLineBreaks() {
        let text = "\\newcommand{\\R}{\\mathbb{R}} $\\R^n$ \\Real \\\\Rest"
        #expect(apply(text, .macro, "R", "reals") == "\\newcommand{\\reals}{\\mathbb{R}} $\\reals^n$ \\Real \\\\Rest")
    }

    @Test func renamesCitationsInTexAndBib() {
        #expect(apply("\\cite[p.~2]{knuth84,lamport}", .citation, "knuth84", "knuth1984") == "\\cite[p.~2]{knuth1984,lamport}")
        #expect(apply("@book{knuth84,\n title={x}}", .citation, "knuth84", "knuth1984", bib: true) == "@book{knuth1984,\n title={x}}")
    }

    @Test func renamesEnvironments() {
        let text = "\\newtheorem{thm}{Theorem}\n\\begin{thm}x\\end{thm}"
        #expect(apply(text, .environment, "thm", "theorem") == "\\newtheorem{theorem}{Theorem}\n\\begin{theorem}x\\end{theorem}")
    }
}

struct MathFinderTests {
    private func region(_ text: String) -> String? {
        let ns = text.replacingOccurrences(of: "|", with: "") as NSString
        let at = (text as NSString).range(of: "|").location
        return MathFinder.region(in: ns, at: at).map { ns.substring(with: $0) }
    }

    @Test func findsMathAroundCursor() {
        #expect(region("Let $x^|2$ be") == "$x^2$")
        #expect(region("Text $a$ and $b|+c$ here") == "$b+c$")
        #expect(region("Cost \\$5 and $|y$") == "$y$")
        #expect(region("\\[ E = m|c^2 \\]") == "\\[ E = mc^2 \\]")
        #expect(region("\\begin{align}\n a &= |b \\\\\n\\end{align}") == "\\begin{align}\n a &= b \\\\\n\\end{align}")
        #expect(region("plain | text") == nil)
        #expect(region("line\\\\[2pt] next | word") == nil)
    }

    @Test func previewSourceDropsNumbersAndLabels() {
        #expect(MathFinder.previewSource("\\begin{equation}\\label{e}x\\end{equation}") == "\\begin{equation*}x\\end{equation*}")
    }

    @Test(.enabled(if: TeXEnvironment.find("pdflatex") != nil))
    func rendersMath() async {
        let image = await MathRenderer.shared.render(math: "$\\int_0^1 x\\,dx$", preamble: "", colorHex: "000000")
        #expect(image != nil)
        #expect((image?.size.width ?? 0) > 10)
    }
}

@MainActor
struct CommentToggleTests {
    @Test func toggleKeepsCursorAndRoundTrips() {
        let e = EditorController(text: "  alpha\nbeta")
        e.textView.setSelectedRange(NSRange(location: 4, length: 0))   // inside "alpha"
        e.toggleComment()
        #expect(e.text == "  % alpha\nbeta")
        #expect(e.textView.selectedRange() == NSRange(location: 6, length: 0))
        e.toggleComment()
        #expect(e.text == "  alpha\nbeta")
        #expect(e.textView.selectedRange() == NSRange(location: 4, length: 0))
    }

    @Test func commandSlashKeyEquivalent() throws {
        let e = EditorController(text: "x = 1")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = e.scrollView
        window.makeFirstResponder(e.textView)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                                  windowNumber: window.windowNumber, context: nil, characters: "/",
                                                  charactersIgnoringModifiers: "/", isARepeat: false, keyCode: 44))
        #expect(e.textView.performKeyEquivalent(with: event))
        #expect(e.text == "% x = 1")
    }
}

struct ShortcutCatalogTests {
    @Test func catalogIsComplete() {
        #expect(ShortcutCatalog.standard.count >= 8)
        #expect(ShortcutCatalog.vim.count >= 8)
        let all = (ShortcutCatalog.standard + ShortcutCatalog.vim).flatMap(\.entries)
        #expect(Set(all.map(\.id)).count == all.count, "duplicate entries")
        #expect(all.contains { $0.keys == "⌘/" })
    }
}

@MainActor
struct AppIconTests {
    @Test func bundledIconLoads() throws {
        let icon = try #require(NSImage(named: "AppIcon"))
        #expect(icon.representations.contains { $0.pixelsWide >= 512 })
    }
}
