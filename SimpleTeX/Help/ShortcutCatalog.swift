import Foundation

/// Every keystroke the app understands, for the Help ▸ Keyboard Shortcuts window.
nonisolated enum ShortcutCatalog {
    struct Entry: Identifiable, Hashable {
        let keys: String
        let action: String
        var id: String { keys + "|" + action }
    }

    struct Section: Identifiable, Hashable {
        let title: String
        let entries: [Entry]
        var id: String { title }
    }

    private static func s(_ title: String, _ pairs: [(String, String)]) -> Section {
        Section(title: title, entries: pairs.map { Entry(keys: $0.0, action: $0.1) })
    }

    static let standard: [Section] = [
        s("Files & Project", [
            ("⌘O", "Open a project folder or files"),
            ("⌥⌘N", "New .tex file"),
            ("Drop on window or Dock", "Open files or folders"),
            ("⌘P", "Open quickly (fuzzy file search)"),
            ("⌘S", "Save"),
            ("⌥⌘S", "Save all"),
            ("⇧⌘W", "Close tab"),
            ("⌘W", "Close window"),
            ("⌘N", "New window"),
            ("⌘,", "Settings"),
        ]),
        s("Editing", [
            ("⌘Z / ⇧⌘Z", "Undo / redo"),
            ("⌘/", "Comment or uncomment lines"),
            ("Tab / ⌘]", "Indent selected lines (or insert spaces)"),
            ("⇧Tab / ⌘[", "Outdent selected lines"),
            ("Return after \\begin{…}", "Insert the matching \\end{…}"),
            ("{  [  (", "Insert the closing bracket"),
            ("⌃⌘E", "Rename label, citation, macro or environment everywhere"),
            ("Drag a file in", "Insert \\includegraphics, \\input or \\addbibresource"),
        ]),
        s("Completion", [
            ("Type \\name, \\ref{, \\cite{, \\begin{", "Completions open automatically"),
            ("⌥⎋ (or F5)", "Show completions"),
            ("↑ ↓", "Choose a completion"),
            ("Return / Tab", "Accept"),
            ("⎋", "Dismiss"),
        ]),
        s("Multiple Cursors", [
            ("⌥-click", "Add or remove a cursor"),
            ("⌥-drag", "Column selection"),
            ("⌘D", "Select next occurrence"),
            ("⇧⌘L", "Select all occurrences"),
            ("All (in find bar)", "Cursor on every match"),
            ("⎋", "Back to one cursor"),
        ]),
        s("Navigation", [
            ("⌘L", "Go to line"),
            ("⇧⌘O", "Go to section, label or macro"),
            ("⌃⌘J / ⌘-click", "Jump to definition"),
            ("Hover over math", "Show typeset preview"),
            ("⇧⌘J", "Show cursor position in Skim"),
            ("⇧⌘-click in Skim", "Jump to the source line"),
        ]),
        s("Find", [
            ("⌘F", "Find"),
            ("⌥⌘F", "Find and replace"),
            ("⌘G / ⇧⌘G", "Next / previous match"),
            ("Return / ⇧Return", "Next / previous (in the find field)"),
            ("⌘E", "Use selection for find"),
            ("⇧⌘F", "Find in project"),
            ("⎋", "Close the find bar"),
        ]),
        s("Build", [
            ("⌘B", "Build"),
            ("⇧⌘B", "Clean build"),
            ("⌘.", "Stop build"),
        ]),
        s("View", [
            ("⌃⌘S", "Show or hide sidebar"),
            ("⌃`", "Show or hide bottom panel"),
            ("⌃⌘1 / ⌃⌘2 / ⌃⌘3", "Issues / Log / Terminal"),
            ("⌘+ / ⌘- / ⌘0", "Editor font: bigger / smaller / default"),
            ("⌥⌘+ / ⌥⌘- / ⌥⌘0", "Interface text: bigger / smaller / system"),
            ("⌃⌘V", "Vim mode on or off"),
            ("⌃⌘/", "This cheat sheet"),
        ]),
    ]

    static let vim: [Section] = [
        s("Modes", [
            ("i / a", "Insert before / after the cursor"),
            ("I / A", "Insert at line start / end"),
            ("o / O", "Open a line below / above"),
            ("v / V", "Visual / visual line"),
            ("⎋", "Back to normal mode"),
            ("⌘ shortcuts", "Work in every mode"),
        ]),
        s("Motions", [
            ("h j k l (or arrows)", "Left, down, up, right"),
            ("w b e", "Next word, previous word, end of word"),
            ("W B E", "Same for space-separated WORDS"),
            ("0 ^ $", "Line start, first non-blank, line end"),
            ("gg / G / 12G", "First line / last line / line 12"),
            ("f t F T + char", "Find char forward / before it / backward / after it"),
            ("; ,", "Repeat last f/t forward / backward"),
            ("%", "Matching bracket"),
            ("{ }", "Previous / next blank line"),
            ("count + motion", "Repeat, e.g. 3w, 5j"),
        ]),
        s("Operators", [
            ("d + motion", "Delete (dw, d$, dj, dG, …)"),
            ("c + motion", "Change (delete, then insert)"),
            ("y + motion", "Yank (copy)"),
            ("> / < + motion", "Indent / outdent"),
            ("dd cc yy >> <<", "Act on whole lines (3dd, 2yy, …)"),
        ]),
        s("Text Objects (after d c y or in visual)", [
            ("iw / aw", "Word / word with trailing space"),
            ("iW / aW", "WORD"),
            ("i{ / a{  (iB aB)", "Inside / around braces: \\frac{a}{b}"),
            ("i( / a(  (ib ab)", "Inside / around parentheses"),
            ("i[ / a[", "Inside / around brackets"),
            ("i$ / a$", "Inside / around inline math"),
        ]),
        s("Editing", [
            ("x / X", "Delete character under / before cursor"),
            ("D / C", "Delete / change to end of line"),
            ("s / S", "Substitute character / line"),
            ("r + char", "Replace character"),
            ("J", "Join with next line"),
            ("~", "Toggle case"),
            ("p / P", "Paste after / before"),
            ("Y", "Yank line"),
            ("u / ⌃R", "Undo / redo"),
        ]),
        s("Visual Mode", [
            ("motions", "Extend the selection"),
            ("d x y c > < J ~", "Act on the selection"),
            ("o", "Jump to the other end"),
            ("i{ a$ iw …", "Select a text object"),
        ]),
        s("Search", [
            ("/", "Open the find bar"),
            ("n / N", "Next / previous match"),
            ("* / #", "Search word under cursor forward / backward"),
        ]),
        s("Commands (:)", [
            (":w", "Save"),
            (":q / :q!", "Close tab / close without saving"),
            (":wq / :x", "Save and close"),
            (":wa", "Save all"),
            (":42", "Go to line 42"),
        ]),
    ]
}
