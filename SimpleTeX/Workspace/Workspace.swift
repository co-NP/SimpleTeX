import AppKit
import Observation
import SwiftUI

enum BottomPanelTab: String, CaseIterable, Identifiable {
    case issues, log, terminal
    var id: String { rawValue }
}

enum SidebarMode: String, CaseIterable, Identifiable {
    case files, search
    var id: String { rawValue }
}

enum QuickPickerKind: String, Identifiable {
    case files, symbols
    var id: String { rawValue }
}

enum BuildState: Equatable {
    case idle
    case running
    case succeeded(duration: TimeInterval)
    case failed(errors: Int)
    case cancelled
    case message(String)

    var isRunning: Bool { self == .running }
}

/// Per-project choices, remembered between launches.
struct ProjectSettings: Codable, Equatable {
    var mainFile: String?          // path relative to the project folder
    var buildOnSave = false
    var shellEscape = false
}

/// State for one project window: the folder, open files, build results and panels.
@Observable
final class Workspace {
    // Project
    private(set) var rootURL: URL?
    /// True when the window holds loose files instead of a project folder. `rootURL` is then the
    /// folder of the first file (for relative paths, builds and the terminal), but it isn't scanned.
    private(set) var isSingleFileMode = false
    private(set) var standaloneFiles: [URL] = []
    private(set) var fileTree: [FileNode] = []
    private(set) var mainFileURL: URL?
    private(set) var outline: [OutlineItem] = []
    private(set) var settings = ProjectSettings()
    let index = ProjectIndex()
    let search = ProjectSearch()

    // Editor
    private(set) var documents: [EditorDocument] = []
    var activeDocumentID: EditorDocument.ID?

    // Build
    var engine: TeXEngine = TeXEngine(rawValue: UserDefaults.standard.string(forKey: "defaultEngine") ?? "") ?? .pdflatex
    private(set) var buildState: BuildState = .idle
    private(set) var issues: [BuildIssue] = []
    private(set) var log = ""
    private(set) var wordCount: Int?

    // Layout
    var columnVisibility: NavigationSplitViewVisibility = .all
    var sidebarMode: SidebarMode = .files
    var isBottomPanelVisible = false
    var bottomPanelTab: BottomPanelTab = .issues
    var quickPicker: QuickPickerKind?

    @ObservationIgnored private let builder = BuildService()
    @ObservationIgnored private var buildTask: Task<Void, Never>?
    @ObservationIgnored private(set) lazy var terminal = TerminalSession()
    @ObservationIgnored private var watcher: FileWatcher?
    @ObservationIgnored private var treeReloadTask: Task<Void, Never>?
    @ObservationIgnored private var outlineTask: Task<Void, Never>?
    @ObservationIgnored private(set) weak var window: NSWindow?
    @ObservationIgnored private var closeGuard: WindowCloseGuard?

    var activeDocument: EditorDocument? {
        documents.first { $0.id == activeDocumentID }
    }

    var windowTitle: String {
        if isSingleFileMode { return activeDocument?.name ?? standaloneFiles.first?.lastPathComponent ?? "SimpleTeX" }
        return rootURL?.lastPathComponent ?? "SimpleTeX"
    }

    /// Shown under the title: the file being edited (or, for loose files, its folder).
    var windowSubtitle: String {
        guard let doc = activeDocument else { return "" }
        var parts = [isSingleFileMode ? Self.abbreviated(doc.url.deletingLastPathComponent()) : relativePath(doc.url)]
        if doc.isDirty { parts.append("Edited") }
        return parts.joined(separator: " — ")
    }

    static func abbreviated(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }

    /// Whether this window should take `url` as a tab rather than send it to another window.
    func owns(_ url: URL) -> Bool {
        if document(for: url) != nil { return true }
        guard let rootURL else { return false }
        if isSingleFileMode { return url.deletingLastPathComponent().isSameFile(as: rootURL) }
        return url.canonicalPath.hasPrefix(rootURL.canonicalPath + "/")
    }

