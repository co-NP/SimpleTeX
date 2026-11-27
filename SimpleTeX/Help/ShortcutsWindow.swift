import SwiftUI

/// Help ▸ Keyboard Shortcuts: a searchable cheat sheet with standard and Vim tabs.
struct ShortcutsWindow: View {
    enum Tab: String, CaseIterable, Identifiable {
        case standard = "Standard", vim = "Vim"
        var id: String { rawValue }
    }

    @State private var tab: Tab = EditorSettings.shared.vimMode ? .vim : .standard
    @State private var query = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Keys", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                TextField("Search shortcuts", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
                Spacer()
                Button {
                    printCheatSheet()
                } label: {
                    Label("Print", systemImage: "printer")
                }
                .help("Print both cheat sheets")
            }
            .padding(12)
            Divider()
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: 18, alignment: .top)],
                          alignment: .leading, spacing: 18) {
                    ForEach(filteredSections) { section in
                        SectionCard(section: section)
                    }
                }
                .padding(16)
                if filteredSections.isEmpty {
                    ContentUnavailableView.search(text: query).padding(.top, 40)
                }
            }
        }
        .frame(minWidth: 720, minHeight: 520)
        .interfaceFont()
    }

    private var filteredSections: [ShortcutCatalog.Section] {
        let sections = tab == .standard ? ShortcutCatalog.standard : ShortcutCatalog.vim
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return sections }
        return sections.compactMap { section in
            let entries = section.entries.filter {
                $0.keys.lowercased().contains(q) || $0.action.lowercased().contains(q) || section.title.lowercased().contains(q)
            }
            return entries.isEmpty ? nil : ShortcutCatalog.Section(title: section.title, entries: entries)
        }
    }

    private func printCheatSheet() {
        let text = NSMutableAttributedString()
        let title: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 16)]
        let heading: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 11)]
        let keys: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 9.5, weight: .medium)]
        let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9.5)]
        for (name, sections) in [("SimpleTeX — Keyboard Shortcuts", ShortcutCatalog.standard),
                                 ("SimpleTeX — Vim Mode", ShortcutCatalog.vim)] {
            text.append(NSAttributedString(string: name + "\n\n", attributes: title))
            for section in sections {
                text.append(NSAttributedString(string: section.title + "\n", attributes: heading))
                for entry in section.entries {
                    text.append(NSAttributedString(string: entry.keys.padding(toLength: 30, withPad: " ", startingAt: 0), attributes: keys))
                    text.append(NSAttributedString(string: entry.action + "\n", attributes: body))
                }
                text.append(NSAttributedString(string: "\n", attributes: body))
            }
            text.append(NSAttributedString(string: "\u{0C}"))   // page break
        }
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 700))
        view.textStorage?.setAttributedString(text)
        let info = NSPrintInfo.shared
        info.topMargin = 36; info.bottomMargin = 36; info.leftMargin = 40; info.rightMargin = 40
        NSPrintOperation(view: view, printInfo: info).run()
    }
}

private struct SectionCard: View {
    let section: ShortcutCatalog.Section

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(section.title)
                .font(.ui(13, weight: .semibold))
                .padding(.bottom, 2)
            ForEach(section.entries) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    KeyCaps(keys: entry.keys)
                        .frame(width: 150, alignment: .trailing)
                    Text(entry.action)
                        .font(.ui(12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Renders "⌘D / ⇧⌘L" as small key caps, leaving descriptive words as plain text.
private struct KeyCaps: View {
    let keys: String

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(keys.components(separatedBy: " / ").enumerated()), id: \.offset) { index, part in
                if index > 0 { Text("/").font(.ui(11)).foregroundStyle(.tertiary) }
                if isShortcut(part) {
                    Text(part)
                        .font(.ui(11.5, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.background, in: RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.separator))
                } else {
                    Text(part).font(.ui(11.5, weight: .medium)).multilineTextAlignment(.trailing)
                }
            }
        }
    }

    /// Short strings or those with modifier symbols are key caps; phrases like "Hover over math" aren't.
    private func isShortcut(_ s: String) -> Bool {
        s.count <= 12 || s.contains(where: { "⌘⌥⇧⌃⎋".contains($0) }) && s.split(separator: " ").count <= 3
    }
}
