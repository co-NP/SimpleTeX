import SwiftUI

struct SettingsView: View {
    var body: some View {
        // Each tab has a fixed size, so changing a font size never resizes the window;
        // content that doesn't fit scrolls.
        TabView {
            AppearanceSettings()
                .frame(width: 540, height: 640)
                .tabItem { Label("Appearance", systemImage: "paintpalette") }
            EditorLayoutSettings()
                .frame(width: 540, height: 470)
                .tabItem { Label("Editor", systemImage: "text.alignleft") }
            TypingSettings()
                .frame(width: 540, height: 430)
                .tabItem { Label("Typing", systemImage: "keyboard") }
            BuildSettings()
                .frame(width: 540, height: 300)
                .tabItem { Label("Build & Sync", systemImage: "hammer") }
        }
    }
}

// MARK: - Appearance

private struct AppearanceSettings: View {
    @State private var settings = EditorSettings.shared

    var body: some View {
        Form {
            Section {
                Picker("Theme", selection: $settings.selectedName) {
                    Text("Automatic (light/dark with the system)").tag(EditorSettings.automatic)
                    Divider()
                    ForEach(settings.themes) { Text($0.name).tag($0.name) }
                }
                if settings.selectedName == EditorSettings.automatic {
                    Picker("Light appearance", selection: $settings.lightTheme) {
                        ForEach(settings.lightThemes) { Text($0.name).tag($0.name) }
                    }
                    Picker("Dark appearance", selection: $settings.darkTheme) {
                        ForEach(settings.darkThemes) { Text($0.name).tag($0.name) }
                    }
                }
                ThemePreview(theme: settings.current, font: settings.font)
                    .id("\(settings.current.name)-\(settings.fontFamily)-\(settings.fontSize)")
                HStack {
                    Button("Open Themes Folder") { NSWorkspace.shared.open(EditorSettings.themesFolder) }
                    Button("Reload Themes") { settings.reload() }
                    Spacer()
                }
            } footer: {
                Text("“System” themes use macOS colors and follow your accent color and light/dark mode. "
                     + "Add your own by copying Example.json.sample in the themes folder.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Font") {
                Picker("Family", selection: $settings.fontFamily) {
                    Text("SF Mono (System)").tag(EditorSettings.systemFont)
                    Divider()
                    ForEach(EditorSettings.monospacedFamilies, id: \.self) { family in
                        Text(family).font(.custom(family, size: 13)).tag(family)
                    }
                }
                Stepper(value: $settings.fontSize, in: 9...32, step: 1) {
                    LabeledContent("Size", value: "\(Int(settings.fontSize)) pt")
                }
                LabeledContent("Line spacing") {
                    HStack(spacing: 6) {
                        Button {
                            settings.lineSpacing = max(1.0, ((settings.lineSpacing - 0.05) * 100).rounded() / 100)
                        } label: {
                            Image(systemName: "minus")
                        }
                        .buttonStyle(.borderless)
                        .disabled(settings.lineSpacing <= 1.0)
                        .help("Tighter")
                        Slider(value: $settings.lineSpacing, in: 1.0...2.0, step: 0.05)
                        Button {
                            settings.lineSpacing = min(2.0, ((settings.lineSpacing + 0.05) * 100).rounded() / 100)
                        } label: {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(.borderless)
                        .disabled(settings.lineSpacing >= 2.0)
                        .help("Looser")
                        Text(String(format: "%.2f×", settings.lineSpacing)).monospacedDigit().frame(width: 48, alignment: .trailing)
                    }
                }
            }

            Section {
                Picker("Interface text size", selection: $settings.interfaceTextSize) {
                    ForEach(InterfaceTextSize.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("Sidebar, panels, status bar and popups. ⌥⌘+ / ⌥⌘- also change it; “System Default” follows macOS.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// A few lines of LaTeX in the selected theme.
private struct ThemePreview: View {
    let theme: Theme
    let font: NSFont

    var body: some View {
        let sample = """
        \\section{Results}\\label{sec:results}
        % Main estimate
        For all $x \\in \\mathbb{R}$ we have
        \\begin{equation}
          \\int_0^\\infty e^{-x^2}\\,dx = \\frac{\\sqrt{\\pi}}{2}
        \\end{equation}
        """
        ScrollView([.vertical, .horizontal]) {
            Text(AttributedString(highlighted(sample)))
                .lineSpacing(2)
                .fixedSize()
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 150)
        .background(Color(nsColor: theme.color(theme.background)), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
    }

    private func highlighted(_ text: String) -> NSAttributedString {
        let storage = NSTextStorage(string: text)
        var highlighter = LaTeXHighlighter(theme: theme, font: font)
        highlighter.checksFile = false
        highlighter.highlightAll(storage)
        return storage
    }
}

// MARK: - Editor layout

private struct EditorLayoutSettings: View {
    @State private var settings = EditorSettings.shared

    var body: some View {
        Form {
            Section("Wrapping") {
                Picker("Lines", selection: $settings.wrapMode) {
                    ForEach(WrapMode.allCases) { Text($0.title).tag($0) }
                }
                Stepper(value: $settings.wrapColumn, in: 40...240, step: 10) {
                    LabeledContent("Column", value: "\(settings.wrapColumn)")
                }
                .disabled(settings.wrapMode == .window && !settings.showPageGuide)
                Toggle("Show page guide at column", isOn: $settings.showPageGuide)
                    .disabled(settings.wrapMode == .window)
            }
            Section("Display") {
                Toggle("Line numbers", isOn: $settings.showLineNumbers)
                Toggle("Highlight current line", isOn: $settings.highlightCurrentLine)
            }
            Section("Indentation") {
                Picker("Indent using", selection: $settings.indentWithTabs) {
                    Text("Spaces").tag(false)
                    Text("Tabs").tag(true)
                }
                .pickerStyle(.segmented)
                Stepper(value: $settings.indentWidth, in: 1...8) {
                    LabeledContent("Indent width", value: "\(settings.indentWidth) spaces")
                }
                .disabled(settings.indentWithTabs)
                Stepper(value: $settings.tabWidth, in: 1...8) {
                    LabeledContent("Tab width", value: "\(settings.tabWidth) spaces")
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Typing

private struct TypingSettings: View {
    @State private var settings = EditorSettings.shared
    @State private var ignored = Array(Set(UserDefaults.standard.stringArray(forKey: "ignoredCommands") ?? [])).sorted()

    var body: some View {
        Form {
            Section("Assistance") {
                Toggle("Show completions while typing", isOn: $settings.autoComplete)
                Toggle("Close brackets automatically", isOn: $settings.autoPairBrackets)
                Toggle("Add \\end{…} after \\begin{…}", isOn: $settings.autoCloseEnvironments)
                Toggle("Preview math on hover", isOn: $settings.mathPreview)
            }
            Section("Checking") {
                Toggle("Check spelling", isOn: $settings.spellCheck)
                Toggle("Flag unknown commands and undefined references", isOn: $settings.checkCommands)
                if !ignored.isEmpty {
                    LabeledContent("Ignored commands") {
                        Text(ignored.map { "\\" + $0 }.joined(separator: " "))
                            .font(.system(size: 11, design: .monospaced))
                            .lineLimit(3)
                            .textSelection(.enabled)
                    }
                    Button("Clear Ignored Commands") {
                        UserDefaults.standard.removeObject(forKey: "ignoredCommands")
                        ignored = []
                    }
                }
            }
            Section {
                Toggle("Vim key bindings", isOn: $settings.vimMode)
            } footer: {
                Text("Normal, insert and visual modes with counts, operators (d c y > <), motions, text objects "
                     + "(including i$ for inline math), / n N *, and :w :q :wq. ⌃⌘V toggles it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Build & Sync

private struct BuildSettings: View {
    @AppStorage("defaultEngine") private var defaultEngine = TeXEngine.pdflatex.rawValue
    @State private var skimSetting = InverseSearch.currentSkimSetting

    var body: some View {
        Form {
            Section("Build") {
                Picker("Default engine", selection: $defaultEngine) {
                    ForEach(TeXEngine.allCases) { Text($0.displayName).tag($0.rawValue) }
                }
                LabeledContent("TeX installation",
                               value: TeXEnvironment.find("latexmk")?.deletingLastPathComponent().path ?? "Not found")
            }
            Section("Skim") {
                LabeledContent("Inverse search (⇧⌘-click in Skim)") {
                    Text(skimSetting == "SimpleTeX" ? "SimpleTeX" : skimSetting).foregroundStyle(.secondary)
                }
                Button("Use SimpleTeX for Skim Inverse Search…") { configureSkim() }
                    .disabled(skimSetting == "SimpleTeX")
            }
        }
        .formStyle(.grouped)
    }

    private func configureSkim() {
        let alert = NSAlert()
        alert.messageText = "Change Skim’s PDF-TeX Sync setting?"
        alert.informativeText = "Skim currently opens source files with “\(skimSetting)”. "
            + "This switches it to SimpleTeX. You can change it back in Skim ▸ Settings ▸ Sync."
        alert.addButton(withTitle: "Change")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        InverseSearch.configureSkim()
        skimSetting = InverseSearch.currentSkimSetting
    }
}
