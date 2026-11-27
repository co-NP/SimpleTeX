import SwiftUI

/// Issues, raw log and terminal, below the editor.
struct BottomPanel: View {
    @Environment(Workspace.self) private var workspace
    @AppStorage("showWarnings") private var showWarnings = true
    @AppStorage("showBadBoxes") private var showBadBoxes = false

    var body: some View {
        @Bindable var workspace = workspace
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("Panel", selection: $workspace.bottomPanelTab) {
                    Text(issuesTitle).tag(BottomPanelTab.issues)
                    Text("Log").tag(BottomPanelTab.log)
                    Text("Terminal").tag(BottomPanelTab.terminal)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()

                if workspace.bottomPanelTab == .issues {
                    Toggle("Warnings", isOn: $showWarnings)
                    Toggle("Bad Boxes", isOn: $showBadBoxes)
                }
                Spacer()
                Button {
                    workspace.isBottomPanelVisible = false
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help("Hide Panel (⌃`)")
            }
            .toggleStyle(.checkbox)
            .controlSize(.small)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)

            Divider()

            switch workspace.bottomPanelTab {
            case .issues: IssuesList(issues: filteredIssues)
            case .log: LogView(text: workspace.log)
            case .terminal: TerminalPanel(session: workspace.terminal)
            }
        }
        .background(.background)
        .interfaceFont(12)
    }

    private var issuesTitle: String {
        let count = filteredIssues.count
        return count == 0 ? "Issues" : "Issues (\(count))"
    }

    private var filteredIssues: [BuildIssue] {
        workspace.issues.filter { issue in
            switch issue.severity {
            case .error: true
            case .warning: showWarnings
            case .badBox: showBadBoxes
            }
        }
    }
}

struct IssuesList: View {
    @Environment(Workspace.self) private var workspace
    let issues: [BuildIssue]
    @State private var selection: BuildIssue.ID?

    var body: some View {
        if issues.isEmpty {
            ContentUnavailableView("No Issues", systemImage: "checkmark.circle")
        } else {
            List(issues, selection: $selection) { issue in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    icon(for: issue.severity)
                    Text(location(of: issue))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Text(issue.message)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
                .font(.ui(12))
            }
            .listStyle(.plain)
            .onChange(of: selection) { _, id in
                guard let id, let issue = issues.first(where: { $0.id == id }) else { return }
                workspace.jump(to: issue)
                selection = nil
            }
        }
    }

    private func location(of issue: BuildIssue) -> String {
        guard let file = issue.file else { return "" }
        return issue.line.map { "\(file.lastPathComponent):\($0)" } ?? file.lastPathComponent
    }

    @ViewBuilder
    private func icon(for severity: BuildIssue.Severity) -> some View {
        switch severity {
        case .error: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
        case .badBox: Image(systemName: "rectangle.dashed").foregroundStyle(.secondary)
        }
    }
}

/// Read-only, selectable raw compiler output that follows the end of the log.
struct LogView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        let textView = scrollView.documentView as! NSTextView
        textView.isEditable = false
        textView.isRichText = false
        textView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.textContainerInset = NSSize(width: 6, height: 6)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        let font = NSFont.monospacedSystemFont(ofSize: 11 * EditorSettings.shared.interfaceTextSize.scale, weight: .regular)
        if textView.font != font { textView.font = font }
        guard textView.string != text else { return }
        textView.string = text
        textView.scrollToEndOfDocument(nil)
    }
}
