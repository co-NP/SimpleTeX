import AppKit

/// Gutter with line numbers and build issue markers. Works with both TextKit 2 and TextKit 1,
/// in case AppKit falls back to TextKit 1 for the text view.
final class LineNumberRuler: NSRulerView {
    weak var controller: EditorController?

    init(scrollView: NSScrollView) {
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = scrollView.documentView
        ruleThickness = 40
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    private var digitCount = 0

    func updateThickness(force: Bool = false) {
        guard let controller else { return }
        let digits = max(3, String(controller.lineIndex.lineCount).count)
        guard force || digits != digitCount else { return }
        digitCount = digits
        let font = numberFont
        let width = ("8" as NSString).size(withAttributes: [.font: font]).width * CGFloat(digits)
        ruleThickness = ceil(width + 22)
    }

    private var numberFont: NSFont {
        let size = max(9, (controller?.textView.font?.pointSize ?? 13) - 2)
        return NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let controller, let textView = clientView as? NSTextView else { return }
        let theme = controller.theme
        theme.color(theme.gutterBackground).setFill()
        bounds.fill()

        let visible = textView.visibleRect
        let currentLine = controller.currentLine
        let attributes: [NSAttributedString.Key: Any] = [.font: numberFont,
                                                         .foregroundColor: theme.color(theme.gutterForeground)]
        let currentAttributes: [NSAttributedString.Key: Any] = [.font: numberFont,
                                                                .foregroundColor: theme.color(theme.foreground)]

        func draw(line: Int, y: CGFloat, height: CGFloat) {
            let label = String(line + 1) as NSString
            let attrs = line == currentLine ? currentAttributes : attributes
            let size = label.size(withAttributes: attrs)
            let origin = convert(NSPoint(x: 0, y: y), from: textView)
            let labelY = origin.y + (height - size.height) / 2
            label.draw(at: NSPoint(x: ruleThickness - size.width - 8, y: labelY), withAttributes: attrs)

            if let severity = controller.markers[line + 1] {
                let color: NSColor = switch severity {
                case .error: theme.color(theme.error)
                case .warning: theme.color(theme.warning)
                case .badBox: theme.color(theme.gutterForeground)
                }
                color.setFill()
                let d: CGFloat = 7
                NSBezierPath(ovalIn: NSRect(x: 4, y: origin.y + (height - d) / 2, width: d, height: d)).fill()
            }
        }

        if let layoutManager = textView.textLayoutManager,
           let contentStorage = layoutManager.textContentManager as? NSTextContentStorage {
            drawTextKit2(layoutManager, contentStorage, textView, visible, draw)
        } else if let layoutManager = textView.layoutManager, let container = textView.textContainer {
            drawTextKit1(layoutManager, container, textView, visible, controller.lineIndex, draw)
        }
    }

    private func drawTextKit2(_ layoutManager: NSTextLayoutManager, _ storage: NSTextContentStorage,
                              _ textView: NSTextView, _ visible: NSRect,
                              _ draw: (Int, CGFloat, CGFloat) -> Void) {
        guard let controller else { return }
        let origin = textView.textContainerOrigin
        let start = layoutManager.textLayoutFragment(for: CGPoint(x: 0, y: visible.minY - origin.y))?
            .rangeInElement.location ?? layoutManager.documentRange.location

        // One layout fragment per paragraph, i.e. per logical line.
        layoutManager.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            let frame = fragment.layoutFragmentFrame
            if frame.minY + origin.y > visible.maxY { return false }
            let offset = storage.offset(from: storage.documentRange.location, to: fragment.rangeInElement.location)
            let line = controller.lineIndex.line(at: offset)
            let lineHeight = fragment.textLineFragments.first?.typographicBounds.height ?? frame.height
            draw(line, frame.minY + origin.y, lineHeight)
            return true
        }
    }

    private func drawTextKit1(_ layoutManager: NSLayoutManager, _ container: NSTextContainer,
                              _ textView: NSTextView, _ visible: NSRect, _ index: LineIndex,
                              _ draw: (Int, CGFloat, CGFloat) -> Void) {
        let origin = textView.textContainerOrigin
        var rect = visible
        rect.origin.y -= origin.y
        let glyphs = layoutManager.glyphRange(forBoundingRect: rect, in: container)
        let chars = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)

        var line = index.line(at: chars.location)
        while line < index.lineCount {
            let start = index.range(ofLine: line).location
            if start > NSMaxRange(chars) { break }
            if start >= index.length && index.length > 0 {
                let extra = layoutManager.extraLineFragmentRect
                draw(line, extra.minY + origin.y, extra.height)
                break
            }
            let glyph = layoutManager.glyphIndexForCharacter(at: start)
            let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            draw(line, fragment.minY + origin.y, fragment.height)
            line += 1
        }
    }
}
