import SwiftUI

/// Project files and the document outline.
struct SidebarView: View {
    @Environment(Workspace.self) private var workspace
    @State private var selection: SidebarItem?
    @AppStorage("sidebar.filesExpanded") private var filesExpanded = true
    @AppStorage("sidebar.outlineExpanded") private var outlineExpanded = true

    enum SidebarItem: Hashable {
        case file(URL)
        case outline(OutlineItem.ID)
    }

    var body: some View {
        @Bindable var workspace = workspace
        VStack(spacing: 0) {
            Picker("Sidebar", selection: $workspace.sidebarMode) {
                Image(systemName: "folder").help("Project").tag(SidebarMode.files)
                Image(systemName: "magnifyingglass").help("Find in Project (⇧⌘F)").tag(SidebarMode.search)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            switch workspace.sidebarMode {
            case .files: fileList
            case .search: ProjectSearchView()
            }
        }
        .interfaceFont()
    }

    private var fileList: some View {
        List(selection: $selection) {
            Section(isExpanded: $filesExpanded) {
                if workspace.isSingleFileMode {
                    Button {
                        workspace.promoteToProject()
                    } label: {
                        Label("Open Folder as Project", systemImage: "folder.badge.plus")
                    }
                    .buttonStyle(.borderless)
                    .help("Show and index the whole folder: file tree, project search, cross-file references")
                }
                OutlineGroup(workspace.fileTree, children: \.children) { node in
                    FileRow(node: node)
                        .tag(node.isDirectory ? nil : SidebarItem.file(node.url))
                }
            } header: {
                Text(workspace.isSingleFileMode ? "Open Files" : "Project")
            }

            Section("Outline", isExpanded: $outlineExpanded) {
                if workspace.outline.isEmpty {
                    Text("No sections").foregroundStyle(.tertiary)
                }
                ForEach(workspace.outline) { item in
                    Text(item.title.isEmpty ? "Untitled" : item.title)
                        .lineLimit(1)
                        .padding(.leading, CGFloat(max(0, item.level - minimumLevel)) * 12)
                        .help("\(item.file.lastPathComponent):\(item.line)")
                        .tag(SidebarItem.outline(item.id))
                }
            }
        }
        .listStyle(.sidebar)
        .onChange(of: selection) { _, item in
            switch item {
            case .file(let url):
                workspace.open(url)
            case .outline(let id):
                if let entry = workspace.outline.first(where: { $0.id == id }) {
                    workspace.open(entry.file, line: entry.line)
                }
                // Clear so clicking the same section again jumps again.
                DispatchQueue.main.async { selection = nil }
            case nil:
                break
            }
        }
        .onChange(of: workspace.activeDocumentID) { _, _ in
            if let url = workspace.activeDocument?.url { selection = .file(url) }
        }
    }

    private var minimumLevel: Int {
        workspace.outline.map(\.level).min() ?? 0
    }
}

private struct FileRow: View {
    @Environment(Workspace.self) private var workspace
    let node: FileNode

    var body: some View {
        Label {
            HStack(spacing: 4) {
                Text(node.name)
                if isMain {
                    Text("main").font(.caption2).foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: icon)
        }
        .contextMenu {
            if node.url.pathExtension == "tex" {
                Button("Set as Main File") { workspace.setMainFile(node.url) }
            }
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
            if !workspace.isSingleFileMode {
                Button("New File Here…") {
                    workspace.createFile(in: node.isDirectory ? node.url : node.url.deletingLastPathComponent())
                }
            }
            Divider()
            Button("Refresh") { workspace.reloadFileTree() }
        }
    }

    private var isMain: Bool {
        workspace.mainFileURL.map { $0.isSameFile(as: node.url) } ?? false
    }

    private var icon: String {
        if node.isDirectory { return "folder" }
        switch node.url.pathExtension.lowercased() {
        case "tex", "ltx": return "doc.text"
        case "bib": return "books.vertical"
        case "sty", "cls": return "gearshape"
        case "pdf": return "doc.richtext"
        case "png", "jpg", "jpeg", "eps", "svg": return "photo"
        default: return "doc"
        }
    }
}
