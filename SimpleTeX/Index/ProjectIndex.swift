import Foundation
import Observation

/// Everything the editor knows about the project's symbols: user macros, environments, labels,
/// bibliography keys, and the commands provided by the loaded class and packages.
///
/// Posts `ProjectIndex.didChange` whenever the combined view changes, so editors can re-check
/// commands and references.
@Observable
final class ProjectIndex {
    static let didChange = Notification.Name("ProjectIndexDidChange")
    nonisolated private static let indexedExtensions: Set<String> = ["tex", "ltx", "sty", "cls", "bib"]

    private(set) var root: URL?
    private(set) var files: [String: FileSymbols] = [:]          // keyed by canonical path
    private(set) var fileURLs: [String: URL] = [:]
    private(set) var packageDefinitions = PackageDefinitions()

    /// True once the project files and packages have been scanned; until then nothing is flagged.
    private(set) var isReady = false

    // Combined view
    private(set) var macros: [String: Symbol] = [:]
    private(set) var environments: [String: Symbol] = [:]
    private(set) var labels: [String: Symbol] = [:]
    private(set) var labelCounts: [String: Int] = [:]
    private(set) var citations: [String: Symbol] = [:]
    private(set) var knownCommands: Set<String> = []
    private(set) var knownEnvironments: Set<String> = []

    @ObservationIgnored private var scanGeneration = 0
    @ObservationIgnored private var lastPackageKey = ""
    @ObservationIgnored private var pendingUpdates: [String: Task<Void, Never>] = [:]

    var ignoredCommands: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "ignoredCommands") ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: "ignoredCommands") }
    }

    var allFiles: [URL] { Array(fileURLs.values) }

    // MARK: - Scanning

    /// Scans every source file under `root`. `openText` supplies unsaved buffer contents.
    /// `recursive: false` indexes only the folder's own files (used for loose files, so opening
    /// ~/Downloads/paper.tex doesn't scan all of Downloads).
    func scan(root: URL, openText: [URL: String], recursive: Bool = true) {
        self.root = root
        scanGeneration += 1
        let generation = scanGeneration
        isReady = false
        let buffers = Dictionary(openText.map { ($0.key.canonicalPath, $0.value) }, uniquingKeysWith: { a, _ in a })

        Task {
            let parsed = await Task.detached(priority: .utility) {
                Self.parseTree(at: root, buffers: buffers, recursive: recursive)
            }.value
            guard generation == scanGeneration else { return }
            files = parsed.symbols
            fileURLs = parsed.urls
            await rescanPackagesIfNeeded(force: true)
            guard generation == scanGeneration else { return }
            isReady = true
            recombine()
        }
    }

    /// Re-parses one file after an edit or save (debounced per file).
    func update(_ url: URL, text: String?, debounce: Duration = .milliseconds(400)) {
        guard Self.indexedExtensions.contains(url.pathExtension.lowercased()),
              let root, url.canonicalPath.hasPrefix(root.canonicalPath + "/") || files[url.canonicalPath] != nil
        else { return }
        let key = url.canonicalPath
        pendingUpdates[key]?.cancel()
        pendingUpdates[key] = Task {
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled else { return }
            let content = text ?? (try? String(contentsOf: url, encoding: .utf8))
            guard let content else {
                files[key] = nil
                fileURLs[key] = nil
                recombine()
                return
            }
            let symbols = Self.parse(content, url: url)
            guard files[key] != symbols else { return }
            files[key] = symbols
            fileURLs[key] = url
            await rescanPackagesIfNeeded(force: false)
            recombine()
        }
    }

    func ignore(command: String) {
        ignoredCommands.insert(command)
        recombine(force: true)
    }

    // MARK: - Combining

    private func rescanPackagesIfNeeded(force: Bool) async {
        let all = files.values
        let documentClass = all.compactMap(\.documentClass).sorted().first
        let packages = Set(all.flatMap(\.packages)).sorted()
        let key = (documentClass ?? "") + "|" + packages.joined(separator: ",")
        guard force || key != lastPackageKey else { return }
        lastPackageKey = key
        packageDefinitions = await PackageScanner.shared.definitions(documentClass: documentClass, packages: packages)
    }

    private func recombine(force: Bool = false) {
        var macros: [String: Symbol] = [:]
        var environments: [String: Symbol] = [:]
        var labels: [String: Symbol] = [:]
        var labelCounts: [String: Int] = [:]
        var citations: [String: Symbol] = [:]

        // Deterministic order: .tex before .sty, then by path.
        for key in files.keys.sorted() {
            guard let symbols = files[key] else { continue }
            for m in symbols.macros where macros[m.name] == nil { macros[m.name] = m }
            for e in symbols.environments where environments[e.name] == nil { environments[e.name] = e }
            for l in symbols.labels {
                labelCounts[l.name, default: 0] += 1
                if labels[l.name] == nil { labels[l.name] = l }
            }
            for c in symbols.citations where citations[c.name] == nil { citations[c.name] = c }
        }

        var known = BuiltinCommands.primitives
        known.formUnion(packageDefinitions.commands)
        known.formUnion(macros.keys)
        known.formUnion(BuiltinCommands.completions.map { $0.name.trimmingCharacters(in: CharacterSet(charactersIn: "*")) })
        known.formUnion(ignoredCommands)
        // \newenvironment{foo} also defines \foo and \endfoo.
        for env in environments.keys where !env.contains("*") { known.formUnion([env, "end" + env]) }

        var knownEnvironments = Set(BuiltinCommands.environments)
        knownEnvironments.formUnion(packageDefinitions.environments)
        knownEnvironments.formUnion(environments.keys)

        let changed = force || macros != self.macros || environments != self.environments
            || labelCounts != self.labelCounts || citations.keys != self.citations.keys
            || known != knownCommands || labels != self.labels
        guard changed else { return }

        self.macros = macros
        self.environments = environments
        self.labels = labels
        self.labelCounts = labelCounts
        self.citations = citations
        self.knownCommands = known
        self.knownEnvironments = knownEnvironments
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    // MARK: - Parsing (background)

    nonisolated private static func parse(_ text: String, url: URL) -> FileSymbols {
        url.pathExtension.lowercased() == "bib" ? SymbolParser.parseBib(text, file: url) : SymbolParser.parseTeX(text, file: url)
    }

    nonisolated private static func parseTree(at root: URL, buffers: [String: String], recursive: Bool)
        -> (symbols: [String: FileSymbols], urls: [String: URL]) {
        var symbols: [String: FileSymbols] = [:]
        var urls: [String: URL] = [:]
        var files: [URL] = []
        if recursive {
            let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                            options: [.skipsHiddenFiles, .skipsPackageDescendants])
            while let url = enumerator?.nextObject() as? URL {
                if indexedExtensions.contains(url.pathExtension.lowercased()) { files.append(url) }
                if files.count >= 3000 { break }
            }
        } else {
            files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                                  options: [.skipsHiddenFiles])) ?? []
        }
        var count = 0
        for url in files where count < 3000 {
            guard indexedExtensions.contains(url.pathExtension.lowercased()) else { continue }
            count += 1
            let key = url.canonicalPath
            guard let text = buffers[key] ?? (try? String(contentsOf: url, encoding: .utf8))
                ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else { continue }
            symbols[key] = parse(text, url: url)
            urls[key] = url
        }
        return (symbols, urls)
    }
}
