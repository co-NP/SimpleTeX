import SwiftUI

/// Sidebar | (tabs + editor / bottom panel) | status bar.
struct MainView: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        @Bindable var workspace = workspace
        NavigationSplitView(columnVisibility: $workspace.columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 180, ideal: 230, max: 420)
        } detail: {
            VStack(spacing: 0) {
                VSplitView {
                    EditorArea()
                        .frame(minHeight: 160)
                    if workspace.isBottomPanelVisible {
                        BottomPanel()
                            .frame(minHeight: 110, idealHeight: 220)
                    }
                }
                Divider()
                StatusBar()
            }
        }
        .toolbar { MainToolbar() }
        .navigationSubtitle(workspace.windowSubtitle)
        .sheet(item: $workspace.quickPicker) { kind in QuickPicker(kind: kind) }
        .onChange(of: workspace.hasUnsavedChanges) { _, dirty in workspace.window?.isDocumentEdited = dirty }
    }
}

struct MainToolbar: ToolbarContent {
    @Environment(Workspace.self) private var workspace

    var body: some ToolbarContent {
        @Bindable var workspace = workspace

        ToolbarItemGroup(placement: .navigation) {
            if workspace.buildState.isRunning {
                Button { workspace.stopBuild() } label: { Label("Stop", systemImage: "stop.fill") }
                    .help("Stop Build (⌘.)")
            } else {
                Menu {
                    Picker("Engine", selection: $workspace.engine) {
                        ForEach(TeXEngine.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Toggle("Build on Save", isOn: $workspace.buildOnSave)
                    Toggle("Allow Shell Escape", isOn: $workspace.shellEscape)
                } label: {
                    Label("Build", systemImage: "play.fill")
                } primaryAction: {
                    workspace.build()
                }
                .help("Build with \(workspace.engine.displayName) (⌘B). Click and hold for options.")
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button("Clean Build") { workspace.build(clean: true) }
                Button("Remove Auxiliary Files") { workspace.cleanAuxiliaryFiles() }
            } label: {
                Label("Clean", systemImage: "arrow.counterclockwise")
            } primaryAction: {
                workspace.build(clean: true)
            }
            .help("Clean Build (⇧⌘B)")
            .disabled(workspace.buildState.isRunning)

            Button { workspace.forwardSearch() } label: {
                Label("Show in PDF", systemImage: "doc.viewfinder")
            }
            .help("Show the cursor position in Skim (⇧⌘J)")
            .disabled(workspace.activeDocument == nil)

            Button { workspace.isBottomPanelVisible.toggle() } label: {
                Label("Panel", systemImage: "rectangle.bottomthird.inset.filled")
            }
            .help("Toggle Bottom Panel (⌃`)")
        }
    }
}

/// Tabs plus the active document's editor.
struct EditorArea: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        VStack(spacing: 0) {
            if !workspace.documents.isEmpty {
                TabBar()
                Divider()
            }
            if let doc = workspace.activeDocument {
                if let change = doc.externalChange {
                    ExternalChangeBanner(document: doc, change: change)
                    Divider()
                }
                if doc.editor.find.isVisible {
                    FindBar(model: doc.editor.find)
                    Divider()
                }
                EditorHost(controller: doc.editor)
                    .id(doc.id)
            } else {
                ContentUnavailableView("No File Open", systemImage: "doc.text",
                                       description: Text("Choose a file in the sidebar."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// Tab strip drawn in the editor theme's colors, so it reads as part of the editor rather than the title bar.
struct TabBar: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.colorScheme) private var colorScheme   // re-render when light/dark changes

    var body: some View {
        let theme = EditorSettings.shared.current
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(workspace.documents) { doc in
                    TabItem(document: doc, isActive: doc.id == workspace.activeDocumentID, theme: theme)
                    Rectangle()
                        .fill(Color(nsColor: theme.color(theme.gutterForeground)).opacity(0.25))
                        .frame(width: 1)
                }
            }
        }
        .frame(height: 30)
        // A shade off the editor background, so the active tab (editor background) stands out.
        .background {
            ZStack {
                Color(nsColor: theme.color(theme.background))
                Color(nsColor: theme.color(theme.currentLine))
                Color.black.opacity(theme.isDark ? 0.12 : 0.03)
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color(nsColor: theme.color(theme.gutterForeground)).opacity(0.25)).frame(height: 1)
        }
        .clipped()
    }
}

private struct TabItem: View {
    @Environment(Workspace.self) private var workspace
    let document: EditorDocument
    let isActive: Bool
    let theme: Theme
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 6) {
            Text(document.name)
                .font(.ui(12))
                .foregroundStyle(Color(nsColor: theme.color(isActive ? theme.foreground : theme.gutterForeground)))
            ZStack {
                if isHovering || !document.isDirty {
                    Button { workspace.close(document) } label: {
                        Image(systemName: "xmark").font(.ui(9, weight: .bold))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color(nsColor: theme.color(theme.gutterForeground)))
                    .opacity(isHovering || isActive ? 1 : 0)
                } else {
                    Circle().frame(width: 7, height: 7)
                        .foregroundStyle(Color(nsColor: theme.color(theme.gutterForeground)))
                }
            }
            .frame(width: 14)
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
        // The active tab takes the editor background and opens into the text below it.
        .background(isActive ? Color(nsColor: theme.color(theme.background)) : .clear)
        .overlay(alignment: .bottom) {
            if isActive { Rectangle().fill(Color(nsColor: theme.color(theme.background))).frame(height: 1) }
        }
        .contentShape(Rectangle())
        .onTapGesture { workspace.activeDocumentID = document.id; document.editor.focus() }
        .onHover { isHovering = $0 }
        .help(document.url.path)
    }
}

/// Shown when the open file changed on disk while it has unsaved edits, or was deleted.
private struct ExternalChangeBanner: View {
    let document: EditorDocument
    let change: EditorDocument.ExternalChange

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            switch change {
            case .modified:
                Text("“\(document.name)” changed on disk, and you have unsaved edits.")
                Spacer()
                Button("Reload from Disk") { document.reloadFromDisk() }
                Button("Keep My Version") { document.keepLocalVersion() }
            case .deleted:
                Text("“\(document.name)” was deleted or moved. Saving will recreate it.")
                Spacer()
                Button("OK") { document.keepLocalVersion() }
            }
        }
        .controlSize(.small)
        .font(.ui(12))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.12))
    }
}

