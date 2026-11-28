import AppKit

/// What an editor needs from its project window.
protocol EditorServices: AnyObject {
    var index: ProjectIndex { get }
    /// Directory that `\input` and `\includegraphics` paths are relative to (the main file's folder).
    var completionBaseDirectory: URL? { get }
    var projectFiles: [URL] { get }
    var projectRoot: URL? { get }
    func jumpToDefinition(_ token: CompletionProvider.Token) -> Bool
    func editorTextDidChange(_ editor: EditorController)
    func renameSymbol(_ token: CompletionProvider.Token)
    func performEditorCommand(_ command: String, from editor: EditorController)
}

/// Owns the AppKit text view for one document: highlighting, spelling, line numbers,
/// completion, find, multi-cursor support and cursor tracking.
final class EditorController: NSObject {
    let scrollView: NSScrollView
    let textView: LaTeXTextView
    private let ruler: LineNumberRuler

    weak var document: EditorDocument?
    weak var services: EditorServices? {
        didSet { attachIndex() }
    }

    let find = FindModel()
    private(set) lazy var completion = CompletionController(editor: self)
    private(set) lazy var vim = VimController(editor: self)
    private(set) lazy var mathPreview = MathPreviewController(editor: self)
    var settings: EditorSettings { .shared }

    private let undoManager = UndoManager()
    private(set) var lineIndex = LineIndex()
    private var highlighter: LaTeXHighlighter
    let isTeXFile: Bool

    // Linked \begin/\end name editing
    struct LinkedEnvironment { var active: NSRange; var partner: NSRange }
    var linkedEnvironment: LinkedEnvironment?
    var isMirroring = false
    var linkedEditTracked = false

    /// Issue markers from the last build, by 1-based line.
    var markers: [Int: BuildIssue.Severity] = [:] {
        didSet { ruler.needsDisplay = true }
    }

    var text: String { textView.string }
    var theme: Theme { highlighter.theme }
    var currentLine: Int { lineIndex.line(at: textView.selectedRange().location) }

    init(text: String, fileExtension: String = "tex") {
        let settings = EditorSettings.shared
        let ext = fileExtension.lowercased()
        isTeXFile = ["tex", "ltx"].contains(ext)
        highlighter = LaTeXHighlighter(theme: settings.current, font: settings.font)
        highlighter.checksFile = isTeXFile
        highlighter.lineSpacing = settings.lineSpacing
        highlighter.tabWidth = settings.tabWidth

        (scrollView, textView) = Self.makeTextView()
        ruler = LineNumberRuler(scrollView: scrollView)
        super.init()

        find.editor = self
        textView.editor = self
        configureTextView()
        textView.string = text
        lineIndex.rebuild(textView.string as NSString)
        textView.delegate = self
        textView.textStorage?.delegate = self

        ruler.controller = self
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        applySettings()

        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.contentView.postsFrameChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(viewDidScroll),
                           name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        center.addObserver(self, selector: #selector(viewDidResize),
                           name: NSView.frameDidChangeNotification, object: scrollView.contentView)
        center.addObserver(self, selector: #selector(settingsDidChange),
                           name: EditorSettings.didChange, object: nil)
    }

    /// AppKit doesn't retain a text view's delegates; detach so late callbacks (e.g. background spell
    /// checking after a tab closes) can't reach a freed controller.
    isolated deinit {
        textView.delegate = nil
        textView.textStorage?.delegate = nil
        textView.editor = nil
        NotificationCenter.default.removeObserver(self)
    }

