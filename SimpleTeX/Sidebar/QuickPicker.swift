import SwiftUI

/// ⌘P (files) and ⇧⌘O (sections, labels, macros) with fuzzy filtering.
struct QuickPicker: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    let kind: QuickPickerKind

    @State private var query = ""
    @State private var selected = 0
    @FocusState private var focused: Bool

    struct Entry: Identifiable {
        let id = UUID()
        let icon: String
        let title: String
        let subtitle: String
        let file: URL
        let line: Int?
    }

    var body: some View {
        let results = filtered
        VStack(spacing: 0) {
            TextField(kind == .files ? "Open file…" : "Go to section, label or macro…", text: $query)
                .textFieldStyle(.plain)
                .font(.ui(16))
                .padding(12)
                .focused($focused)
                .onSubmit { choose(results) }
                .onKeyPress(.downArrow) { selected = min(selected + 1, max(results.count - 1, 0)); return .handled }
                .onKeyPress(.upArrow) { selected = max(selected - 1, 0); return .handled }
                .onChange(of: query) { selected = 0 }
            Divider()
            ScrollViewReader { proxy in
                List(Array(results.enumerated()), id: \.element.id) { index, entry in
                    HStack(spacing: 8) {
                        Image(systemName: entry.icon).frame(width: 16).foregroundStyle(.secondary)
                        Text(entry.title).lineLimit(1)
                        Spacer()
                        Text(entry.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                    .padding(.vertical, 2)
                    .listRowBackground(index == selected ? Color.accentColor.opacity(0.2) : Color.clear)
                    .contentShape(Rectangle())
                    .onTapGesture { selected = index; choose(results) }
                    .id(index)
                }
                .listStyle(.plain)
                .onChange(of: selected) { _, index in proxy.scrollTo(index) }
            }
        }
        .frame(width: 560, height: 380)
        .onAppear { focused = true }
        .onExitCommand { dismiss() }
    }

    private func choose(_ results: [Entry]) {
        guard results.indices.contains(selected) else { return }
        let entry = results[selected]
        dismiss()
        workspace.open(entry.file, line: entry.line)
    }

    private var entries: [Entry] {
        let root = workspace.rootURL.map { $0.canonicalPath + "/" } ?? ""
        func relative(_ url: URL) -> String {
            let path = url.canonicalPath
            return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : url.lastPathComponent
        }
        switch kind {
        case .files:
            return workspace.projectFiles.map {
                Entry(icon: "doc", title: $0.lastPathComponent, subtitle: relative($0.deletingLastPathComponent()),
                      file: $0, line: nil)
            }
        case .symbols:
            var result = workspace.outline.map {
                Entry(icon: "list.bullet.indent", title: $0.title, subtitle: "\($0.file.lastPathComponent):\($0.line)",
                      file: $0.file, line: $0.line)
            }
            result += workspace.index.labels.values.sorted { $0.name < $1.name }.map {
                Entry(icon: "tag", title: $0.name, subtitle: "\($0.file.lastPathComponent):\($0.line)", file: $0.file, line: $0.line)
            }
            result += workspace.index.macros.values.sorted { $0.name < $1.name }.map {
                Entry(icon: "function", title: "\\" + $0.name, subtitle: "\($0.file.lastPathComponent):\($0.line)",
                      file: $0.file, line: $0.line)
            }
            return result
        }
    }

    private var filtered: [Entry] {
        guard !query.isEmpty else { return Array(entries.prefix(200)) }
        return entries
            .compactMap { entry in Self.fuzzyScore(query, entry.title).map { (entry, $0) } }
            .sorted { $0.1 > $1.1 }
            .prefix(200)
            .map(\.0)
    }

    /// Subsequence match; consecutive and word-start matches score higher. Nil if not a match.
    nonisolated static func fuzzyScore(_ query: String, _ candidate: String) -> Int? {
        let q = Array(query.lowercased())
        let c = Array(candidate.lowercased())
        var score = 0
        var qi = 0
        var previous = -2
        for (ci, char) in c.enumerated() where qi < q.count && char == q[qi] {
            score += 1
            if ci == previous + 1 { score += 3 }
            if ci == 0 || !c[ci - 1].isLetter { score += 2 }
            previous = ci
            qi += 1
        }
        guard qi == q.count else { return nil }
        return score * 100 - c.count
    }
}
