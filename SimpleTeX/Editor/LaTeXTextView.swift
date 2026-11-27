import AppKit

/// NSTextView with multiple cursors, completion key routing, ⌘-click jump to definition,
/// a custom find bar, and overlays for bracket matching.
///
/// Multiple cursors: the primary selection is the normal NSTextView selection; the others live
/// in `extraCursors` and are drawn here. Typing, deleting, pasting and ←/→ apply to all of them;
/// any other movement or a plain click collapses back to one cursor.
final class LaTeXTextView: NSTextView {
    weak var editor: EditorController?

    var extraCursors: [NSRange] = [] {
        didSet { if extraCursors != oldValue { needsDisplay = true } }
    }
    var bracketRanges: [NSRange] = [] {
        didSet { if bracketRanges != oldValue { needsDisplay = true } }
    }
    var highlightsCurrentLine = true {
        didSet { needsDisplay = true }
    }
    /// Column for the vertical page guide, or nil for none.
    var pageGuideColumn: Int? {
        didSet { needsDisplay = true }
    }
    /// Vim normal mode draws a block cursor instead of the usual bar.
    var drawsBlockCursor = false {
        didSet {
            guard drawsBlockCursor != oldValue, let editor else { return }
            insertionPointColor = drawsBlockCursor ? .clear : editor.theme.color(editor.theme.cursor)
            needsDisplay = true
        }
    }
    private var hoverArea: NSTrackingArea?

    /// All selections, sorted, including AppKit's own multi-range (⌥-drag column) selections.
    var allSelections: [NSRange] {
        var ranges = selectedRanges.map(\.rangeValue) + extraCursors
        ranges.sort { $0.location < $1.location }
        var merged: [NSRange] = []
        for r in ranges {
            if let last = merged.last, r.location < NSMaxRange(last) || (r == last) { continue }
            merged.append(r)
        }
        return merged
    }

    var hasMultipleCursors: Bool { !extraCursors.isEmpty || selectedRanges.count > 1 }

    func setCursors(_ ranges: [NSRange]) {
        let sorted = ranges.sorted { $0.location < $1.location }
        guard let first = sorted.first else { return }
        extraCursors = []
        setSelectedRange(first)
        extraCursors = Array(sorted.dropFirst())
    }

    func collapseToPrimaryCursor() {
        extraCursors = []
        if selectedRanges.count > 1 { setSelectedRange(selectedRange()) }
    }

    // MARK: - Editing many ranges at once

    /// Replaces several non-overlapping ranges in one undoable step and returns the new ranges of the inserted text.
    @discardableResult
    func applyEdits(_ edits: [(NSRange, String)]) -> [NSRange] {
        var sorted = edits.sorted { $0.0.location < $1.0.location }
        // Drop overlaps.
        var filtered: [(NSRange, String)] = []
        for edit in sorted {
            if let last = filtered.last, edit.0.location < NSMaxRange(last.0) { continue }
            filtered.append(edit)
        }
        sorted = filtered
        guard !sorted.isEmpty, let storage = textStorage else { return [] }
        guard shouldChangeText(inRanges: sorted.map { NSValue(range: $0.0) }, replacementStrings: sorted.map(\.1))
        else { return [] }
        breakUndoCoalescing()
        storage.beginEditing()
        for (range, text) in sorted.reversed() { storage.replaceCharacters(in: range, with: text) }
        storage.endEditing()
        didChangeText()

        var delta = 0
        var result: [NSRange] = []
        for (range, text) in sorted {
            let length = text.utf16.count
            result.append(NSRange(location: range.location + delta, length: length))
            delta += length - range.length
        }
        return result
    }

    private func insertAtAllCursors(_ text: String) {
        let inserted = applyEdits(allSelections.map { ($0, text) })
        setCursors(inserted.map { NSRange(location: NSMaxRange($0), length: 0) })
    }

    private func deleteAtAllCursors(forward: Bool) {
        let ns = string as NSString
        let edits: [(NSRange, String)] = allSelections.compactMap { r in
            if r.length > 0 { return (r, "") }
            if forward {
                guard r.location < ns.length else { return nil }
                return (ns.rangeOfComposedCharacterSequence(at: r.location), "")
            }
            guard r.location > 0 else { return nil }
            return (ns.rangeOfComposedCharacterSequence(at: r.location - 1), "")
        }
        guard !edits.isEmpty else { return }
        let result = applyEdits(edits)
        setCursors(result.map { NSRange(location: $0.location, length: 0) })
    }