struct StatusBar: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        HStack(spacing: 14) {
            if let doc = workspace.activeDocument {
                if doc.editor.vim.isEnabled {
                    Text(doc.editor.vim.mode.rawValue)
                        .font(.ui(10, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(vimColor(doc.editor.vim.mode).opacity(0.18), in: RoundedRectangle(cornerRadius: 3))
                        .foregroundStyle(vimColor(doc.editor.vim.mode))
                    if !doc.editor.vim.pending.isEmpty {
                        Text(doc.editor.vim.pending).font(.ui(11, design: .monospaced))
                    }
                }
                Text("Ln \(doc.cursor.line), Col \(doc.cursor.column)").monospacedDigit()
            }
            Spacer()
            mainFileMenu
            buildStatus
                .onTapGesture { workspace.showPanel(workspace.issues.isEmpty ? .log : .issues) }
            if let words = workspace.wordCount {
                Text("\(words.formatted()) words")
                    .help("Word count for the whole document (texcount)")
            }
            Text(workspace.engine.displayName)
            Menu {
                ForEach(NSSpellChecker.shared.availableLanguages, id: \.self) { code in
                    Button(Locale.current.localizedString(forIdentifier: code) ?? code) {
                        NSSpellChecker.shared.automaticallyIdentifiesLanguages = false
                        NSSpellChecker.shared.setLanguage(code)
                        language = code
                    }
                }
            } label: {
                Text(spellingLanguage)
            }
            .statusBarMenu()
            .help("Spelling language")
            Text("UTF-8")
        }
        .font(.ui(11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(.bar)
    }

    @ViewBuilder
    private var buildStatus: some View {
        switch workspace.buildState {
        case .idle:
            EmptyView()
        case .running:
            HStack(spacing: 4) { ProgressView().controlSize(.mini); Text("Building…") }
        case .succeeded(let duration):
            Label(String(format: "Built in %.1fs", duration), systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed(let errors):
            Label("\(errors) error\(errors == 1 ? "" : "s")", systemImage: "xmark.octagon.fill")
                .foregroundStyle(.red)
        case .cancelled:
            Text("Build stopped")
        case .message(let text):
            Text(text)
        }
    }

    @State private var language = NSSpellChecker.shared.language()

    private func vimColor(_ mode: VimController.Mode) -> Color {
        switch mode {
        case .normal: .blue
        case .insert: .green
        case .visual, .visualLine: .orange
        }
    }

    /// The file that gets compiled; click to choose another.
    private var mainFileMenu: some View {
        Menu {
            ForEach(workspace.mainFileCandidates, id: \.self) { url in
                Button {
                    workspace.setMainFile(url)
                } label: {
                    if let main = workspace.mainFileURL, main.isSameFile(as: url) {
                        Label(workspace.relativePath(url), systemImage: "checkmark")
                    } else {
                        Text(workspace.relativePath(url))
                    }
                }
            }
        } label: {
            Label(workspace.effectiveMainFile.map { workspace.relativePath($0) } ?? "No main file",
                  systemImage: "doc.text")
                .labelStyle(.titleAndIcon)
        }
        .statusBarMenu()
        .help("Main file — the document that gets compiled")
    }

    private var spellingLanguage: String {
        let code = language
        return Locale.current.localizedString(forIdentifier: code) ?? code
    }
}

private extension View {
    /// A menu that looks like the rest of the status bar text: a plain label in the status bar's
    /// font (the borderless style draws through AppKit and ignores SwiftUI fonts).
    func statusBarMenu() -> some View {
        self
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .font(.ui(11))
            .foregroundStyle(.secondary)
            .fixedSize()
    }
}
