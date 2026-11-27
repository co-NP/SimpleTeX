import AppKit

private let environmentRegex = try! NSRegularExpression(pattern: #"\\(begin|end)\s*\{([^}\n]*)\}"#)
private let trailingBegin = try! NSRegularExpression(
    pattern: #"\\begin\s*\{([^}]+)\}(?:\s*(?:\[[^\]\n]*\]|\{[^}\n]*\}))*\s*$"#)

extension EditorController {
    // MARK: - Typing hooks

    /// Bracket pairing. Returns true if the keystroke was handled.
    func handleTyping(_ text: String) -> Bool {
        guard EditorSettings.shared.autoPairBrackets, text.count == 1, let char = text.first,
              !textView.hasMultipleCursors else { return false }
        let ns = textView.string as NSString
        let selection = textView.selectedRange()
        let pairs: [Character: Character] = ["{": "}", "[": "]", "(": ")"]

        if let close = pairs[char] {
            // "\{" is an escaped brace, not a group.
            if selection.location > 0, ns.character(at: selection.location - 1) == 0x5C { return false }
            if selection.length > 0 {
                let inner = ns.substring(with: selection)
                textView.insertPlain(String(char) + inner + String(close))
                textView.setSelectedRange(NSRange(location: selection.location + 1, length: (inner as NSString).length))
                return true
            }
            let next: unichar? = selection.location < ns.length ? ns.character(at: selection.location) : nil
            let closesBefore = next.map { " \t\n)]},.;:".utf16.contains($0) } ?? true
            guard closesBefore else { return false }
            textView.insertPlain(String(char) + String(close))
            textView.setSelectedRange(NSRange(location: selection.location + 1, length: 0))
            didInsert(text)
            return true
        }

        if ")]}".contains(char), selection.length == 0, selection.location < ns.length,
           ns.character(at: selection.location) == char.utf16.first {
            textView.setSelectedRange(NSRange(location: selection.location + 1, length: 0))
            return true
        }
        return false
    }

    /// Called after ordinary typing; opens or refreshes completions.
    func didInsert(_ text: String) {
        guard text.count == 1 else { return }
        completion.update(manual: false)
    }

    /// Keeps indentation, and closes `\begin{env}` with a matching `\end{env}`.
    func handleNewline() -> Bool {
        guard !textView.hasMultipleCursors else { return false }
        let ns = textView.string as NSString
        let selection = textView.selectedRange()
        let line = ns.lineRange(for: NSRange(location: selection.location, length: 0))
        let before = ns.substring(with: NSRange(location: line.location, length: selection.location - line.location))
        let indent = String(before.prefix { $0 == " " || $0 == "\t" })
        let unit = EditorSettings.shared.indentUnit

        let beforeNS = before as NSString
        if EditorSettings.shared.autoCloseEnvironments, let m = trailingBegin.firstMatch(in: before, range: NSRange(location: 0, length: beforeNS.length)) {
            let env = beforeNS.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            if !isEnvironmentClosed(env, after: NSMaxRange(selection)) {
                let item = BuiltinCommands.listEnvironments.contains(env) ? "\\item " : ""
                let first = "\n" + indent + unit + item
                textView.insertPlain(first + "\n" + indent + "\\end{\(env)}")
                textView.setSelectedRange(NSRange(location: selection.location + (first as NSString).length, length: 0))
                return true
            }
        }
        textView.insertPlain("\n" + indent)
        return true
    }

    /// True if, after `location`, there are more `\end{env}` than `\begin{env}`.
    func isEnvironmentClosed(_ env: String, after location: Int) -> Bool {
        let ns = textView.string as NSString
        guard location <= ns.length else { return false }
        let range = NSRange(location: location, length: ns.length - location)
        var depth = 0
        for m in environmentRegex.matches(in: textView.string, range: range) {
            guard ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces) == env else { continue }
            if ns.substring(with: m.range(at: 1)) == "begin" {
                depth += 1
            } else {
                if depth == 0 { return true }
                depth -= 1
            }
        }
        return false
    }

    /// The innermost `\begin{env}` before `location` that hasn't been closed.
    func openEnvironment(before location: Int) -> String? {
        let ns = textView.string as NSString
        var stack: [String] = []
        for m in environmentRegex.matches(in: textView.string, range: NSRange(location: 0, length: min(location, ns.length))) {
            let name = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            if ns.substring(with: m.range(at: 1)) == "begin" {
                stack.append(name)
            } else if let index = stack.lastIndex(of: name) {
                stack.removeSubrange(index...)
            }
        }
        return stack.last
    }

    // MARK: - Completion insertion

    func insertCompletion(_ item: CompletionItem, for request: CompletionRequest) {
        let ns = textView.string as NSString
        var range = request.range
        var text = item.insertText
        var cursor = item.cursorOffset

        func extend(while predicate: (unichar) -> Bool) -> Int {
            var end = NSMaxRange(range)
            while end < ns.length, predicate(ns.character(at: end)) { end += 1 }
            return end
        }

        switch request.context {
        case .command:
            let end = extend { CompletionProvider.isCommandCharacter($0) || $0 == 0x2A }
            range.length = end - range.location
            // Don't add "{}" if an argument already follows.
            if end < ns.length, ns.character(at: end) == 0x7B, let brace = text.firstIndex(of: "{") {
                text = String(text[..<brace])
                cursor = nil
            }
        case .argument(.beginEnvironment, _), .argument(.endEnvironment, _):
            var end = extend { $0 != 0x7D && $0 != 0x0A && $0 != 0x7B }
            if end < ns.length, ns.character(at: end) == 0x7D { end += 1 }
            range.length = end - range.location
            text = item.insertText + "}"
            cursor = nil
            if case .argument(.beginEnvironment, _) = request.context, EditorSettings.shared.autoCloseEnvironments,
               !isEnvironmentClosed(item.insertText, after: end) {
                let line = ns.lineRange(for: NSRange(location: range.location, length: 0))
                let lineText = ns.substring(with: line)
                let indent = String(lineText.prefix { $0 == " " || $0 == "\t" })
                let unit = EditorSettings.shared.indentUnit
                let name = item.insertText
                let firstItem = BuiltinCommands.listEnvironments.contains(name) ? "\\item " : ""
                let body = "\n" + indent + unit + firstItem
                cursor = (text + body).utf16.count
                text += body + "\n" + indent + "\\end{\(name)}"
            }
        case .argument:
            let end = extend { $0 != 0x2C && $0 != 0x7D && $0 != 0x0A && $0 != 0x20 }
            range.length = end - range.location
        }

        guard textView.shouldChangeText(in: range, replacementString: text) else { return }
        textView.textStorage?.replaceCharacters(in: range, with: text)
        textView.didChangeText()
        textView.setSelectedRange(NSRange(location: range.location + (cursor ?? text.utf16.count), length: 0))

        // After \ref{ or \begin{, chain straight into the argument's completions.
        if cursor != nil, case .command = request.context {
            DispatchQueue.main.async { [weak self] in self?.completion.update(manual: false) }
        }
    }

    // MARK: - Indentation

    /// Tab: indents selected lines, or inserts spaces up to the next indent stop (soft tabs).
    func handleTab() -> Bool {
        guard !textView.hasMultipleCursors else { return false }
        let selection = textView.selectedRange()
        if selection.length > 0, lineIndex.line(at: selection.location) != lineIndex.line(at: NSMaxRange(selection)) {
            shiftLines(by: 1)
            return true
        }
        let settings = EditorSettings.shared
        guard !settings.indentWithTabs else { return false }
        let line = lineIndex.range(ofLine: lineIndex.line(at: selection.location))
        let column = selection.location - line.location
        let width = max(1, settings.indentWidth)
        textView.insertPlain(String(repeating: " ", count: width - column % width))
        return true
    }

    /// Indents (`+1`) or outdents (`-1`) every line touched by the selection.
    func shiftLines(by direction: Int, lines explicitLines: ClosedRange<Int>? = nil) {
        textView.collapseToPrimaryCursor()
        let ns = textView.string as NSString
        let selection = textView.selectedRange()
        let range: ClosedRange<Int>
        if let explicitLines {
            range = explicitLines
        } else {
            let first = lineIndex.line(at: selection.location)
            var last = lineIndex.line(at: NSMaxRange(selection))
            if selection.length > 0, last > first, lineIndex.range(ofLine: last).location == NSMaxRange(selection) { last -= 1 }
            range = first...last
        }
        let unit = EditorSettings.shared.indentUnit
        let tabWidth = EditorSettings.shared.tabWidth
        let width = unit == "\t" ? tabWidth : unit.count

        var edits: [(NSRange, String)] = []
        for lineNumber in range {
            let line = lineIndex.range(ofLine: lineNumber)
            if direction > 0 {
                if line.length > 0 { edits.append((NSRange(location: line.location, length: 0), unit)) }
            } else {
                // Remove up to one indent level of leading whitespace.
                var removed = 0, columns = 0
                while removed < line.length, columns < width {
                    let c = ns.character(at: line.location + removed)
                    if c == 0x20 { columns += 1 } else if c == 0x09 { columns += tabWidth } else { break }
                    removed += 1
                }
                if removed > 0 { edits.append((NSRange(location: line.location, length: removed), "")) }
            }
        }
        guard !edits.isEmpty else { return }
        textView.applyEdits(edits)
        let start = lineIndex.range(ofLine: range.lowerBound).location
        let end = NSMaxRange(lineIndex.range(ofLine: range.upperBound))
        if explicitLines == nil, selection.length > 0 {
            textView.setSelectedRange(NSRange(location: start, length: end - start))
        }
    }

    // MARK: - Dropping files

    /// Inserts \includegraphics / \input / \addbibresource for dropped files. Files from outside the
    /// project can be copied into it first.
    func handleDrop(_ urls: [URL], at location: Int) -> Bool {
        let images: Set<String> = ["pdf", "png", "jpg", "jpeg", "eps", "svg"]
        let usable = urls.filter { images.contains($0.pathExtension.lowercased()) || ["tex", "bib"].contains($0.pathExtension.lowercased()) }
        guard !usable.isEmpty, let base = services?.completionBaseDirectory else { return false }

        var lines: [String] = []
        for url in usable {
            guard let file = projectCopy(of: url, base: base) else { continue }
            let basePath = base.canonicalPath + "/"
            var relative = file.canonicalPath.hasPrefix(basePath) ? String(file.canonicalPath.dropFirst(basePath.count)) : file.path
            switch file.pathExtension.lowercased() {
            case "tex":
                relative = String(relative.dropLast(4))
                lines.append("\\input{\(relative)}")
            case "bib":
                lines.append("\\addbibresource{\(relative)}")
            default:
                lines.append("\\includegraphics[width=\\linewidth]{\(relative)}")
            }
        }
        guard !lines.isEmpty else { return true }
        let text = lines.joined(separator: "\n")
        textView.collapseToPrimaryCursor()
        let range = NSRange(location: location, length: 0)
        if textView.shouldChangeText(in: range, replacementString: text) {
            textView.textStorage?.replaceCharacters(in: range, with: text)
            textView.didChangeText()
            textView.setSelectedRange(NSRange(location: location + (text as NSString).length, length: 0))
        }
        textView.window?.makeFirstResponder(textView)
        return true
    }

    /// The file itself if it's inside the project folder; otherwise offers to copy it into `figures/`.
    private func projectCopy(of url: URL, base: URL) -> URL? {
        let root = services?.projectRoot ?? base
        if url.canonicalPath.hasPrefix(root.canonicalPath + "/") { return url }
        let alert = NSAlert()
        alert.messageText = "Copy “\(url.lastPathComponent)” into the project?"
        alert.informativeText = "The file is outside the project folder. Copying it into “figures” keeps the project self-contained."
        alert.addButton(withTitle: "Copy into Project")
        alert.addButton(withTitle: "Use Absolute Path")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            let folder = base.appendingPathComponent(["tex", "bib"].contains(url.pathExtension.lowercased()) ? "" : "figures")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var target = folder.appendingPathComponent(url.lastPathComponent)
            var n = 2
            while FileManager.default.fileExists(atPath: target.path) {
                target = folder.appendingPathComponent(url.deletingPathExtension().lastPathComponent + "-\(n)." + url.pathExtension)
                n += 1
            }
            do {
                try FileManager.default.copyItem(at: url, to: target)
                return target
            } catch {
                NSSound.beep()
                return nil
            }
        case .alertSecondButtonReturn:
            return url
        default:
            return nil
        }
    }

    // MARK: - Comments

    /// ⌘/ — comments or uncomments the selected lines.
    func toggleComment() {
        textView.collapseToPrimaryCursor()
        let ns = textView.string as NSString
        let selection = textView.selectedRange()
        let firstLine = lineIndex.line(at: selection.location)
        var lastLine = lineIndex.line(at: NSMaxRange(selection))
        if selection.length > 0, lastLine > firstLine, lineIndex.range(ofLine: lastLine).location == NSMaxRange(selection) {
            lastLine -= 1
        }
        let lines = (firstLine...lastLine).map { lineIndex.range(ofLine: $0) }
        let contentLines = lines.filter { !ns.substring(with: $0).trimmingCharacters(in: .whitespaces).isEmpty }
        guard !contentLines.isEmpty else { return }

        func leading(_ r: NSRange) -> Int {
            var i = r.location
            while i < NSMaxRange(r), [0x20, 0x09].contains(ns.character(at: i)) { i += 1 }
            return i - r.location
        }
        let allCommented = contentLines.allSatisfy { r in
            let i = r.location + leading(r)
            return i < NSMaxRange(r) && ns.character(at: i) == 0x25
        }
        let minIndent = contentLines.map(leading).min() ?? 0

        let edits: [(NSRange, String)] = contentLines.map { r in
            if allCommented {
                let i = r.location + leading(r)
                let hasSpace = i + 1 < NSMaxRange(r) && ns.character(at: i + 1) == 0x20
                return (NSRange(location: i, length: hasSpace ? 2 : 1), "")
            }
            return (NSRange(location: r.location + minIndent, length: 0), "% ")
        }
        textView.applyEdits(edits)
        if selection.length == 0 {
            // Keep the cursor on the same character.
            var cursor = selection.location
            var shift = 0
            for (range, replacement) in edits.sorted(by: { $0.0.location < $1.0.location }) {
                let delta = (replacement as NSString).length - range.length
                if cursor >= NSMaxRange(range) { shift += delta } else if cursor > range.location { cursor = range.location }
            }
            textView.setSelectedRange(NSRange(location: max(0, cursor + shift), length: 0))
        } else {
            let start = lineIndex.range(ofLine: firstLine).location
            let end = NSMaxRange(lineIndex.range(ofLine: lastLine))
            textView.setSelectedRange(NSRange(location: start, length: end - start))
        }
    }

    // MARK: - Bracket matching

    func updateBracketMatch() {
        let selection = textView.selectedRange()
        guard selection.length == 0, !textView.hasMultipleCursors else { textView.bracketRanges = []; return }
        let ns = textView.string as NSString
        let opens: [unichar: unichar] = [0x7B: 0x7D, 0x5B: 0x5D, 0x28: 0x29]
        let closes: [unichar: unichar] = [0x7D: 0x7B, 0x5D: 0x5B, 0x29: 0x28]

        func isEscaped(_ i: Int) -> Bool {
            var count = 0
            var j = i - 1
            while j >= 0, ns.character(at: j) == 0x5C { count += 1; j -= 1 }
            return count % 2 == 1
        }

        for position in [selection.location - 1, selection.location] where position >= 0 && position < ns.length {
            let c = ns.character(at: position)
            guard !isEscaped(position) else { continue }
            if let close = opens[c] {
                var depth = 0
                var i = position
                while i < min(ns.length, position + 20_000) {
                    let d = ns.character(at: i)
                    if !isEscaped(i) {
                        if d == c { depth += 1 } else if d == close { depth -= 1 }
                        if depth == 0 {
                            textView.bracketRanges = [NSRange(location: position, length: 1), NSRange(location: i, length: 1)]
                            return
                        }
                    }
                    i += 1
                }
            } else if let open = closes[c] {
                var depth = 0
                var i = position
                while i >= max(0, position - 20_000) {
                    let d = ns.character(at: i)
                    if !isEscaped(i) {
                        if d == c { depth += 1 } else if d == open { depth -= 1 }
                        if depth == 0 {
                            textView.bracketRanges = [NSRange(location: i, length: 1), NSRange(location: position, length: 1)]
                            return
                        }
                    }
                    i -= 1
                }
            }
        }
        textView.bracketRanges = []
    }

    // MARK: - Linked \begin{…} / \end{…} names

    /// When the cursor enters an environment name, remembers where its partner's name is.
    func updateLinkedEnvironment() {
        let selection = textView.selectedRange()
        guard selection.length == 0, !textView.hasMultipleCursors else { linkedEnvironment = nil; return }
        if let linked = linkedEnvironment, selection.location >= linked.active.location,
           selection.location <= NSMaxRange(linked.active) { return }
        linkedEnvironment = nil

        let ns = textView.string as NSString
        let line = ns.lineRange(for: NSRange(location: selection.location, length: 0))
        guard let match = environmentRegex.matches(in: textView.string, range: line).first(where: {
            let name = $0.range(at: 2)
            return selection.location >= name.location && selection.location <= NSMaxRange(name)
        }) else { return }

        let isBegin = ns.substring(with: match.range(at: 1)) == "begin"
        let name = ns.substring(with: match.range(at: 2))
        let all = environmentRegex.matches(in: textView.string, range: NSRange(location: 0, length: ns.length))
        var depth = 0
        let candidates = isBegin ? all.filter { $0.range.location > match.range.location }
                                 : all.filter { $0.range.location < match.range.location }.reversed()
        for m in candidates where ns.substring(with: m.range(at: 2)) == name {
            let kind = ns.substring(with: m.range(at: 1))
            let opensDeeper = isBegin ? kind == "begin" : kind == "end"
            if opensDeeper {
                depth += 1
            } else if depth == 0 {
                linkedEnvironment = LinkedEnvironment(active: match.range(at: 2), partner: m.range(at: 2))
                return
            } else {
                depth -= 1
            }
        }
    }

    /// Called from `shouldChangeTextIn`: follows edits inside the active name and schedules the mirror edit.
    func trackLinkedEdit(affectedRange: NSRange, replacement: String?) {
        guard !isMirroring, var linked = linkedEnvironment else { return }
        linkedEditTracked = true
        guard let replacement, affectedRange.location >= linked.active.location,
              NSMaxRange(affectedRange) <= NSMaxRange(linked.active) else {
            linkedEnvironment = nil
            return
        }
        let delta = (replacement as NSString).length - affectedRange.length
        linked.active.length += delta
        if linked.partner.location > linked.active.location { linked.partner.location += delta }
        linkedEnvironment = linked
        DispatchQueue.main.async { [weak self] in self?.mirrorLinkedEnvironment() }
    }

    private func mirrorLinkedEnvironment() {
        guard var linked = linkedEnvironment, let storage = textView.textStorage else { return }
        let ns = textView.string as NSString
        guard NSMaxRange(linked.active) <= ns.length, NSMaxRange(linked.partner) <= ns.length else {
            linkedEnvironment = nil
            return
        }
        let name = ns.substring(with: linked.active)
        guard !name.contains(where: { "{}\\\n".contains($0) }) else { linkedEnvironment = nil; return }
        guard ns.substring(with: linked.partner) != name else { return }

        var selection = textView.selectedRange()
        let difference = (name as NSString).length - linked.partner.length
        isMirroring = true
        if textView.shouldChangeText(in: linked.partner, replacementString: name) {
            storage.replaceCharacters(in: linked.partner, with: name)
            textView.didChangeText()
        }
        if linked.partner.location < linked.active.location {
            linked.active.location += difference
            selection.location += difference
        }
        linked.partner.length = (name as NSString).length
        textView.setSelectedRange(selection)
        isMirroring = false
        linkedEnvironment = linked
    }
}