    private func moveAllCursors(by direction: Int) {
        let ns = string as NSString
        let moved = allSelections.map { r -> NSRange in
            if r.length > 0 { return NSRange(location: direction < 0 ? r.location : NSMaxRange(r), length: 0) }
            if direction < 0 {
                guard r.location > 0 else { return r }
                return NSRange(location: ns.rangeOfComposedCharacterSequence(at: r.location - 1).location, length: 0)
            }
            guard r.location < ns.length else { return r }
            return NSRange(location: NSMaxRange(ns.rangeOfComposedCharacterSequence(at: r.location)), length: 0)
        }
        var unique: [NSRange] = []
        for r in moved where !unique.contains(r) { unique.append(r) }
        setCursors(unique)
    }

    /// Inserts text through NSTextView's normal path, bypassing the editor's typing hooks.
    func insertPlain(_ text: String) {
        super.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    // MARK: - Occurrences (⌘D, ⇧⌘L)

    func selectNextOccurrence() {
        let primary = selectedRange()
        if !hasMultipleCursors && primary.length == 0 {
            let word = selectionRange(forProposedRange: primary, granularity: .selectByWord)
            if word.length > 0 { setSelectedRange(word) }
            return
        }
        let ns = string as NSString
        let needle = ns.substring(with: primary)
        guard !needle.isEmpty else { return }
        let current = allSelections
        let searchFrom = NSMaxRange(current.last ?? primary)
        var found = ns.range(of: needle, options: [], range: NSRange(location: searchFrom, length: ns.length - searchFrom))
        if found.location == NSNotFound {
            found = ns.range(of: needle, options: [], range: NSRange(location: 0, length: searchFrom))
        }
        guard found.location != NSNotFound, !current.contains(found) else { NSSound.beep(); return }
        // The original selection stays primary so the view doesn't jump around.
        extraCursors = current.filter { $0 != primary } + [found]
        scrollRangeToVisible(found)
    }

    func selectAllOccurrences() {
        var primary = selectedRange()
        if primary.length == 0 { primary = selectionRange(forProposedRange: primary, granularity: .selectByWord) }
        let ns = string as NSString
        guard primary.length > 0 else { return }
        let needle = ns.substring(with: primary)
        var ranges: [NSRange] = []
        var search = NSRange(location: 0, length: ns.length)
        while true {
            let r = ns.range(of: needle, options: [], range: search)
            guard r.location != NSNotFound else { break }
            ranges.append(r)
            let next = NSMaxRange(r)
            search = NSRange(location: next, length: ns.length - next)
            if ranges.count > 5000 { break }
        }
        setSelectedRange(primary)
        extraCursors = ranges.filter { $0 != primary }
    }

    // MARK: - Keyboard

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        if hasMultipleCursors && replacementRange.location == NSNotFound {
            insertAtAllCursors(text)
            return
        }
        if editor?.handleTyping(text) == true { return }
        super.insertText(string, replacementRange: replacementRange)
        editor?.didInsert(text)
    }

