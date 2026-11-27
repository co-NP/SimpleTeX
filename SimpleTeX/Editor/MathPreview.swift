import AppKit
import CryptoKit

/// Finds the math region (inline, display or a math environment) around a location.
nonisolated enum MathFinder {
    static let environments: Set<String> = [
        "equation", "equation*", "align", "align*", "gather", "gather*", "multline", "multline*", "flalign",
        "flalign*", "alignat", "alignat*", "eqnarray", "eqnarray*", "displaymath", "math",
    ]
    private static let environmentRegex = try! NSRegularExpression(pattern: #"\\(begin|end)\s*\{([a-z]+\*?)\}"#)
    static let maximumLength = 3000

    static func region(in text: NSString, at location: Int) -> NSRange? {
        guard location >= 0, location <= text.length else { return nil }
        if let r = environment(in: text, at: location) { return r }
        if let r = delimited(in: text, at: location, open: "\\[", close: "\\]") { return r }
        if let r = delimited(in: text, at: location, open: "\\(", close: "\\)") { return r }
        return dollars(in: text, at: location)
    }

    private static func environment(in text: NSString, at location: Int) -> NSRange? {
        let start = max(0, location - maximumLength)
        let end = min(text.length, location + maximumLength)
        let window = NSRange(location: start, length: end - start)
        let matches = environmentRegex.matches(in: text as String, range: window)
        // Innermost \begin{mathenv} before the location whose \end comes after it.
        for (index, m) in matches.enumerated().reversed() where m.range.location <= location {
            let kind = text.substring(with: m.range(at: 1))
            let name = text.substring(with: m.range(at: 2))
            guard kind == "begin", environments.contains(name) else { continue }
            for later in matches[(index + 1)...] where text.substring(with: later.range(at: 2)) == name {
                if text.substring(with: later.range(at: 1)) == "end" {
                    let full = NSRange(location: m.range.location, length: NSMaxRange(later.range) - m.range.location)
                    return NSLocationInRange(location, full) || location == NSMaxRange(full) - 1 ? full : nil
                }
                break
            }
            return nil
        }
        return nil
    }

    private static func delimited(in text: NSString, at location: Int, open: String, close: String) -> NSRange? {
        let backStart = max(0, location - maximumLength)
        var search = NSRange(location: backStart, length: min(location + open.utf16.count, text.length) - backStart)
        var openRange = NSRange(location: NSNotFound, length: 0)
        while true {
            let r = text.range(of: open, options: .backwards, range: search)
            guard r.location != NSNotFound else { return nil }
            // "\\[2pt]" is a line break, not display math.
            if r.location > 0, text.character(at: r.location - 1) == 0x5C {
                search = NSRange(location: backStart, length: r.location - backStart)
                continue
            }
            openRange = r
            break
        }
        let after = NSMaxRange(openRange)
        let closeSearch = NSRange(location: after, length: min(text.length - after, maximumLength))
        let closeRange = text.range(of: close, options: [], range: closeSearch)
        guard closeRange.location != NSNotFound else { return nil }
        let full = NSRange(location: openRange.location, length: NSMaxRange(closeRange) - openRange.location)
        return location >= full.location && location <= NSMaxRange(full) ? full : nil
    }

    /// `$...$` or `$$...$$` within the current paragraph.
    private static func dollars(in text: NSString, at location: Int) -> NSRange? {
        let paragraph = text.paragraphRange(for: NSRange(location: min(location, max(0, text.length - 1)), length: 0))
        var block = paragraph
        // Extend over neighbouring non-empty lines (a paragraph in the TeX sense).
        while block.location > 0 {
            let prev = text.paragraphRange(for: NSRange(location: block.location - 1, length: 0))
            if text.substring(with: prev).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { break }
            block = NSUnionRange(prev, block)
            if block.length > maximumLength { break }
        }
        while NSMaxRange(block) < text.length {
            let next = text.paragraphRange(for: NSRange(location: NSMaxRange(block), length: 0))
            if text.substring(with: next).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { break }
            block = NSUnionRange(block, next)
            if block.length > maximumLength { break }
        }

        var i = block.location
        var open: (Int, Int)?   // location, delimiter length
        while i < NSMaxRange(block) {
            let c = text.character(at: i)
            if c == 0x5C { i += 2; continue }          // skip escaped characters like \$
            if c == 0x25 {                              // comment: skip to end of line
                while i < NSMaxRange(block), text.character(at: i) != 0x0A { i += 1 }
                continue
            }
            if c == 0x24 {
                let double = i + 1 < NSMaxRange(block) && text.character(at: i + 1) == 0x24
                let length = double ? 2 : 1
                if let (start, openLength) = open, openLength == length {
                    let full = NSRange(location: start, length: i + length - start)
                    if location >= full.location && location <= NSMaxRange(full) { return full }
                    open = nil
                } else if open == nil {
                    open = (i, length)
                }
                i += length
                continue
            }
            i += 1
        }
        return nil
    }

    /// Prepares math source for a standalone document: numbered environments become starred
    /// (no equation numbers in the preview) and labels are dropped.
    static func previewSource(_ math: String) -> String {
        var s = math.replacingOccurrences(of: #"\\label\s*\{[^}]*\}"#, with: "", options: .regularExpression)
        for env in ["equation", "align", "gather", "multline", "flalign", "alignat", "eqnarray"] {
            s = s.replacingOccurrences(of: "{\(env)}", with: "{\(env)*}")
        }
        return s
    }
}

/// Typesets math snippets with pdflatex into images, cached by content.
actor MathRenderer {
    static let shared = MathRenderer()
    private var cache: [String: NSImage] = [:]
    private var failures: Set<String> = []

    func render(math: String, preamble: String, colorHex: String) async -> NSImage? {
        let source = """
        \\documentclass[varwidth=true,border=3pt,12pt]{standalone}
        \\usepackage{amsmath,amssymb}
        \\usepackage{xcolor}
        \(preamble)
        \\begin{document}
        \\color[HTML]{\(colorHex)}
        \(MathFinder.previewSource(math))
        \\end{document}
        """
        let key = SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined()
        if let cached = cache[key] { return cached }
        if failures.contains(key) { return nil }
        guard let pdflatex = TeXEnvironment.find("pdflatex") else { return nil }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SimpleTeXMath/\(key)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let texFile = folder.appendingPathComponent("preview.tex")
        guard (try? source.write(to: texFile, atomically: true, encoding: .utf8)) != nil else { return nil }

        let process = Process()
        process.executableURL = pdflatex
        process.arguments = ["-interaction=nonstopmode", "-halt-on-error", "-no-shell-escape", "preview.tex"]
        process.currentDirectoryURL = folder
        process.environment = TeXEnvironment.processEnvironment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let finished: Bool = await withCheckedContinuation { continuation in
            process.terminationHandler = { p in continuation.resume(returning: p.terminationStatus == 0) }
            do { try process.run() } catch {
                process.terminationHandler = nil
                continuation.resume(returning: false)
            }
        }
        defer { try? FileManager.default.removeItem(at: folder) }
        guard finished, let data = try? Data(contentsOf: folder.appendingPathComponent("preview.pdf")),
              let image = NSImage(data: data) else {
            failures.insert(key)
            return nil
        }
        cache[key] = image
        return image
    }
}

/// Shows a typeset preview when the mouse rests over math.
final class MathPreviewController {
    private weak var editor: EditorController?
    private var popover: NSPopover?
    private var shownRange: NSRange?
    private var pendingRange: NSRange?
    private var task: Task<Void, Never>?

    init(editor: EditorController) {
        self.editor = editor
    }

    func mouseMoved(to point: NSPoint) {
        guard EditorSettings.shared.mathPreview, let editor, editor.isTeXFile,
              NSEvent.pressedMouseButtons == 0 else { return }
        let textView = editor.textView
        let index = textView.characterIndexForInsertion(at: point)
        guard let region = MathFinder.region(in: textView.string as NSString, at: index),
              region.length > 2, isPointInside(point, region) else {
            if shownRange != nil || pendingRange != nil { hide() }
            return
        }
        if region == shownRange || region == pendingRange { return }
        hide()
        pendingRange = region
        let math = (textView.string as NSString).substring(with: region)
        let preamble = previewPreamble()
        let appearance = textView.effectiveAppearance
        let theme = editor.theme
        let color = theme.color(theme.foreground).hexString(for: appearance)

        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            var image = await MathRenderer.shared.render(math: math, preamble: preamble, colorHex: color)
            // User macros can break the preview; try again without them.
            if image == nil, !preamble.isEmpty {
                image = await MathRenderer.shared.render(math: math, preamble: "", colorHex: color)
            }
            guard !Task.isCancelled, let self, let image, self.pendingRange == region else { return }
            self.show(image, for: region)
        }
    }

    func mouseExited() {
        hide()
    }

    func hide() {
        task?.cancel()
        task = nil
        pendingRange = nil
        shownRange = nil
        popover?.close()
        popover = nil
    }

    private func isPointInside(_ point: NSPoint, _ region: NSRange) -> Bool {
        guard let textView = editor?.textView else { return false }
        return textView.rects(for: region).contains { $0.insetBy(dx: -2, dy: -2).contains(point) }
    }

    private func show(_ image: NSImage, for region: NSRange) {
        guard let editor, let rect = editor.textView.rects(for: region).first else { return }
        let fontScale = EditorSettings.shared.fontSize / 12 * 1.25
        var size = image.size
        size.width *= fontScale
        size.height *= fontScale
        let maxWidth: CGFloat = 640
        if size.width > maxWidth {
            size.height *= maxWidth / size.width
            size.width = maxWidth
        }

        let imageView = NSImageView(frame: NSRect(origin: NSPoint(x: 10, y: 8), size: size))
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        let container = NSView(frame: NSRect(x: 0, y: 0, width: size.width + 20, height: size.height + 16))
        container.addSubview(imageView)
        let controller = NSViewController()
        controller.view = container

        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.animates = false
        popover.contentViewController = controller
        popover.contentSize = container.frame.size
        let theme = editor.theme
        if !theme.isSystem { popover.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua) }
        popover.show(relativeTo: rect, of: editor.textView, preferredEdge: .minY)
        self.popover = popover
        shownRange = region
        pendingRange = nil
    }

    /// Math-related packages the project loads, plus the user's one-line macro definitions.
    private func previewPreamble() -> String {
        guard let index = editor?.services?.index else { return "" }
        let mathPackages: Set<String> = [
            "amsfonts", "mathtools", "bm", "physics", "esint", "mathrsfs", "dsfont", "bbm", "stmaryrd",
            "upgreek", "siunitx", "amsthm", "braket", "cancel", "nicefrac", "xfrac", "tensor", "mathdots",
        ]
        let packages = Set(index.files.values.flatMap(\.packages)).intersection(mathPackages).sorted()
        var lines = packages.isEmpty ? [] : ["\\usepackage{\(packages.joined(separator: ","))}"]
        let definers = ["\\newcommand", "\\renewcommand", "\\providecommand", "\\DeclareMathOperator", "\\def"]
        for macro in index.macros.values.sorted(by: { $0.name < $1.name })
        where macro.file.pathExtension != "sty" && definers.contains(where: { macro.detail.hasPrefix($0) }) {
            // Only definitions whose braces balance on their own line.
            let opens = macro.detail.filter { $0 == "{" }.count
            let closes = macro.detail.filter { $0 == "}" }.count
            if opens == closes { lines.append(macro.detail.replacingOccurrences(of: "\\newcommand", with: "\\providecommand")) }
        }
        return lines.joined(separator: "\n")
    }
}
