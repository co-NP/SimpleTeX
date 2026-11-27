import AppKit
import Observation

/// In-file find and replace with plain, whole-word and regular-expression modes.
@Observable
final class FindModel {
    var isVisible = false
    var showsReplace = false
    var query = ""
    var replacement = ""
    var isRegex = false
    var isCaseSensitive = false
    var isWholeWord = false

    private(set) var matchCount = 0
    private(set) var currentIndex: Int?
    private(set) var error: String?
    /// Bumped to ask the find field to take focus.
    private(set) var focusRequest = 0

    @ObservationIgnored weak var editor: EditorController?
    @ObservationIgnored private var matches: [NSTextCheckingResult] = []
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    static let maximumMatches = 10_000

    // MARK: - Showing

    func show(replace: Bool) {
        if let textView = editor?.textView {
            let selection = textView.selectedRange()
            if selection.length > 0, selection.length < 200 {
                let selected = textView.string(in: selection)
                if !selected.contains("\n") { query = isRegex ? NSRegularExpression.escapedPattern(for: selected) : selected }
            }
        }
        isVisible = true
        showsReplace = showsReplace || replace
        focusRequest += 1
        refresh(selectNearest: false)
    }

    func hide() {
        isVisible = false
        matches = []
        matchCount = 0
        currentIndex = nil
        editor?.setFindHighlights([])
        if let textView = editor?.textView { textView.window?.makeFirstResponder(textView) }
    }

    func useSelection() {
        guard let textView = editor?.textView else { return }
        let selected = textView.string(in: textView.selectedRange())
        guard !selected.isEmpty else { return }
        query = isRegex ? NSRegularExpression.escapedPattern(for: selected) : selected
        refresh(selectNearest: false)
    }

    // MARK: - Searching

    func makeRegex() throws -> NSRegularExpression? {
        guard !query.isEmpty else { return nil }
        var pattern = isRegex ? query : NSRegularExpression.escapedPattern(for: query)
        if isWholeWord { pattern = #"(?<![\p{L}\p{N}_@])(?:"# + pattern + #")(?![\p{L}\p{N}_@])"# }
        var options: NSRegularExpression.Options = isCaseSensitive ? [] : [.caseInsensitive]
        if isRegex { options.insert(.anchorsMatchLines) }
        return try NSRegularExpression(pattern: pattern, options: options)
    }

    /// Recomputes matches. With `selectNearest`, moves the selection to the first match after the cursor.
    func refresh(selectNearest: Bool) {
        guard isVisible, let textView = editor?.textView else { return }
        let text = textView.string
        do {
            error = nil
            guard let regex = try makeRegex() else {
                matches = []
                update(current: nil)
                return
            }
            var found: [NSTextCheckingResult] = []
            regex.enumerateMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) { result, _, stop in
                guard let result, result.range.length > 0 else { return }
                found.append(result)
                if found.count >= Self.maximumMatches { stop.pointee = true }
            }
            matches = found
        } catch {
            matches = []
            self.error = "Invalid regular expression"
        }
        let selection = textView.selectedRange()
        var current = matches.firstIndex { $0.range == selection }
        if selectNearest {
            current = matches.firstIndex { $0.range.location >= selection.location } ?? (matches.isEmpty ? nil : 0)
            if let current { select(matches[current].range) }
        }
        update(current: current)
    }

    /// Debounced refresh after the text changes.
    func textDidChange() {
        guard isVisible else { return }
        refreshTask?.cancel()
        refreshTask = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            refresh(selectNearest: false)
        }
    }

    func next() { step(forward: true) }
    func previous() { step(forward: false) }

    private func step(forward: Bool) {
        if !isVisible { isVisible = true; refresh(selectNearest: false) }
        guard let textView = editor?.textView, !matches.isEmpty else { NSSound.beep(); return }
        let selection = textView.selectedRange()
        let index: Int
        if forward {
            index = matches.firstIndex { $0.range.location > selection.location
                || ($0.range.location == selection.location && selection.length == 0) } ?? 0
        } else {
            index = matches.lastIndex { $0.range.location < selection.location } ?? matches.count - 1
        }
        select(matches[index].range)
        update(current: index)
    }

    // MARK: - Replacing

    func replaceCurrent() {
        guard let textView = editor?.textView else { return }
        let selection = textView.selectedRange()
        guard let match = matches.first(where: { $0.range == selection }) else { next(); return }
        let text = replacementText(for: match, in: textView.string)
        if textView.shouldChangeText(in: match.range, replacementString: text) {
            textView.textStorage?.replaceCharacters(in: match.range, with: text)
            textView.didChangeText()
            textView.setSelectedRange(NSRange(location: match.range.location + text.utf16.count, length: 0))
        }
        refresh(selectNearest: true)
    }

    func replaceAll() {
        guard let textView = editor?.textView, !matches.isEmpty else { return }
        let text = textView.string
        let edits = matches.map { ($0.range, replacementText(for: $0, in: text)) }
        textView.applyEdits(edits)
        refresh(selectNearest: false)
    }

    /// Turns every match into a cursor (multi-cursor editing).
    func selectAll() {
        guard let textView = editor?.textView, !matches.isEmpty else { return }
        textView.setCursors(matches.map(\.range))
        textView.window?.makeFirstResponder(textView)
    }

    private func replacementText(for match: NSTextCheckingResult, in text: String) -> String {
        guard isRegex, let regex = try? makeRegex() else { return replacement }
        return regex.replacementString(for: match, in: text, offset: 0, template: replacement)
    }

    // MARK: - Helpers

    private func select(_ range: NSRange) {
        guard let textView = editor?.textView else { return }
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
        textView.showFindIndicator(for: range)
    }

    private func update(current: Int?) {
        matchCount = matches.count
        currentIndex = current
        editor?.setFindHighlights(matches.map(\.range))
    }
}