    /// ⌘/ toggles comments even if the menu shortcut doesn't reach us (focus, keyboard layout).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if window?.firstResponder === self, flags == .command, event.charactersIgnoringModifiers == "/" {
            editor?.toggleComment()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if let vim = editor?.vim, vim.isEnabled, !(editor?.completion.isVisible ?? false), vim.handle(event) { return }
        super.keyDown(with: event)
    }

    override func doCommand(by selector: Selector) {
        if editor?.completion.handle(selector) == true { return }
        if selector == #selector(cancelOperation(_:)), let vim = editor?.vim, vim.isEnabled, vim.mode == .insert {
            vim.enterNormalMode()
            return
        }

        if hasMultipleCursors {
            switch selector {
            case #selector(deleteBackward(_:)): deleteAtAllCursors(forward: false); return
            case #selector(deleteForward(_:)): deleteAtAllCursors(forward: true); return
            case #selector(insertNewline(_:)): insertAtAllCursors("\n"); return
            case #selector(insertTab(_:)): insertAtAllCursors("\t"); return
            case #selector(moveLeft(_:)): moveAllCursors(by: -1); return
            case #selector(moveRight(_:)): moveAllCursors(by: 1); return
            case #selector(cancelOperation(_:)): collapseToPrimaryCursor(); return
            default: collapseToPrimaryCursor()
            }
        }

        if selector == #selector(insertNewline(_:)), editor?.handleNewline() == true { return }
        if selector == #selector(insertTab(_:)), editor?.handleTab() == true { return }
        if selector == #selector(insertBacktab(_:)) {
            editor?.shiftLines(by: -1)
            return
        }
        if selector == #selector(cancelOperation(_:)), editor?.find.isVisible == true {
            editor?.find.hide()
            return
        }
        super.doCommand(by: selector)
        if selector == #selector(deleteBackward(_:)) { editor?.completion.update(manual: false) }
    }

    /// ⌥⎋ and F5 — show completions.
    override func complete(_ sender: Any?) {
        editor?.completion.update(manual: true)
    }

    override func paste(_ sender: Any?) {
        guard hasMultipleCursors, let text = NSPasteboard.general.string(forType: .string) else {
            super.paste(sender)
            return
        }
        // One line per cursor if the counts match (e.g. after copying from several cursors).
        let lines = text.components(separatedBy: "\n")
        let cursors = allSelections
        let edits = lines.count == cursors.count
            ? zip(cursors, lines).map { ($0, $1) }
            : cursors.map { ($0, text) }
        let inserted = applyEdits(edits)
        setCursors(inserted.map { NSRange(location: NSMaxRange($0), length: 0) })
    }

    override func copy(_ sender: Any?) {
        guard hasMultipleCursors else { super.copy(sender); return }
        let ns = string as NSString
        let text = allSelections.map { ns.substring(with: $0) }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    override func cut(_ sender: Any?) {
        guard hasMultipleCursors else { super.cut(sender); return }
        copy(sender)
        deleteAtAllCursors(forward: false)
    }

    // MARK: - Find bar actions (Edit ▸ Find menu)

    override func performFindPanelAction(_ sender: Any?) {
        performFind(tag: (sender as? NSValidatedUserInterfaceItem)?.tag ?? NSTextFinder.Action.showFindInterface.rawValue)
    }

    override func performTextFinderAction(_ sender: Any?) {
        performFind(tag: (sender as? NSValidatedUserInterfaceItem)?.tag ?? NSTextFinder.Action.showFindInterface.rawValue)
    }

    private func performFind(tag: Int) {
        guard let find = editor?.find else { return }
        switch NSTextFinder.Action(rawValue: tag) {
        case .showFindInterface: find.show(replace: false)
        case .showReplaceInterface: find.show(replace: true)
        case .nextMatch: find.next()
        case .previousMatch: find.previous()
        case .replaceAll: find.replaceAll()
        case .replace, .replaceAndFind: find.replaceCurrent()
        case .setSearchString: find.useSelection()
        case .hideFindInterface: find.hide()
        case .selectAll: find.selectAll()
        default: find.show(replace: false)
        }
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(performFindPanelAction(_:)) || item.action == #selector(performTextFinderAction(_:)) {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        editor?.completion.hide()
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let point = convert(event.locationInWindow, from: nil)

        if flags == .command, event.clickCount == 1 {
            let index = characterIndexForInsertion(at: point)
            if editor?.jumpToDefinition(at: index) == true { return }
        }

        if flags == .option, event.clickCount == 1 {
            let before = allSelections
            super.mouseDown(with: event)     // tracks until mouse up; a drag makes a column selection
            let after = selectedRanges.map(\.rangeValue)
            if after.count == 1, after[0].length == 0 {
                var cursors = before
                if let existing = cursors.firstIndex(of: after[0]), cursors.count > 1 {
                    cursors.remove(at: existing)       // ⌥-click on a cursor removes it
                } else {
                    cursors.append(after[0])
                }
                setCursors(cursors)
            }
            return
        }

        extraCursors = []
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        guard let items = editor?.contextMenuItems(at: index), !items.isEmpty else { return menu }
        for (offset, item) in items.enumerated() { menu.insertItem(item, at: offset) }
        menu.insertItem(.separator(), at: items.count)
        return menu
    }

    override func resignFirstResponder() -> Bool {
        editor?.completion.hide()
        editor?.mathPreview.hide()
        return super.resignFirstResponder()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        editor?.mathPreview.mouseMoved(to: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        editor?.mathPreview.mouseExited()
    }

    /// Dropped images become \includegraphics, .tex files \input, .bib files \addbibresource.
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                         options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty, let editor {
            let index = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
            if editor.handleDrop(urls, at: index) { return true }
        }
        return super.performDragOperation(sender)
    }

    // MARK: - Drawing

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let editor else { return }
        let theme = editor.theme

        if highlightsCurrentLine, !hasMultipleCursors, selectedRange().length == 0,
           let band = currentLineRect(editor) {
            theme.color(theme.currentLine).setFill()
            NSRect(x: bounds.minX, y: band.minY, width: bounds.width, height: band.height).intersection(rect).fill()
        }

        if let column = pageGuideColumn {
            let x = textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 5) + editor.characterWidth * CGFloat(column)
            theme.color(theme.gutterForeground).withAlphaComponent(0.3).setFill()
            NSRect(x: floor(x) + 0.5, y: rect.minY, width: 1, height: rect.height).fill()
        }
    }

    private func currentLineRect(_ editor: EditorController) -> NSRect? {
        let location = selectedRange().location
        let line = editor.lineIndex.range(ofLine: editor.lineIndex.line(at: location))
        if line.length > 0 {
            let rects = rects(for: line)
            guard let first = rects.first else { return nil }
            return rects.dropFirst().reduce(first) { $0.union($1) }
        }
        return caretRect(at: location)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let editor else { return }
        let theme = editor.theme

        // Vim block cursor
        if drawsBlockCursor, selectedRange().length == 0, let caret = caretRect(at: selectedRange().location) {
            let width = editor.characterWidth
            theme.color(theme.cursor).withAlphaComponent(0.45).setFill()
            NSRect(x: caret.minX, y: caret.minY, width: width, height: caret.height).fill()
        }

        // Matching bracket outlines
        if !bracketRanges.isEmpty {
            theme.color(theme.foreground).withAlphaComponent(0.45).setStroke()
            for range in bracketRanges {
                for rect in rects(for: range) where rect.intersects(dirtyRect) {
                    let path = NSBezierPath(roundedRect: rect.insetBy(dx: -0.5, dy: 0.5), xRadius: 2, yRadius: 2)
                    path.lineWidth = 1
                    path.stroke()
                }
            }
        }

        // Extra cursors and their selections
        guard !extraCursors.isEmpty else { return }
        let selection = theme.color(theme.selection).withAlphaComponent(0.55)
        let caret = insertionPointColor ?? theme.color(theme.cursor)
        for range in extraCursors {
            if range.length > 0 {
                selection.setFill()
                for rect in rects(for: range) where rect.intersects(dirtyRect) { rect.fill(using: .sourceOver) }
            } else if let rect = caretRect(at: range.location), rect.intersects(dirtyRect) {
                caret.setFill()
                rect.fill()
            }
        }
    }

    /// Rectangles (in view coordinates) covering `range`.
    func rects(for range: NSRange) -> [NSRect] {
        guard range.length > 0, NSMaxRange(range) <= (string as NSString).length else { return [] }
        let origin = textContainerOrigin
        if let layoutManager = textLayoutManager, let storage = layoutManager.textContentManager as? NSTextContentStorage,
           let start = storage.location(storage.documentRange.location, offsetBy: range.location),
           let end = storage.location(start, offsetBy: range.length),
           let textRange = NSTextRange(location: start, end: end) {
            var result: [NSRect] = []
            layoutManager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
                result.append(frame.offsetBy(dx: origin.x, dy: origin.y))
                return true
            }
            return result
        }
        if let layoutManager, let container = textContainer {
            var result: [NSRect] = []
            let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            layoutManager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                                  in: container) { rect, _ in
                result.append(rect.offsetBy(dx: origin.x, dy: origin.y))
            }
            return result
        }
        return []
    }

    /// A 1.5pt-wide caret rectangle at `location`.
    func caretRect(at location: Int) -> NSRect? {
        let ns = string as NSString
        let width: CGFloat = 1.5
        if location < ns.length, ns.character(at: location) != 0x0A,
           let rect = rects(for: NSRange(location: location, length: 1)).first {
            return NSRect(x: rect.minX, y: rect.minY, width: width, height: rect.height)
        }
        if location > 0, ns.character(at: location - 1) != 0x0A,
           let rect = rects(for: NSRange(location: location - 1, length: 1)).first {
            return NSRect(x: rect.maxX, y: rect.minY, width: width, height: rect.height)
        }
        // Empty line: use the newline character's position, or the line above.
        if location < ns.length, let rect = rects(for: NSRange(location: location, length: 1)).first {
            return NSRect(x: textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 5), y: rect.minY,
                          width: width, height: rect.height)
        }
        if location > 0, let rect = rects(for: NSRange(location: location - 1, length: 1)).first {
            return NSRect(x: textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 5), y: rect.maxY,
                          width: width, height: rect.height)
        }
        return nil
    }
}
