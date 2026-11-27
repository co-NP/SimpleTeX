import AppKit
import Observation
import SwiftUI

@Observable
final class CompletionModel {
    var items: [CompletionItem] = []
    var selected = 0
}

/// Shows completions in a small floating panel under the cursor. Keys are routed here
/// from the text view while the panel is visible.
final class CompletionController {
    private weak var editor: EditorController?
    private let model = CompletionModel()
    private var panel: CompletionPanel?
    private var request: CompletionRequest?

    var isVisible: Bool { panel?.isVisible ?? false }

    init(editor: EditorController) {
        self.editor = editor
    }

    /// Recomputes completions at the cursor. Automatic updates only open the panel when there's
    /// something worth showing; `manual` (⌥⎋) always tries.
    func update(manual: Bool) {
        guard let editor, !editor.textView.hasMultipleCursors else {
            hide()
            return
        }
        let textView = editor.textView
        guard textView.window != nil else {
            hide()
            return
        }
        let selection = textView.selectedRange()
        guard selection.length == 0,
              let request = CompletionProvider.request(in: textView.string as NSString, at: selection.location) else {
            hide()
            return
        }
        if !manual && !EditorSettings.shared.autoComplete {
            hide()
            return
        }
        if !manual && !isVisible {
            // Commands need at least one letter; arguments open right after "{" or ",".
            if case .command = request.context, request.prefix.isEmpty { return }
            if case .argument(.other, _) = request.context { return }
        }
        let items = CompletionProvider.items(for: request, symbols: editor.completionSymbols(for: request))
        if items.isEmpty || (!manual && items.count == 1 && items[0].insertText == textView.string(in: request.range)) {
            hide()
            return
        }
        let previous = model.items.indices.contains(model.selected) ? model.items[model.selected].id : nil
        model.items = items
        model.selected = items.firstIndex { $0.id == previous } ?? 0
        self.request = request
        show(at: request.range.location, in: textView)
    }

    /// Returns true if the key was consumed.
    func handle(_ selector: Selector) -> Bool {
        guard isVisible else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            model.selected = min(model.selected + 1, model.items.count - 1)
        case #selector(NSResponder.moveUp(_:)):
            model.selected = max(model.selected - 1, 0)
        case #selector(NSResponder.pageDown(_:)), #selector(NSResponder.scrollPageDown(_:)):
            model.selected = min(model.selected + 8, model.items.count - 1)
        case #selector(NSResponder.pageUp(_:)), #selector(NSResponder.scrollPageUp(_:)):
            model.selected = max(model.selected - 8, 0)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            accept(model.selected)
        case #selector(NSResponder.cancelOperation(_:)):
            hide()
        default:
            hide()
            return false
        }
        return true
    }

    func accept(_ index: Int) {
        guard let editor, let request, model.items.indices.contains(index) else { return }
        let item = model.items[index]
        hide()
        editor.insertCompletion(item, for: request)
    }

    func hide() {
        panel?.orderOut(nil)
        request = nil
    }

    // MARK: - Panel

    private func show(at location: Int, in textView: NSTextView) {
        let panel = self.panel ?? makePanel()
        self.panel = panel

        let rowHeight: CGFloat = 22
        let height = CGFloat(min(model.items.count, 10)) * rowHeight + 8
        let width: CGFloat = 440
        let caret = textView.firstRect(forCharacterRange: NSRange(location: location, length: 0), actualRange: nil)
        var origin = NSPoint(x: caret.minX - 30, y: caret.minY - height - 4)
        if let screen = textView.window?.screen?.visibleFrame, origin.y < screen.minY {
            origin.y = caret.maxY + 4
        }
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)

        if !panel.isVisible, let window = textView.window {
            window.addChildWindow(panel, ordered: .above)
            panel.orderFront(nil)
        }
    }

    private func makePanel() -> CompletionPanel {
        let panel = CompletionPanel()
        let list = CompletionList(model: model) { [weak self] index in self?.accept(index) }
        panel.contentView = NSHostingView(rootView: list)
        return panel
    }
}

final class CompletionPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        hasShadow = true
        backgroundColor = .clear
        isOpaque = false
        hidesOnDeactivate = true
        becomesKeyOnlyIfNeeded = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct CompletionList: View {
    let model: CompletionModel
    let onAccept: (Int) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        row(item, selected: index == model.selected)
                            .id(index)
                            .contentShape(Rectangle())
                            .onTapGesture { onAccept(index) }
                    }
                }
                .padding(4)
            }
            .onChange(of: model.selected) { _, index in proxy.scrollTo(index) }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
    }

    private func row(_ item: CompletionItem, selected: Bool) -> some View {
        HStack(spacing: 8) {
            Text(badge(item.kind))
                .font(.ui(9, weight: .bold))
                .frame(width: 16, height: 16)
                .background(color(item.kind).opacity(0.85), in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(.white)
            Text(item.label)
                .font(.ui(12, design: .monospaced))
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(item.detail)
                .font(.ui(11))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
        }
        .foregroundStyle(selected ? .white : .primary)
        .padding(.horizontal, 6)
        .frame(height: 22)
        .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 4))
    }

    private func badge(_ kind: CompletionItem.Kind) -> String {
        switch kind {
        case .command: "\\"
        case .environment: "E"
        case .label: "L"
        case .citation: "B"
        case .file: "F"
        }
    }

    private func color(_ kind: CompletionItem.Kind) -> Color {
        switch kind {
        case .command: .purple
        case .environment: .blue
        case .label: .green
        case .citation: .orange
        case .file: .gray
        }
    }
}

extension NSTextView {
    func string(in range: NSRange) -> String {
        let ns = string as NSString
        guard NSMaxRange(range) <= ns.length else { return "" }
        return ns.substring(with: range)
    }
}