    private static func makeTextView() -> (NSScrollView, LaTeXTextView) {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        let size = scrollView.contentSize
        let textView = LaTeXTextView(usingTextLayoutManager: true)
        textView.frame = NSRect(origin: .zero, size: size)
        textView.minSize = NSSize(width: 0, height: size.height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        scrollView.documentView = textView
        return (scrollView, textView)
    }

    private func configureTextView() {
        let tv = textView
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.usesFindBar = false
        tv.usesFindPanel = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.textContainerInset = NSSize(width: 6, height: 8)
        tv.allowsCharacterPickerTouchBarItem = false
    }

    // MARK: - Settings, theme and wrapping

    @objc private func settingsDidChange() {
        let settings = EditorSettings.shared
        let context = highlighter.context
        highlighter = LaTeXHighlighter(theme: settings.current, font: settings.font)
        highlighter.context = context
        highlighter.checksFile = isTeXFile
        highlighter.lineSpacing = settings.lineSpacing
        highlighter.tabWidth = settings.tabWidth
        applySettings()
        indexDidChange()
    }

    private func applySettings() {
        let settings = EditorSettings.shared
        let theme = highlighter.theme
        textView.font = highlighter.font
        textView.backgroundColor = theme.color(theme.background)
        textView.insertionPointColor = theme.color(theme.cursor)
        textView.selectedTextAttributes = [.backgroundColor: theme.color(theme.selection)]
        textView.typingAttributes = [.font: highlighter.font, .foregroundColor: theme.color(theme.foreground),
                                     // (no .texSpelling: new text is unmarked until the spell checker sees it)
                                     .paragraphStyle: highlighter.paragraphStyle(indentColumns: 0)]
        textView.isContinuousSpellCheckingEnabled = settings.spellCheck
        if !settings.spellCheck { clearSpellingMarks() }
        textView.highlightsCurrentLine = settings.highlightCurrentLine
        textView.pageGuideColumn = settings.showPageGuide && settings.wrapMode != .window ? settings.wrapColumn : nil
        scrollView.backgroundColor = theme.color(theme.background)
        scrollView.scrollerKnobStyle = theme.isSystem ? .default : (theme.isDark ? .light : .dark)
        scrollView.rulersVisible = settings.showLineNumbers
        vim.isEnabled = settings.vimMode
        applyWrapping()
        rehighlightAll()
        ruler.updateThickness(force: true)
        ruler.needsDisplay = true
        textView.needsDisplay = true
    }

    /// Width of one character in the editor font.
    var characterWidth: CGFloat {
        ("0" as NSString).size(withAttributes: [.font: highlighter.font]).width
    }

    private func applyWrapping() {
        guard let container = textView.textContainer else { return }
        let settings = EditorSettings.shared
        switch settings.wrapMode {
        case .window:
            scrollView.hasHorizontalScroller = false
            textView.isHorizontallyResizable = false
            container.widthTracksTextView = true
            container.containerSize = NSSize(width: scrollView.contentSize.width, height: .greatestFiniteMagnitude)
        case .none:
            scrollView.hasHorizontalScroller = true
            textView.isHorizontallyResizable = true
            container.widthTracksTextView = false
            container.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        case .column:
            // Wrap at the column limit, or at the window edge if the window is narrower.
            scrollView.hasHorizontalScroller = false
            textView.isHorizontallyResizable = false
            container.widthTracksTextView = false
            let columnWidth = characterWidth * CGFloat(settings.wrapColumn) + container.lineFragmentPadding * 2
            let available = scrollView.contentSize.width - textView.textContainerInset.width * 2
            container.containerSize = NSSize(width: max(100, min(columnWidth, available)), height: .greatestFiniteMagnitude)
        }
    }

    @objc private func viewDidResize() {
        if EditorSettings.shared.wrapMode == .column { applyWrapping() }
    }

    func rehighlightAll() {
        if let storage = textView.textStorage { highlighter.highlightAll(storage) }
    }

    // MARK: - Project index

    private func attachIndex() {
        NotificationCenter.default.removeObserver(self, name: ProjectIndex.didChange, object: nil)
        guard let index = services?.index else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(indexDidChange),
                                               name: ProjectIndex.didChange, object: index)
        indexDidChange()
    }

    @objc private func indexDidChange() {
        guard let index = services?.index else { return }
        var context = HighlightContext()
        context.checkCommands = index.isReady && isTeXFile && EditorSettings.shared.checkCommands
        context.checkReferences = index.isReady && isTeXFile
        context.checkCitations = index.isReady && isTeXFile && !index.citations.isEmpty
        context.knownCommands = index.knownCommands
        context.userMacros = index.macros
        context.labelCounts = index.labelCounts
        context.citations = Set(index.citations.keys)
        highlighter.context = context
        rehighlightAll()
    }

