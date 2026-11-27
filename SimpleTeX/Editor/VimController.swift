import AppKit
import Observation

/// A compact Vim layer: normal, insert, visual and visual-line modes with counts, operators
/// (d c y > <), motions (h j k l w b e W B E 0 ^ $ gg G f F t T % { }), text objects
/// (iw aw iW aW i{ a{ i( a( i[ a[ i$ a$) and the common commands (x X D C s S r J ~ p P u ⌃R
/// i a I A o O v V n N / * :w :q).
///
/// Keys go through `feed(_:)`, so the same code path serves the keyboard and the tests.
@Observable
final class VimController {
    enum Mode: String { case normal = "NORMAL", insert = "INSERT", visual = "VISUAL", visualLine = "VISUAL LINE" }

    private(set) var mode: Mode = .insert
    /// Keys typed so far for an unfinished command, shown in the status bar.
    private(set) var pending = ""

    var isEnabled = false {
        didSet {
            guard isEnabled != oldValue else { return }
            if isEnabled { enterNormalMode(moveLeft: false) } else { setMode(.insert) }
        }
    }

    @ObservationIgnored private weak var editor: EditorController?
    @ObservationIgnored private var keys: [String] = []
    @ObservationIgnored private var visualAnchor = 0
    @ObservationIgnored private var register = Register(text: "", linewise: false)
    @ObservationIgnored private var lastFind: (key: String, char: String)?

    private struct Register { var text: String; var linewise: Bool }

    init(editor: EditorController) {
        self.editor = editor
    }

    private var textView: LaTeXTextView? { editor?.textView }
    private var ns: NSString { (textView?.string ?? "") as NSString }

    // MARK: - Modes

    func enterNormalMode(moveLeft: Bool = true) {
        guard let textView else { return }
        var location = textView.selectedRange().location
        if mode == .visual || mode == .visualLine { location = visualHead }
        textView.collapseToPrimaryCursor()
        if moveLeft, mode == .insert, location > lineStart(location) { location -= 1 }
        setMode(.normal)
        setCursor(location)
    }

    private func setMode(_ newMode: Mode) {
        mode = newMode
        keys = []
        pending = ""
        textView?.drawsBlockCursor = isEnabled && newMode == .normal
        if newMode == .insert { textView?.breakUndoCoalescing() }
    }

    // MARK: - Keyboard