    var hasUnsavedChanges: Bool { documents.contains(where: \.isDirty) }

    func relativePath(_ url: URL) -> String {
        guard let rootURL else { return url.lastPathComponent }
        let base = rootURL.canonicalPath + "/"
        let path = url.canonicalPath
        return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : url.lastPathComponent
    }

    /// `.tex` files that could be the main file: those with \documentclass, plus the current main file.
    var mainFileCandidates: [URL] {
        var result = projectFiles.filter { url in
            guard url.pathExtension == "tex", let text = document(for: url)?.editor.text
                    ?? (try? String(contentsOf: url, encoding: .utf8)) else { return false }
            return text.range(of: #"(?m)^[^%\n]*\\documentclass"#, options: .regularExpression) != nil
        }
        if let mainFileURL, !result.contains(where: { $0.isSameFile(as: mainFileURL) }) { result.insert(mainFileURL, at: 0) }
        return result.sorted { relativePath($0) < relativePath($1) }
    }

    /// All files in the project tree.
    var projectFiles: [URL] {
        func flatten(_ nodes: [FileNode]) -> [URL] {
            nodes.flatMap { $0.isDirectory ? flatten($0.children ?? []) : [$0.url] }
        }
        return flatten(fileTree)
    }

    // MARK: - Window

    func attach(window: NSWindow) {
        guard self.window !== window else { return }
        let isFirstWindow = self.window == nil
        self.window = window
        if isFirstWindow { WorkspaceRegistry.register(self) }
        let guardDelegate = WindowCloseGuard(original: window.delegate) { [weak self] in self?.confirmClose() ?? true }
        closeGuard = guardDelegate
        window.delegate = guardDelegate
    }

    // MARK: - Opening

    /// File ▸ Open: a project folder or individual files.
    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Open"
        panel.message = "Choose a project folder, or one or more files"
        guard panel.runModal() == .OK else { return }
        WorkspaceRegistry.open(panel.urls, from: self)
    }