    func completionSymbols(for request: CompletionRequest) -> CompletionSymbols {
        var symbols = CompletionSymbols()
        guard let services else { return symbols }
        let index = services.index
        switch request.context {
        case .command:
            symbols.userMacros = Array(index.macros.values)
            if !request.prefix.isEmpty {
                let first = request.prefix.first!
                symbols.packageCommands = index.packageDefinitions.commands.filter {
                    $0.first?.lowercased() == first.lowercased()
                }
            }
        case .argument(let kind, _):
            switch kind {
            case .label: symbols.labels = Array(index.labels.values)
            case .citation: symbols.citations = Array(index.citations.values)
            case .beginEnvironment, .endEnvironment:
                symbols.environments = index.knownEnvironments.sorted()
                symbols.openEnvironment = openEnvironment(before: request.range.location)
            case .texFile, .graphicsFile, .bibFile:
                symbols.files = services.projectFiles
                symbols.baseDirectory = services.completionBaseDirectory
            case .other:
                break
            }
        }
        return symbols
    }

    // MARK: - Navigation

    func focus() {
        textView.window?.makeFirstResponder(textView)
    }

    /// Moves the cursor to a 1-based line, scrolls to it and flashes it.
    func goTo(line: Int) {
        let range = lineIndex.range(ofLine: line - 1)
        textView.collapseToPrimaryCursor()
        textView.setSelectedRange(NSRange(location: range.location, length: 0))
        textView.scrollRangeToVisible(range)
        focus()
        if range.length > 0 { textView.showFindIndicator(for: range) }
    }

    func promptGoToLine() {
        let alert = NSAlert()
        alert.messageText = "Go to Line"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        field.placeholderString = "Line number (1–\(lineIndex.lineCount))"
        alert.accessoryView = field
        alert.addButton(withTitle: "Go")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn, let line = Int(field.stringValue.trimmingCharacters(in: .whitespaces))
        else { return }
        goTo(line: line)
    }

    func jumpToDefinition(at location: Int) -> Bool {
        guard let token = CompletionProvider.token(in: textView.string as NSString, at: location),
              let services else { return false }
        return services.jumpToDefinition(token)
    }

    func renameSymbolAtCursor() {
        let location = textView.selectedRange().location
        guard let token = CompletionProvider.token(in: textView.string as NSString, at: location) else {
            NSSound.beep()
            return
        }
        services?.renameSymbol(token)
    }

    func jumpToDefinitionAtCursor() {
        if !jumpToDefinition(at: textView.selectedRange().location) { NSSound.beep() }
    }

    /// Replaces the whole text undoably (external reload, crash recovery), keeping the cursor nearby.
    func replaceAllText(with newText: String) {
        let selection = textView.selectedRange()
        let all = NSRange(location: 0, length: (textView.string as NSString).length)
        if textView.shouldChangeText(in: all, replacementString: newText) {
            textView.textStorage?.replaceCharacters(in: all, with: newText)
            textView.didChangeText()
        }
        let length = (newText as NSString).length
        textView.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
    }

    // MARK: - Find highlights

