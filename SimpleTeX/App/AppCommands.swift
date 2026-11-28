import SwiftUI

/// Menu bar commands. Everything routes to the workspace of the focused window.
struct AppCommands: Commands {
    @FocusedValue(\.workspace) private var workspace
    @Environment(\.openWindow) private var openWindow
    @State private var settings = EditorSettings.shared

    private var editor: EditorController? { workspace?.activeDocument?.editor }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About SimpleTeX") { AboutPanel.show() }
        }

        CommandGroup(after: .newItem) {
            Button("New File…") { workspace?.presentNewFilePanel() }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(workspace == nil)
            Button("Open…") { workspace?.presentOpenPanel() }
                .keyboardShortcut("o")
                .disabled(workspace == nil)
            Button("Open Quickly…") { workspace?.quickPicker = .files }
                .keyboardShortcut("p")
                .disabled(workspace?.rootURL == nil)
        }

        CommandGroup(replacing: .saveItem) {
            Button("Save") { workspace?.saveActive() }
                .keyboardShortcut("s")
                .disabled(workspace?.activeDocument == nil)
            Button("Save All") { workspace?.saveAll() }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(workspace?.documents.isEmpty ?? true)
            Divider()
            Button("Close Tab") {
                if let workspace, let doc = workspace.activeDocument { workspace.close(doc) }
            }
            .keyboardShortcut("w", modifiers: [.command, .shift])
            .disabled(workspace?.activeDocument == nil)
        }

        // ⌘P is Open Quickly; LaTeX is printed from the PDF viewer.
        CommandGroup(replacing: .printItem) {}

        CommandGroup(after: .textEditing) {
            Divider()
            Button("Find in Project…") { workspace?.showProjectSearch() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(workspace?.rootURL == nil)
        }

        CommandMenu("Editor") {
            Button("Show Completions") { editor?.completion.update(manual: true) }
                .keyboardShortcut(.escape, modifiers: .option)
            Button("Jump to Definition") { editor?.jumpToDefinitionAtCursor() }
                .keyboardShortcut("j", modifiers: [.command, .control])
            Button("Go to Symbol…") { workspace?.quickPicker = .symbols }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button("Go to Line…") { editor?.promptGoToLine() }
                .keyboardShortcut("l")
            Button("Rename Symbol…") { editor?.renameSymbolAtCursor() }
                .keyboardShortcut("e", modifiers: [.command, .control])
            Divider()
            Button("Toggle Comment") { editor?.toggleComment() }
                .keyboardShortcut("/")
            Button("Select Next Occurrence") { editor?.textView.selectNextOccurrence() }
                .keyboardShortcut("d")
            Button("Select All Occurrences") { editor?.textView.selectAllOccurrences() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Divider()
            Button("Indent Lines") { editor?.shiftLines(by: 1) }
                .keyboardShortcut("]")
            Button("Outdent Lines") { editor?.shiftLines(by: -1) }
                .keyboardShortcut("[")
            Divider()
            Picker("Line Wrapping", selection: $settings.wrapMode) {
                ForEach(WrapMode.allCases) { mode in
                    Text(mode == .column ? "Wrap at Column \(settings.wrapColumn)" : mode.title).tag(mode)
                }
            }
            Toggle("Show Line Numbers", isOn: $settings.showLineNumbers)
            Toggle("Vim Mode", isOn: $settings.vimMode)
                .keyboardShortcut("v", modifiers: [.command, .control])
        }

        CommandMenu("Build") {
            if workspace?.buildState.isRunning == true {
                Button("Stop Build") { workspace?.stopBuild() }
                    .keyboardShortcut(".")
            } else {
                Button("Build") { workspace?.build() }
                    .keyboardShortcut("b")
                    .disabled(workspace?.rootURL == nil)
            }
            Button("Clean Build") { workspace?.build(clean: true) }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .disabled(workspace?.rootURL == nil || workspace?.buildState.isRunning == true)
            Button("Remove Auxiliary Files") { workspace?.cleanAuxiliaryFiles() }
                .disabled(workspace?.rootURL == nil || workspace?.buildState.isRunning == true)

            Divider()

            Button("Show in PDF Viewer") { workspace?.forwardSearch() }
                .keyboardShortcut("j", modifiers: [.command, .shift])
                .disabled(workspace?.activeDocument == nil)

            Divider()

            if let workspace {
                Picker("Engine", selection: Bindable(workspace).engine) {
                    ForEach(TeXEngine.allCases) { Text($0.displayName).tag($0) }
                }
                Toggle("Build on Save", isOn: Bindable(workspace).buildOnSave)
                    .disabled(workspace.rootURL == nil)
                Toggle("Allow Shell Escape (This Project)", isOn: Bindable(workspace).shellEscape)
                    .disabled(workspace.rootURL == nil)
            }
        }

        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { openWindow(id: "shortcuts") }
                .keyboardShortcut("/", modifiers: [.command, .control])
        }

        CommandGroup(after: .toolbar) {
            Divider()
            Button("Bigger Editor Font") { settings.adjustEditorFontSize(by: 1) }
                .keyboardShortcut("+")
            Button("Smaller Editor Font") { settings.adjustEditorFontSize(by: -1) }
                .keyboardShortcut("-")
            Button("Default Editor Font Size") { settings.fontSize = 13 }
                .keyboardShortcut("0")
            Divider()
            Button("Bigger Interface Text") { settings.adjustInterfaceTextSize(by: 1) }
                .keyboardShortcut("+", modifiers: [.command, .option])
            Button("Smaller Interface Text") { settings.adjustInterfaceTextSize(by: -1) }
                .keyboardShortcut("-", modifiers: [.command, .option])
            Button("System Interface Text Size") { settings.interfaceTextSize = .system }
                .keyboardShortcut("0", modifiers: [.command, .option])
            Divider()
            Picker("Appearance", selection: $settings.appAppearance) {
                ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
            }
            Picker("Editor Theme", selection: $settings.selectedName) {
                Text("Automatic").tag(EditorSettings.automatic)
                Divider()
                ForEach(settings.themes) { Text($0.name).tag($0.name) }
            }
        }

        CommandGroup(after: .sidebar) {
            Button("Toggle Bottom Panel") { workspace?.isBottomPanelVisible.toggle() }
                .keyboardShortcut("`", modifiers: .control)
            Button("Show Issues") { workspace?.showPanel(.issues) }
                .keyboardShortcut("1", modifiers: [.command, .control])
            Button("Show Log") { workspace?.showPanel(.log) }
                .keyboardShortcut("2", modifiers: [.command, .control])
            Button("Show Terminal") { workspace?.showPanel(.terminal) }
                .keyboardShortcut("3", modifiers: [.command, .control])
            Divider()
        }
    }
}