    /// File ▸ New File: creates a .tex file from a small template and opens it.
    func presentNewFilePanel() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "untitled.tex"
        panel.allowedContentTypes = [.init(filenameExtension: "tex")!]
        if let rootURL { panel.directoryURL = rootURL }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let template = [
            "\\documentclass{article}", "\\usepackage{amsmath}", "", "\\begin{document}", "", "", "\\end{document}", "",
        ].joined(separator: "\n")
        do {
            try template.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            presentError("Could not create \(url.lastPathComponent)", error)
            return
        }
        WorkspaceRegistry.open(url, line: 5, from: self)
    }

    /// Creates an empty file inside the project (sidebar ▸ New File Here…).
    func createFile(in folder: URL) {
        let alert = NSAlert()
        alert.messageText = "New File in “\(folder.lastPathComponent)”"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = "untitled.tex"
        alert.accessoryView = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        var name = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !name.contains("/") else { return }
        if (name as NSString).pathExtension.isEmpty { name += ".tex" }
        let url = folder.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            presentError("Could not create \(name)", CocoaError(.fileWriteFileExists))
            return
        }
        do {
            try "".write(to: url, atomically: true, encoding: .utf8)
        } catch {
            presentError("Could not create \(name)", error)
            return
        }
        reloadFileTree()
        open(url)
    }

    /// Opens loose files in this window without treating their folder as a project.
    func openFile(_ url: URL, line: Int? = nil) {
        guard confirmClose() else { return }
        resetForNewContent()
        let folder = url.deletingLastPathComponent()
        rootURL = folder
        isSingleFileMode = true
        standaloneFiles = [url]
        settings = Self.loadSettings(for: url)
        RecentFolders.add(url)
        open(url, line: line)
        if let doc = document(for: url), url.pathExtension.lowercased() == "tex" {
            mainFileURL = MagicComments.root(in: doc.editor.text, relativeTo: url) ?? url
        }
        reloadFileTree()
        refreshOutline()
        index.scan(root: folder, openText: [:], recursive: false)
        terminal.restart(in: folder)
        updateWordCount()
        watcher = FileWatcher(folder: folder) { [weak self] paths in self?.filesChanged(paths) }
    }

    /// Turns a loose-file window into a project window for the folder (keeping open tabs).
    func promoteToProject() {
        guard isSingleFileMode, let first = standaloneFiles.first else { return }
        let target = MainFileDetector.projectFolder(containing: first)
        let openURLs = documents.map(\.url)
        let active = activeDocument?.url
        guard confirmClose() else { return }
        openFolder(target, confirm: false)
        for url in openURLs where document(for: url) == nil { open(url) }
        if let active { open(active) }
    }

    private func resetForNewContent() {
        documents.removeAll()
        activeDocumentID = nil
        issues = []
        log = ""
        buildState = .idle
        wordCount = nil
        isSingleFileMode = false
        standaloneFiles = []
        mainFileURL = nil
    }

    func openFolder(_ url: URL, confirm: Bool = true) {
        guard !confirm || confirmClose() else { return }
        resetForNewContent()

        rootURL = url
        settings = Self.loadSettings(for: url)
        RecentFolders.add(url)
        reloadFileTree()
        if let saved = settings.mainFile, FileManager.default.fileExists(atPath: url.resolving(saved).path) {
            mainFileURL = url.resolving(saved)
        } else {
            mainFileURL = MainFileDetector.detect(in: url)
        }
        if let mainFileURL { open(mainFileURL) }
        refreshOutline()
        index.scan(root: url, openText: [:])
        terminal.restart(in: url)
        updateWordCount()

        watcher = FileWatcher(folder: url) { [weak self] paths in self?.filesChanged(paths) }
    }

    func reloadFileTree() {
        guard let rootURL else { return }
        if isSingleFileMode {
            fileTree = standaloneFiles
                .filter { FileManager.default.fileExists(atPath: $0.path) }
                .map { FileNode(url: $0, isDirectory: false, children: nil) }
        } else {
            fileTree = FileNode.scan(rootURL)
        }
    }

    /// Opens `url` in a tab (or switches to it) and optionally moves the cursor to a 1-based line.
    func open(_ url: URL, line: Int? = nil) {
        guard FileTypes.isEditable(url) else {
            NSWorkspace.shared.open(url)
            return
        }
        let doc: EditorDocument
        if let existing = document(for: url) {
            doc = existing
        } else {
            do {
                doc = try EditorDocument(url: url)
            } catch {
                presentError("Could not open \(url.lastPathComponent)", error)
                return
            }
            doc.editor.services = self
            doc.editor.markers = markers(for: url)
            documents.append(doc)
            if isSingleFileMode, !standaloneFiles.contains(where: { $0.isSameFile(as: url) }) {
                standaloneFiles.append(url)
                reloadFileTree()
            }
            offerRecovery(for: doc)
        }
        activeDocumentID = doc.id
        if let line {
            // Let SwiftUI attach the editor to the window first.
            DispatchQueue.main.async { doc.editor.goTo(line: line) }
        } else {
            DispatchQueue.main.async { doc.editor.focus() }
        }
    }

    func document(for url: URL) -> EditorDocument? {
        documents.first { $0.url.isSameFile(as: url) }
    }

    func setMainFile(_ url: URL) {
        mainFileURL = url
        if let rootURL, url.canonicalPath.hasPrefix(rootURL.canonicalPath + "/") {
            settings.mainFile = String(url.canonicalPath.dropFirst(rootURL.canonicalPath.count + 1))
            saveSettings()
        }
        refreshOutline()
        updateWordCount()
    }

    // MARK: - Recovery and external changes

    private func offerRecovery(for doc: EditorDocument) {
        guard let disk = doc.readDisk(), let backup = BackupStore.recoverable(for: doc.url, diskText: disk) else { return }
        let alert = NSAlert()
        alert.messageText = "Recover unsaved changes to \(doc.name)?"
        alert.informativeText = "SimpleTeX found edits from \(backup.date.formatted(date: .abbreviated, time: .shortened)) "
            + "that were never saved, probably because the app quit unexpectedly."
        alert.addButton(withTitle: "Recover")
        alert.addButton(withTitle: "Discard")
        if alert.runModal() == .alertFirstButtonReturn {
            doc.editor.replaceAllText(with: backup.text)
        } else {
            BackupStore.remove(for: doc.url)
        }
    }

    private func filesChanged(_ paths: [String]) {
        var structureChanged = false
        for path in paths {
            let url = URL(fileURLWithPath: path)
            if FileTypes.isAuxiliary(url) || path.contains("/.") { continue }
            // Loose files: ignore everything except the folder's own files.
            if isSingleFileMode, let rootURL, !url.deletingLastPathComponent().isSameFile(as: rootURL) { continue }
            structureChanged = true
            if let doc = document(for: url) {
                doc.checkForExternalChange()
            } else {
                index.update(url, text: nil, debounce: .milliseconds(200))
            }
        }
        guard structureChanged else { return }
        treeReloadTask?.cancel()
        treeReloadTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            reloadFileTree()
            refreshOutline()
        }
    }

    // MARK: - Saving and closing

    func saveActive() {
        guard let doc = activeDocument else { return }
        save(doc)
        afterSave()
    }

    func saveAll() {
        for doc in documents where doc.isDirty { save(doc) }
        afterSave()
    }

    func afterSave() {
        refreshOutline()
        updateWordCount()
        if settings.buildOnSave && !buildState.isRunning { build() }
    }

    func save(_ doc: EditorDocument) {
        do {
            try doc.save()
            index.update(doc.url, text: doc.editor.text, debounce: .zero)
        } catch {
            presentError("Could not save \(doc.name)", error)
        }
    }

    func close(_ doc: EditorDocument) {
        if doc.isDirty {
            let alert = NSAlert()
            alert.messageText = "Save changes to \(doc.name)?"
            alert.informativeText = "Your changes will be lost if you don't save them."
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Don't Save")
            switch alert.runModal() {
            case .alertFirstButtonReturn: save(doc); if doc.isDirty { return }
            case .alertSecondButtonReturn: return
            default:
                doc.discardChanges()
                // Re-index from disk, since the buffer's edits are gone.
                index.update(doc.url, text: nil, debounce: .zero)
            }
        }
        guard let index = documents.firstIndex(where: { $0.id == doc.id }) else { return }
        documents.remove(at: index)
        if activeDocumentID == doc.id {
            activeDocumentID = documents.isEmpty ? nil : documents[min(index, documents.count - 1)].id
        }
    }

    /// Asks about unsaved files before the window closes or the app quits. Returns false to cancel.
    func confirmClose() -> Bool {
        let dirty = documents.filter(\.isDirty)
        guard !dirty.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText = dirty.count == 1
            ? "Save changes to \(dirty[0].name)?"
            : "Save changes to \(dirty.count) files in \(windowTitle)?"
        alert.informativeText = "Your changes will be lost if you don't save them."
        alert.addButton(withTitle: dirty.count == 1 ? "Save" : "Save All")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            for doc in dirty { save(doc) }
            return documents.allSatisfy { !$0.isDirty }
        case .alertSecondButtonReturn:
            return false
        default:
            for doc in dirty { doc.discardChanges() }
            return true
        }
    }

    // MARK: - Building

    /// The file to compile: `%!TEX root` in the active file, then the project's main file, then the active file.
    var effectiveMainFile: URL? {
        if let doc = activeDocument,
           let root = MagicComments.root(in: doc.editor.text, relativeTo: doc.url) {
            return root
        }
        if let mainFileURL { return mainFileURL }
        if let doc = activeDocument, doc.url.pathExtension == "tex" { return doc.url }
        return nil
    }

    var buildOnSave: Bool {
        get { settings.buildOnSave }
        set { settings.buildOnSave = newValue; saveSettings() }
    }

    var shellEscape: Bool {
        get { settings.shellEscape }
        set { settings.shellEscape = newValue; saveSettings() }
    }

    func build(clean: Bool = false) {
        guard !buildState.isRunning else { return }
        for doc in documents where doc.isDirty { save(doc) }
        guard let main = effectiveMainFile else {
            buildState = .message("No main file")
            return
        }
        let mainText = document(for: main)?.editor.text ?? (try? String(contentsOf: main, encoding: .utf8)) ?? ""
        let program = MagicComments.program(in: mainText) ?? engine
        let directory = main.deletingLastPathComponent()
        let fileName = main.lastPathComponent
        var arguments = [program.latexmkFlag, "-synctex=1", "-file-line-error", "-interaction=nonstopmode"]
        if settings.shellEscape { arguments.append("-shell-escape") }
        arguments.append(fileName)

        log = ""
        issues = []
        applyMarkers()
        buildState = .running

        buildTask = Task {
            let started = Date()
            let append: @MainActor @Sendable (String) -> Void = { self.log += $0 }
            do {
                if clean {
                    _ = try await builder.run("latexmk", ["-C", fileName], in: directory, onOutput: append)
                }
                let status = try await builder.run("latexmk", arguments, in: directory, onOutput: append)
                let logURL = main.deletingPathExtension().appendingPathExtension("log")
                let logText = (try? Data(contentsOf: logURL)).map { String(decoding: $0, as: UTF8.self) } ?? log
                issues = LogParser.parse(logText, baseDirectory: directory)
                applyMarkers()

                let errorCount = issues.filter { $0.severity == .error }.count
                if status == 0 && errorCount == 0 {
                    buildState = .succeeded(duration: Date().timeIntervalSince(started))
                    updateWordCount()
                } else {
                    buildState = .failed(errors: max(errorCount, 1))
                    showPanel(errorCount > 0 ? .issues : .log)
                }
            } catch BuildError.cancelled {
                buildState = .cancelled
            } catch {
                buildState = .message(error.localizedDescription)
                log += "\n\(error.localizedDescription)\n"
                showPanel(.log)
            }
            reloadFileTree()
        }
    }

    func stopBuild() {
        builder.stop()
    }

    func cleanAuxiliaryFiles() {
        guard !buildState.isRunning, let main = effectiveMainFile else { return }
        Task {
            do {
                _ = try await builder.run("latexmk", ["-c", main.lastPathComponent],
                                          in: main.deletingLastPathComponent()) { self.log += $0 }
                buildState = .message("Auxiliary files removed")
            } catch {
                buildState = .message(error.localizedDescription)
            }
            reloadFileTree()
        }
    }

    func updateWordCount() {
        guard let main = effectiveMainFile else { wordCount = nil; return }
        Task {
            wordCount = await WordCounter.count(main)
        }
    }

    // MARK: - Issues

    func jump(to issue: BuildIssue) {
        guard let file = issue.file else { return }
        open(file, line: issue.line)
    }

    private func markers(for url: URL) -> [Int: BuildIssue.Severity] {
        var result: [Int: BuildIssue.Severity] = [:]
        for issue in issues {
            guard let line = issue.line, let file = issue.file, file.isSameFile(as: url) else { continue }
            if let existing = result[line], existing.rank <= issue.severity.rank { continue }
            result[line] = issue.severity
        }
        return result
    }

    private func applyMarkers() {
        for doc in documents { doc.editor.markers = markers(for: doc.url) }
    }

    // MARK: - PDF sync

    func forwardSearch() {
        guard let doc = activeDocument, let main = effectiveMainFile else { return }
        let pdf = main.deletingPathExtension().appendingPathExtension("pdf")
        do {
            try SkimSync.forwardSearch(pdf: pdf, source: doc.url, line: doc.cursor.line)
        } catch {
            buildState = .message(error.localizedDescription)
        }
    }

    // MARK: - Outline

    func refreshOutline() {
        guard let main = mainFileURL ?? effectiveMainFile else {
            outline = []
            return
        }
        outline = OutlineParser.outline(startingAt: main) { [weak self] url in
            self?.document(for: url)?.editor.text ?? (try? String(contentsOf: url, encoding: .utf8))
        }
    }

    // MARK: - Panels

    func showPanel(_ tab: BottomPanelTab) {
        bottomPanelTab = tab
        isBottomPanelVisible = true
    }

    func showProjectSearch() {
        columnVisibility = .all
        sidebarMode = .search
        search.focusRequest += 1
    }

    // MARK: - Settings persistence

    private static func settingsKey(for root: URL) -> String { "project:" + root.canonicalPath }

    private static func loadSettings(for root: URL) -> ProjectSettings {
        guard let data = UserDefaults.standard.data(forKey: settingsKey(for: root)),
              let settings = try? JSONDecoder().decode(ProjectSettings.self, from: data) else { return ProjectSettings() }
        return settings
    }

    private func saveSettings() {
        guard let rootURL, let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: Self.settingsKey(for: rootURL))
    }

    private func presentError(_ title: String, _ error: Error) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}