    /// Returns true if the key was consumed.
    func handle(_ event: NSEvent) -> Bool {
        guard isEnabled, mode != .insert else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) { return false }   // ⌘ shortcuts keep working
        let key: String
        switch event.keyCode {
        case 53: key = "<Esc>"
        case 123: key = "h"
        case 124: key = "l"
        case 125: key = "j"
        case 126: key = "k"
        case 36, 76: key = "<CR>"
        case 51: key = "<BS>"
        default:
            if flags.contains(.control), let c = event.charactersIgnoringModifiers?.lowercased(), c.count == 1 {
                key = "<C-\(c)>"
            } else if let c = event.characters, !c.isEmpty {
                key = c
            } else {
                return true
            }
        }
        feed(key)
        return true
    }

    func feed(_ key: String) {
        if mode == .insert {
            if key == "<Esc>" { enterNormalMode() }
            return
        }
        if key == "<Esc>" {
            if mode == .visual || mode == .visualLine { enterNormalMode(moveLeft: false) }
            keys = []
            pending = ""
            return
        }
        keys.append(key)
        pending = keys.joined()
        switch execute(keys) {
        case .incomplete:
            break
        case .done:
            keys = []
            pending = ""
        case .invalid:
            keys = []
            pending = ""
            NSSound.beep()
        }
    }

    // MARK: - Parsing

    private enum Outcome { case incomplete, done, invalid }

    private struct Motion {
        var target: Int
        var linewise = false
        var inclusive = false
    }

    private func execute(_ keys: [String]) -> Outcome {
        var i = 0
        let count1 = parseCount(keys, &i)
        guard i < keys.count else { return .incomplete }
        let key = keys[i]
        i += 1
        let count = count1 ?? 1
        let visual = mode == .visual || mode == .visualLine

        // Operators: d c y > <
        if ["d", "c", "y", ">", "<"].contains(key) {
            if visual {
                apply(operator: key, to: visualRange(), linewise: mode == .visualLine)
                return .done
            }
            guard i < keys.count else { return .incomplete }
            // dd, cc, yy, >>, <<
            if keys[i] == key {
                let line = currentLine
                let last = min(line + count - 1, lineCount - 1)
                apply(operator: key, to: linesRange(line...last), linewise: true)
                return .done
            }
            let count2 = parseCount(keys, &i)
            guard i < keys.count else { return .incomplete }
            let total = count * (count2 ?? 1)
            // Text objects
            if keys[i] == "i" || keys[i] == "a" {
                guard i + 1 < keys.count else { return .incomplete }
                guard let range = textObject(keys[i + 1], around: keys[i] == "a", at: cursor) else { return .invalid }
                apply(operator: key, to: range, linewise: false)
                return .done
            }
            // cw behaves like ce
            var motionKeys = Array(keys[i...])
            if key == "c", motionKeys.first == "w" { motionKeys[0] = "e" }
            if key == "c", motionKeys.first == "W" { motionKeys[0] = "E" }
            switch motion(motionKeys, count: total, explicitCount: count1 != nil || count2 != nil, forOperator: true) {
            case .incomplete: return .incomplete
            case .invalid: return .invalid
            case .motion(let m):
                apply(operator: key, motion: m)
                return .done
            }
        }

        if visual {
            switch key {
            case "x": apply(operator: "d", to: visualRange(), linewise: mode == .visualLine); return .done
            case "o":
                let head = visualHead
                visualHead = visualAnchor
                visualAnchor = head
                updateVisualSelection()
                return .done
            case "v": if mode == .visual { enterNormalMode(moveLeft: false) } else { mode = .visual; updateVisualSelection() }; return .done
            case "V": if mode == .visualLine { enterNormalMode(moveLeft: false) } else { mode = .visualLine; updateVisualSelection() }; return .done
            case "J":
                let r = visualRange()
                let first = line(of: r.location), last = max(first + 1, line(of: max(r.location, NSMaxRange(r) - 1)))
                enterNormalMode(moveLeft: false)
                joinLines(first, count: last - first)
                return .done
            case "~":
                toggleCase(visualRange())
                enterNormalMode(moveLeft: false)
                return .done
            default:
                if key == "i" || key == "a" {
                    guard i < keys.count else { return .incomplete }
                    guard let r = textObject(keys[i], around: key == "a", at: visualHead) else { return .invalid }
                    visualAnchor = r.location
                    visualHead = max(r.location, NSMaxRange(r) - 1)
                    updateVisualSelection()
                    return .done
                }
                switch motion(Array(keys[(i - 1)...]), count: count, explicitCount: count1 != nil, forOperator: false) {
                case .incomplete: return .incomplete
                case .invalid: return .invalid
                case .motion(let m):
                    visualHead = clampNormal(m.target)
                    updateVisualSelection()
                    return .done
                }
            }
        }

        // Normal-mode commands
        switch key {
        case "i": setMode(.insert)
        case "a": setMode(.insert); setCursor(min(cursor + 1, lineEnd(cursor)))
        case "I": setMode(.insert); setCursor(firstNonBlank(currentLine))
        case "A": setMode(.insert); setCursor(lineEnd(cursor))
        case "o": openLine(below: true)
        case "O": openLine(below: false)
        case "v": startVisual(.visual)
        case "V": startVisual(.visualLine)
        case "x":
            let end = min(cursor + count, lineEnd(cursor))
            guard end > cursor else { return .done }
            apply(operator: "d", to: NSRange(location: cursor, length: end - cursor), linewise: false)
        case "X":
            let start = max(lineStart(cursor), cursor - count)
            guard start < cursor else { return .done }
            apply(operator: "d", to: NSRange(location: start, length: cursor - start), linewise: false)
        case "D": apply(operator: "d", to: NSRange(location: cursor, length: lineEnd(cursor) - cursor), linewise: false)
        case "C": apply(operator: "c", to: NSRange(location: cursor, length: lineEnd(cursor) - cursor), linewise: false)
        case "s":
            let end = min(cursor + count, lineEnd(cursor))
            apply(operator: "c", to: NSRange(location: cursor, length: end - cursor), linewise: false)
        case "S": apply(operator: "c", to: linesRange(currentLine...min(currentLine + count - 1, lineCount - 1)), linewise: true)
        case "Y": apply(operator: "y", to: linesRange(currentLine...min(currentLine + count - 1, lineCount - 1)), linewise: true)
        case "p": paste(after: true, count: count)
        case "P": paste(after: false, count: count)
        case "u": for _ in 0..<count { textView?.undoManager?.undo() }; setCursor(clampNormal(cursor))
        case "<C-r>": for _ in 0..<count { textView?.undoManager?.redo() }; setCursor(clampNormal(cursor))
        case "J": joinLines(currentLine, count: max(1, count == 1 ? 1 : count - 1))
        case "~":
            let end = min(cursor + count, lineEnd(cursor))
            toggleCase(NSRange(location: cursor, length: end - cursor))
            setCursor(clampNormal(end))
        case "r":
            guard i < keys.count else { return .incomplete }
            let char = keys[i]
            guard char.count == 1, cursor < lineEnd(cursor) else { return .invalid }
            let end = min(cursor + count, lineEnd(cursor))
            let range = NSRange(location: cursor, length: end - cursor)
            textView?.applyEdits([(range, String(repeating: char, count: range.length))])
            setCursor(end - 1)
        case "n": editor?.find.next(); collapseFindSelection()
        case "N": editor?.find.previous(); collapseFindSelection()
        case "/": editor?.find.show(replace: false)
        case "*", "#":
            guard let word = wordUnderCursor() else { return .invalid }
            if let find = editor?.find {
                find.isRegex = false
                find.isWholeWord = true
                find.query = word
                find.isVisible = true
                find.refresh(selectNearest: false)
                key == "*" ? find.next() : find.previous()
                collapseFindSelection()
            }
        case ":":
            promptExCommand()
        default:
            switch motion(Array(keys[(i - 1)...]), count: count, explicitCount: count1 != nil, forOperator: false) {
            case .incomplete: return .incomplete
            case .invalid: return .invalid
            case .motion(let m):
                setCursor(clampNormal(m.linewise ? keepColumn(m.target) : m.target))
            }
        }
        return .done
    }

    private func parseCount(_ keys: [String], _ i: inout Int) -> Int? {
        var digits = ""
        while i < keys.count, let d = keys[i].first, keys[i].count == 1, d.isNumber, !(digits.isEmpty && d == "0") {
            digits.append(d)
            i += 1
        }
        return digits.isEmpty ? nil : Int(digits)
    }

    private enum MotionResult { case incomplete, invalid, motion(Motion) }

    private func motion(_ keys: [String], count: Int, explicitCount: Bool, forOperator: Bool) -> MotionResult {
        guard let key = keys.first else { return .incomplete }
        let pos = visualModeActive ? visualHead : cursor
        let text = ns
        switch key {
        case "h", "<BS>": return .motion(Motion(target: max(lineStart(pos), pos - count)))
        case "l", " ":
            let limit = forOperator ? lineEnd(pos) : max(lineStart(pos), lineEnd(pos) - 1)
            return .motion(Motion(target: min(limit, pos + count)))
        case "j", "<CR>", "<C-n>":
            let target = min(line(of: pos) + count, lineCount - 1)
            return .motion(Motion(target: lineStartOf(target) + min(column(pos), lineLength(target)), linewise: true))
        case "k", "<C-p>":
            let target = max(line(of: pos) - count, 0)
            return .motion(Motion(target: lineStartOf(target) + min(column(pos), lineLength(target)), linewise: true))
        case "0": return .motion(Motion(target: lineStart(pos)))
        case "^": return .motion(Motion(target: firstNonBlank(line(of: pos))))
        case "$":
            let target = line(of: pos) + count - 1
            let end = lineEnd(lineStartOf(min(target, lineCount - 1)))
            return .motion(Motion(target: forOperator ? end : max(lineStartOf(min(target, lineCount - 1)), end - 1),
                                  inclusive: false))
        case "w", "W":
            var p = pos
            for _ in 0..<count { p = nextWordStart(p, big: key == "W") }
            // An operator stops at the end of the line, not the start of the next one.
            if forOperator, line(of: p) > line(of: pos), p > lineEnd(pos) { p = lineEnd(pos) }
            return .motion(Motion(target: p))
        case "b", "B":
            var p = pos
            for _ in 0..<count { p = previousWordStart(p, big: key == "B") }
            return .motion(Motion(target: p))
        case "e", "E":
            var p = pos
            for _ in 0..<count { p = wordEnd(p, big: key == "E") }
            return .motion(Motion(target: p, inclusive: true))
        case "G":
            let target = explicitCount ? min(max(count, 1), lineCount) - 1 : lineCount - 1
            return .motion(Motion(target: firstNonBlank(target), linewise: true))
        case "g":
            guard keys.count > 1 else { return .incomplete }
            guard keys[1] == "g" else { return .invalid }
            let target = explicitCount ? min(max(count, 1), lineCount) - 1 : 0
            return .motion(Motion(target: firstNonBlank(target), linewise: true))
        case "f", "F", "t", "T":
            guard keys.count > 1 else { return .incomplete }
            lastFind = (key, keys[1])
            guard let p = findOnLine(key, keys[1], from: pos, count: count) else { return .invalid }
            return .motion(Motion(target: p, inclusive: key == "f" || key == "t"))
        case ";", ",":
            guard let (k, c) = lastFind else { return .invalid }
            let reversed: [String: String] = ["f": "F", "F": "f", "t": "T", "T": "t"]
            let use = key == ";" ? k : reversed[k]!
            guard let p = findOnLine(use, c, from: pos, count: count) else { return .invalid }
            return .motion(Motion(target: p, inclusive: use == "f" || use == "t"))
        case "%":
            guard let p = matchingBracket(from: pos) else { return .invalid }
            return .motion(Motion(target: p, inclusive: true))
        case "}":
            var l = line(of: pos)
            for _ in 0..<count {
                l += 1
                while l < lineCount - 1, lineLength(l) > 0 { l += 1 }
            }
            return .motion(Motion(target: lineStartOf(min(l, lineCount - 1))))
        case "{":
            var l = line(of: pos)
            for _ in 0..<count {
                l -= 1
                while l > 0, lineLength(l) > 0 { l -= 1 }
            }
            return .motion(Motion(target: lineStartOf(max(l, 0))))
        default:
            _ = text
            return .invalid
        }
    }

    // MARK: - Operators

    private func apply(operator op: String, motion: Motion) {
        let start = min(cursor, motion.target)
        var end = max(cursor, motion.target)
        if motion.linewise {
            apply(operator: op, to: linesRange(line(of: start)...line(of: end)), linewise: true)
            return
        }
        if motion.inclusive { end = min(end + 1, ns.length) }
        apply(operator: op, to: NSRange(location: start, length: end - start), linewise: false)
    }

    private func apply(operator op: String, to range: NSRange, linewise: Bool) {
        guard let textView, NSMaxRange(range) <= ns.length else { return }
        var text = ns.substring(with: range)
        if linewise && !text.hasSuffix("\n") { text += "\n" }

        switch op {
        case "y":
            setRegister(text, linewise: linewise)
            if mode != .normal { setMode(.normal) }
            setCursor(clampNormal(range.location))
        case "d":
            setRegister(text, linewise: linewise)
            var deletion = range
            // Deleting the last line also removes the newline before it.
            if linewise, NSMaxRange(range) == ns.length, range.location > 0, !ns.substring(with: range).hasSuffix("\n") {
                deletion = NSRange(location: range.location - 1, length: range.length + 1)
            }
            textView.applyEdits([(deletion, "")])
            if mode != .normal { setMode(.normal) }
            let location = min(deletion.location, ns.length)
            setCursor(linewise ? firstNonBlank(line(of: min(location, max(0, ns.length)))) : clampNormal(location))
        case "c":
            setRegister(text, linewise: linewise)
            var change = range
            var replacement = ""
            if linewise {
                // Keep the line (and its indentation), clear its content.
                let indentEnd = firstNonBlank(line(of: range.location))
                let lastLine = lineIndex.range(ofLine: line(of: max(range.location, NSMaxRange(range) - 1)))
                change = NSRange(location: range.location, length: NSMaxRange(lastLine) - range.location)
                replacement = ns.substring(with: NSRange(location: range.location, length: indentEnd - range.location))
            }
            textView.applyEdits([(change, replacement)])
            setMode(.insert)
            setCursor(change.location + (replacement as NSString).length)
        case ">", "<":
            let first = line(of: range.location)
            let last = line(of: max(range.location, NSMaxRange(range) - 1))
            if mode != .normal { setMode(.normal) }
            editor?.shiftLines(by: op == ">" ? 1 : -1, lines: first...last)
            setCursor(firstNonBlank(first))
        default:
            break
        }
    }

    private func setRegister(_ text: String, linewise: Bool) {
        register = Register(text: text, linewise: linewise)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func paste(after: Bool, count: Int) {
        guard let textView else { return }
        // Text copied in another app since the last yank is pasted as ordinary text.
        if let clip = NSPasteboard.general.string(forType: .string), clip != register.text {
            register = Register(text: clip, linewise: false)
        }
        let text = String(repeating: register.text, count: max(1, count))
        guard !text.isEmpty else { return }
        if register.linewise {
            let l = currentLine
            let location: Int
            var insert = text
            if after {
                let range = lineIndex.range(ofLine: l)
                location = NSMaxRange(range)
                if location == ns.length {
                    // Last line without a trailing newline.
                    insert = "\n" + String(text.dropLast())
                } else {
                    textView.applyEdits([(NSRange(location: location + 1, length: 0), text)])
                    setCursor(firstNonBlank(l + 1))
                    return
                }
            } else {
                location = lineStartOf(l)
            }
            textView.applyEdits([(NSRange(location: location, length: 0), insert)])
            setCursor(firstNonBlank(after ? l + 1 : l))
        } else {
            let location = after ? min(cursor + 1, lineEnd(cursor)) : cursor
            let inserted = textView.applyEdits([(NSRange(location: location, length: 0), text)])
            setCursor(clampNormal(max(location, NSMaxRange(inserted.first ?? NSRange()) - 1)))
        }
    }

    private func openLine(below: Bool) {
        guard let textView else { return }
        let l = currentLine
        let range = lineIndex.range(ofLine: l)
        let lineText = ns.substring(with: range)
        let indent = String(lineText.prefix { $0 == " " || $0 == "\t" })
        setMode(.insert)
        if below {
            let inserted = textView.applyEdits([(NSRange(location: NSMaxRange(range), length: 0), "\n" + indent)])
            setCursor(NSMaxRange(inserted.first ?? range))
        } else {
            textView.applyEdits([(NSRange(location: range.location, length: 0), indent + "\n")])
            setCursor(range.location + (indent as NSString).length)
        }
    }

    private func joinLines(_ first: Int, count: Int) {
        guard let textView else { return }
        var edits: [(NSRange, String)] = []
        for l in first..<min(first + count, lineCount - 1) {
            let range = lineIndex.range(ofLine: l)
            let next = lineIndex.range(ofLine: l + 1)
            let nextIndent = firstNonBlank(l + 1) - next.location
            var start = NSMaxRange(range)
            while start > range.location, ns.character(at: start - 1) == 0x20 { start -= 1 }
            let separator = next.length - nextIndent == 0 || (start > range.location && ns.character(at: start - 1) == 0x28) ? "" : " "
            edits.append((NSRange(location: start, length: next.location + nextIndent - start), separator))
        }
        guard !edits.isEmpty else { return }
        let result = textView.applyEdits(edits)
        setCursor(clampNormal(result.last?.location ?? cursor))
    }

    private func toggleCase(_ range: NSRange) {
        guard range.length > 0 else { return }
        let text = ns.substring(with: range)
        let toggled = String(text.map { c -> Character in
            let s = String(c)
            return Character(s == s.uppercased() ? s.lowercased() : s.uppercased())
        })
        textView?.applyEdits([(range, toggled)])
    }

    private func promptExCommand() {
        let alert = NSAlert()
        alert.messageText = ":"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "w, q, wq, x, or a line number"
        alert.accessoryView = field
        alert.addButton(withTitle: "Run")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        runExCommand(field.stringValue.trimmingCharacters(in: .whitespaces))
    }

    func runExCommand(_ command: String) {
        guard let editor else { return }
        if let line = Int(command) {
            setCursor(firstNonBlank(min(max(line, 1), lineCount) - 1))
            textView?.scrollRangeToVisible(NSRange(location: cursor, length: 0))
            return
        }
        editor.services?.performEditorCommand(command, from: editor)
    }

    // MARK: - Visual mode

    @ObservationIgnored private var visualHead = 0
    private var visualModeActive: Bool { mode == .visual || mode == .visualLine }

    private func startVisual(_ visualMode: Mode) {
        visualAnchor = cursor
        visualHead = cursor
        mode = visualMode
        textView?.drawsBlockCursor = false
        updateVisualSelection()
    }

    private func visualRange() -> NSRange {
        let start = min(visualAnchor, visualHead)
        let end = max(visualAnchor, visualHead)
        if mode == .visualLine { return linesRange(line(of: start)...line(of: end)) }
        return NSRange(location: start, length: min(end + 1, ns.length) - start)
    }

    private func updateVisualSelection() {
        guard let textView else { return }
        let range = visualRange()
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(NSRange(location: visualHead, length: 0))
    }

    // MARK: - Text objects

    private func textObject(_ key: String, around: Bool, at pos: Int) -> NSRange? {
        switch key {
        case "w", "W":
            let big = key == "W"
            guard pos < ns.length else { return nil }
            let kind = charClass(ns.character(at: pos), big: big)
            var start = pos, end = pos
            while start > 0, charClass(ns.character(at: start - 1), big: big) == kind { start -= 1 }
            while end < ns.length, charClass(ns.character(at: end), big: big) == kind { end += 1 }
            if around { while end < ns.length, ns.character(at: end) == 0x20 { end += 1 } }
            return NSRange(location: start, length: end - start)
        case "{", "}", "B": return bracketObject(open: 0x7B, close: 0x7D, around: around, at: pos)
        case "(", ")", "b": return bracketObject(open: 0x28, close: 0x29, around: around, at: pos)
        case "[", "]": return bracketObject(open: 0x5B, close: 0x5D, around: around, at: pos)
        case "$":
            // Inline math on the current line.
            let line = lineIndex.range(ofLine: self.line(of: pos))
            var dollars: [Int] = []
            for i in line.location..<NSMaxRange(line) where ns.character(at: i) == 0x24 {
                if i > 0, ns.character(at: i - 1) == 0x5C { continue }
                dollars.append(i)
            }
            var k = 0
            while k + 1 < dollars.count {
                let a = dollars[k], b = dollars[k + 1]
                if pos >= a && pos <= b {
                    return around ? NSRange(location: a, length: b - a + 1) : NSRange(location: a + 1, length: b - a - 1)
                }
                k += 2
            }
            return nil
        default:
            return nil
        }
    }

    private func bracketObject(open: unichar, close: unichar, around: Bool, at pos: Int) -> NSRange? {
        var depth = 0
        var start = pos
        if pos < ns.length, ns.character(at: pos) == close { start = pos - 1; depth = 0 }
        if pos < ns.length, ns.character(at: pos) == open {
            start = pos
        } else {
            var i = start
            while i >= 0 {
                let c = ns.character(at: i)
                if c == close { depth += 1 }
                if c == open {
                    if depth == 0 { break }
                    depth -= 1
                }
                i -= 1
            }
            guard i >= 0 else { return nil }
            start = i
        }
        var d = 0
        var end = start
        while end < ns.length {
            let c = ns.character(at: end)
            if c == open { d += 1 }
            if c == close {
                d -= 1
                if d == 0 { break }
            }
            end += 1
        }
        guard end < ns.length else { return nil }
        return around ? NSRange(location: start, length: end - start + 1) : NSRange(location: start + 1, length: end - start - 1)
    }

    // MARK: - Words

    /// 0 = whitespace, 1 = word characters, 2 = punctuation (WORD: everything non-blank is 1).
    private func charClass(_ c: unichar, big: Bool) -> Int {
        if c == 0x20 || c == 0x09 || c == 0x0A { return 0 }
        if big { return 1 }
        if let scalar = Unicode.Scalar(c), CharacterSet.alphanumerics.contains(scalar) || c == 0x5F { return 1 }
        return 2
    }

    private func nextWordStart(_ pos: Int, big: Bool) -> Int {
        var p = pos
        guard p < ns.length else { return p }
        let kind = charClass(ns.character(at: p), big: big)
        while p < ns.length, kind != 0, charClass(ns.character(at: p), big: big) == kind { p += 1 }
        while p < ns.length, charClass(ns.character(at: p), big: big) == 0 {
            // An empty line counts as a word.
            if ns.character(at: p) == 0x0A, p + 1 < ns.length, ns.character(at: p + 1) == 0x0A, p + 1 != pos { return p + 1 }
            p += 1
        }
        return p
    }

    private func previousWordStart(_ pos: Int, big: Bool) -> Int {
        var p = pos
        guard p > 0 else { return 0 }
        p -= 1
        while p > 0, charClass(ns.character(at: p), big: big) == 0 { p -= 1 }
        let kind = charClass(ns.character(at: p), big: big)
        while p > 0, charClass(ns.character(at: p - 1), big: big) == kind { p -= 1 }
        return p
    }

    private func wordEnd(_ pos: Int, big: Bool) -> Int {
        var p = pos + 1
        while p < ns.length, charClass(ns.character(at: p), big: big) == 0 { p += 1 }
        guard p < ns.length else { return max(0, ns.length - 1) }
        let kind = charClass(ns.character(at: p), big: big)
        while p + 1 < ns.length, charClass(ns.character(at: p + 1), big: big) == kind { p += 1 }
        return p
    }

    private func wordUnderCursor() -> String? {
        guard let r = textObject("w", around: false, at: cursor), r.length > 0 else { return nil }
        let word = ns.substring(with: r)
        return word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : word
    }

    private func findOnLine(_ key: String, _ char: String, from pos: Int, count: Int) -> Int? {
        guard let target = char.utf16.first else { return nil }
        let start = lineStart(pos), end = lineEnd(pos)
        var p = pos
        var found = 0
        if key == "f" || key == "t" {
            p += key == "t" ? 1 : 0
            while true {
                p += 1
                guard p < end else { return nil }
                if ns.character(at: p) == target { found += 1; if found == count { return key == "t" ? p - 1 : p } }
            }
        } else {
            p -= key == "T" ? 1 : 0
            while true {
                p -= 1
                guard p >= start else { return nil }
                if ns.character(at: p) == target { found += 1; if found == count { return key == "T" ? p + 1 : p } }
            }
        }
    }

    private func matchingBracket(from pos: Int) -> Int? {
        let pairs: [unichar: (unichar, Int)] = [0x7B: (0x7D, 1), 0x28: (0x29, 1), 0x5B: (0x5D, 1),
                                                0x7D: (0x7B, -1), 0x29: (0x28, -1), 0x5D: (0x5B, -1)]
        // Use the first bracket at or after the cursor on this line.
        var p = pos
        while p < lineEnd(pos), pairs[ns.character(at: p)] == nil { p += 1 }
        guard p < lineEnd(pos), let (other, step) = pairs[ns.character(at: p)] else { return nil }
        let this = ns.character(at: p)
        var depth = 0
        var i = p
        while i >= 0 && i < ns.length {
            let c = ns.character(at: i)
            if c == this { depth += 1 } else if c == other { depth -= 1; if depth == 0 { return i } }
            i += step
        }
        return nil
    }

    // MARK: - Lines and cursor

    private var lineIndex: LineIndex { editor?.lineIndex ?? LineIndex() }
    private var lineCount: Int { lineIndex.lineCount }
    private var cursor: Int { textView?.selectedRange().location ?? 0 }
    private var currentLine: Int { line(of: cursor) }

    private func line(of pos: Int) -> Int { lineIndex.line(at: pos) }
    private func lineStartOf(_ line: Int) -> Int { lineIndex.range(ofLine: line).location }
    private func lineLength(_ line: Int) -> Int { lineIndex.range(ofLine: line).length }
    private func lineStart(_ pos: Int) -> Int { lineStartOf(line(of: pos)) }
    private func lineEnd(_ pos: Int) -> Int { NSMaxRange(lineIndex.range(ofLine: line(of: pos))) }
    private func column(_ pos: Int) -> Int { pos - lineStart(pos) }

    private func firstNonBlank(_ line: Int) -> Int {
        let range = lineIndex.range(ofLine: line)
        var p = range.location
        while p < NSMaxRange(range), [0x20, 0x09].contains(ns.character(at: p)) { p += 1 }
        return p
    }

    /// For j/k: keep the column but stay off the newline in normal mode.
    private func keepColumn(_ target: Int) -> Int { target }

    private func linesRange(_ lines: ClosedRange<Int>) -> NSRange {
        let start = lineStartOf(lines.lowerBound)
        let last = lineIndex.range(ofLine: lines.upperBound)
        let end = min(NSMaxRange(last) + 1, ns.length)
        return NSRange(location: start, length: end - start)
    }

    /// In normal mode the cursor sits on a character, never after the last one on a line.
    private func clampNormal(_ pos: Int) -> Int {
        let p = max(0, min(pos, ns.length))
        let start = lineStart(p), end = lineEnd(p)
        return (p >= end && end > start) ? end - 1 : p
    }

    private func setCursor(_ pos: Int) {
        guard let textView else { return }
        let p = max(0, min(pos, ns.length))
        textView.setSelectedRange(NSRange(location: p, length: 0))
        textView.scrollRangeToVisible(NSRange(location: p, length: 0))
    }

    private func collapseFindSelection() {
        guard let textView else { return }
        textView.setSelectedRange(NSRange(location: textView.selectedRange().location, length: 0))
    }
}