    func setFindHighlights(_ ranges: [NSRange]) {
        let color = theme.color(theme.warning).withAlphaComponent(0.28)
        if let layoutManager = textView.textLayoutManager,
           let storage = layoutManager.textContentManager as? NSTextContentStorage {
            layoutManager.removeRenderingAttribute(.backgroundColor, for: layoutManager.documentRange)
            for range in ranges {
                guard let start = storage.location(storage.documentRange.location, offsetBy: range.location),
                      let end = storage.location(start, offsetBy: range.length),
                      let textRange = NSTextRange(location: start, end: end) else { continue }
                layoutManager.addRenderingAttribute(.backgroundColor, value: color, for: textRange)
            }
        } else if let layoutManager = textView.layoutManager {
            let all = NSRange(location: 0, length: (textView.string as NSString).length)
            layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: all)
            for range in ranges {
                layoutManager.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: range)
            }
        }
        textView.needsDisplay = true
    }

    // MARK: - Context menu

    func contextMenuItems(at location: Int) -> [NSMenuItem] {
        guard let token = CompletionProvider.token(in: textView.string as NSString, at: location) else { return [] }
        var items: [NSMenuItem] = []
        let jump = NSMenuItem(title: "Jump to Definition", action: #selector(menuJumpToDefinition(_:)), keyEquivalent: "")
        jump.target = self
        jump.representedObject = location
        items.append(jump)
        let rename = NSMenuItem(title: "Rename…", action: #selector(menuRename(_:)), keyEquivalent: "")
        rename.target = self
        rename.representedObject = location
        items.append(rename)
        if case .command(let name) = token, highlighter.context.checkCommands,
           !highlighter.context.knownCommands.contains(name) {
            let ignore = NSMenuItem(title: "Ignore Command \\\(name)", action: #selector(menuIgnoreCommand(_:)), keyEquivalent: "")
            ignore.target = self
            ignore.representedObject = name
            items.append(ignore)
        }
        return items
    }

    @objc private func menuJumpToDefinition(_ sender: NSMenuItem) {
        if let location = sender.representedObject as? Int, !jumpToDefinition(at: location) { NSSound.beep() }
    }

    @objc private func menuRename(_ sender: NSMenuItem) {
        guard let location = sender.representedObject as? Int,
              let token = CompletionProvider.token(in: textView.string as NSString, at: location) else { return }
        services?.renameSymbol(token)
    }

    @objc private func menuIgnoreCommand(_ sender: NSMenuItem) {
        if let name = sender.representedObject as? String { services?.index.ignore(command: name) }
    }

    @objc private func viewDidScroll() {
        ruler.needsDisplay = true
        completion.hide()
        mathPreview.hide()
    }
}

// MARK: - NSTextViewDelegate

extension EditorController: NSTextViewDelegate {
    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange,
                  replacementString: String?) -> Bool {
        trackLinkedEdit(affectedRange: affectedCharRange, replacement: replacementString)
        return true
    }

    func textDidChange(_ notification: Notification) {
        mathPreview.hide()
        // Edits that bypassed shouldChangeTextIn (e.g. several ranges at once) invalidate the link.
        if !linkedEditTracked && !isMirroring { linkedEnvironment = nil }
        linkedEditTracked = false
        document?.textDidChange()
        services?.editorTextDidChange(self)
        find.textDidChange()
        ruler.needsDisplay = true
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        let location = textView.selectedRange().location
        let line = lineIndex.line(at: location)
        let column = location - lineIndex.range(ofLine: line).location + 1
        let position = CursorPosition(line: line + 1, column: column)
        if document?.cursor != position { document?.cursor = position }
        ruler.needsDisplay = true
        if textView.highlightsCurrentLine || textView.drawsBlockCursor { textView.needsDisplay = true }
        updateBracketMatch()
        // AppKit reports the new selection before the edit reaches the text storage delegate,
        // so check the linked environment once the edit has been processed.
        if !isMirroring {
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isMirroring else { return }
                self.updateLinkedEnvironment()
            }
        }
        if completion.isVisible { completion.update(manual: false) }
    }

    /// Each document has its own undo stack, so ⌘Z never touches a hidden tab.
    func undoManager(for view: NSTextView) -> UndoManager? {
        undoManager
    }

    /// Drops spelling results for command names, math and non-prose arguments.
    func textView(_ view: NSTextView, didCheckTextIn range: NSRange, types checkingTypes: NSTextCheckingTypes,
                  options: [NSSpellChecker.OptionKey: Any], results: [NSTextCheckingResult],
                  orthography: NSOrthography, wordCount: Int) -> [NSTextCheckingResult] {
        let string = view.string as NSString
        let misspelled = isTeXFile
            ? results.filter { $0.resultType == .spelling && SpellFilter.shouldCheck($0.range, in: string) }.map(\.range)
            : []
        markSpelling(misspelled, checked: range)
        // Spelling is drawn by LaTeXTextView as a wavy line, so AppKit doesn't get those results.
        return results.filter { $0.resultType != .spelling }
    }

    /// Replaces the spelling marks inside `checked` with `ranges`.
    func markSpelling(_ ranges: [NSRange], checked: NSRange) {
        guard let storage = textView.textStorage else { return }
        let all = NSRange(location: 0, length: storage.length)
        let area = NSIntersectionRange(checked, all)
        storage.beginEditing()
        if area.length > 0 { storage.removeAttribute(.texSpelling, range: area) }
        for r in ranges where NSMaxRange(r) <= storage.length && r.length > 0 {
            storage.addAttribute(.texSpelling, value: true, range: r)
        }
        storage.endEditing()
        textView.needsDisplay = true
    }

    func clearSpellingMarks() {
        guard let storage = textView.textStorage, storage.length > 0 else { return }
        storage.removeAttribute(.texSpelling, range: NSRange(location: 0, length: storage.length))
        textView.needsDisplay = true
    }
}

// MARK: - NSTextStorageDelegate

extension EditorController: NSTextStorageDelegate {
    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        lineIndex.rebuild(textStorage.string as NSString)
        highlighter.highlight(textStorage, around: editedRange)
        ruler.updateThickness()
    }
}