// MARK: - EditorServices

extension Workspace: EditorServices {
    var completionBaseDirectory: URL? {
        effectiveMainFile?.deletingLastPathComponent() ?? rootURL
    }

    var projectRoot: URL? { rootURL }

    /// Vim ex commands (`:w`, `:q`, `:wq`, `:x`, `:wa`).
    func performEditorCommand(_ command: String, from editor: EditorController) {
        guard let doc = editor.document else { return }
        switch command {
        case "w": save(doc); afterSave()
        case "wa": saveAll()
        case "q": close(doc)
        case "q!": doc.discardChanges(); doc.isDirty = false; close(doc)
        case "wq", "x": save(doc); afterSave(); if !doc.isDirty { close(doc) }
        default: NSSound.beep()
        }
    }

    /// Renames a label, citation key, project macro or project environment in every project file.
    func renameSymbol(_ token: CompletionProvider.Token) {
        let kind: RenameRefactor.Kind
        let old: String
        switch token {
        case .label(let name): kind = .label; old = name
        case .citation(let name): kind = .citation; old = name
        case .command(let name):
            guard index.macros[name] != nil else {
                showMessage("Only macros defined in this project can be renamed.", detail: "\\\(name) comes from a package or LaTeX itself.")
                return
            }
            kind = .macro; old = name
        case .environment(let name):
            guard index.environments[name] != nil else {
                showMessage("Only environments defined in this project can be renamed.", detail: "“\(name)” comes from a package or LaTeX itself.")
                return
            }
            kind = .environment; old = name
        case .file:
            NSSound.beep()
            return
        }

        let display = kind == .macro ? "\\" + old : old
        let alert = NSAlert()
        alert.messageText = "Rename \(display)"
        alert.informativeText = "Every use in the project is renamed. Open files can be undone with ⌘Z."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = old
        alert.accessoryView = field
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let new = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard new != old else { return }
        guard RenameRefactor.isValid(new, for: kind) else {
            showMessage("“\(new)” isn't a valid name.", detail: kind == .macro ? "Macro names may only contain letters." : "")
            return
        }

        // Collect edits for every file.
        let candidates = Set(index.allFiles.map(\.canonicalPath)).union(documents.map(\.url.canonicalPath))
        var plan: [(url: URL, doc: EditorDocument?, edits: [(NSRange, String)])] = []
        for path in candidates.sorted() {
            let url = URL(fileURLWithPath: path)
            let isBib = url.pathExtension.lowercased() == "bib"
            if isBib && kind != .citation { continue }
            let doc = document(for: url)
            guard let text = doc?.editor.text ?? (try? String(contentsOf: url, encoding: .utf8)) else { continue }
            let edits = RenameRefactor.edits(in: text, kind: kind, old: old, new: new, isBib: isBib)
            if !edits.isEmpty { plan.append((url, doc, edits)) }
        }
        let total = plan.reduce(0) { $0 + $1.edits.count }
        guard total > 0 else { showMessage("No uses of \(display) found.", detail: ""); return }

        let closedFiles = plan.filter { $0.doc == nil }.count
        let confirm = NSAlert()
        confirm.messageText = "Rename \(display) to \(kind == .macro ? "\\" + new : new)?"
        confirm.informativeText = "\(total) occurrence\(total == 1 ? "" : "s") in \(plan.count) file\(plan.count == 1 ? "" : "s")."
            + (closedFiles > 0 ? " \(closedFiles) file\(closedFiles == 1 ? " that isn't" : "s that aren't") open will be saved directly." : "")
        confirm.addButton(withTitle: "Rename")
        confirm.addButton(withTitle: "Cancel")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }

        for entry in plan {
            if let doc = entry.doc {
                doc.editor.textView.applyEdits(entry.edits)
            } else if let text = try? String(contentsOf: entry.url, encoding: .utf8) {
                let ns = NSMutableString(string: text)
                for (range, replacement) in entry.edits.sorted(by: { $0.0.location > $1.0.location }) {
                    ns.replaceCharacters(in: range, with: replacement)
                }
                do {
                    try (ns as String).write(to: entry.url, atomically: true, encoding: .utf8)
                } catch {
                    presentError("Could not update \(entry.url.lastPathComponent)", error)
                }
            }
            index.update(entry.url, text: entry.doc?.editor.text, debounce: .zero)
        }
        refreshOutline()
    }

    private func showMessage(_ title: String, detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }

    func editorTextDidChange(_ editor: EditorController) {
        guard let doc = editor.document else { return }
        index.update(doc.url, text: editor.text)
        outlineTask?.cancel()
        outlineTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            refreshOutline()
        }
    }

    func jumpToDefinition(_ token: CompletionProvider.Token) -> Bool {
        let symbol: Symbol?
        switch token {
        case .command(let name): symbol = index.macros[name]
        case .environment(let name): symbol = index.environments[name]
        case .label(let name): symbol = index.labels[name]
        case .citation(let name): symbol = index.citations[name]
        case .file(let path, let kind):
            guard let base = completionBaseDirectory else { return false }
            var candidates = [base.resolving(path)]
            if kind == .texFile { candidates.append(base.resolving(path + ".tex")) }
            if kind == .bibFile { candidates.append(base.resolving(path + ".bib")) }
            if kind == .graphicsFile {
                candidates += ["pdf", "png", "jpg", "eps"].map { base.resolving(path + "." + $0) }
            }
            guard let file = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { return false }
            open(file)
            return true
        }
        guard let symbol else { return false }
        open(symbol.file, line: symbol.line)
        return true
    }
}

/// Word count via `texcount` (follows \input/\include), or nil if texcount isn't installed.
enum WordCounter {
    static func count(_ main: URL) async -> Int? {
        guard let texcount = TeXEnvironment.find("texcount") else { return nil }
        return await Task.detached(priority: .utility) { () -> Int? in
            let process = Process()
            process.executableURL = texcount
            process.arguments = ["-1", "-sum", "-inc", "-q", main.lastPathComponent]
            process.currentDirectoryURL = main.deletingLastPathComponent()
            process.environment = TeXEnvironment.processEnvironment
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let output = String(decoding: data, as: UTF8.self)
            let digits = output.prefix { $0.isNumber || $0 == " " }.trimmingCharacters(in: .whitespaces)
            return Int(digits)
        }.value
    }
}
