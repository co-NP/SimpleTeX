import Foundation
import Observation
import SwiftUI

nonisolated struct SearchResult: Identifiable, Hashable, Sendable {
    let id = UUID()
    let file: URL
    let line: Int            // 1-based
    let preview: String
    let matchRange: Range<Int>   // character offsets within preview, for bolding
}

/// Find in project: plain, whole-word or regex search across all source files.
@Observable
final class ProjectSearch {
    var query = ""
    var isRegex = false
    var isCaseSensitive = false
    var isWholeWord = false
    var focusRequest = 0

    private(set) var results: [SearchResult] = []
    private(set) var isSearching = false
    private(set) var error: String?
    private(set) var truncated = false

    @ObservationIgnored private var task: Task<Void, Never>?
    nonisolated static let limit = 2000

    var groupedResults: [(file: URL, results: [SearchResult])] {
        var order: [URL] = []
        var groups: [URL: [SearchResult]] = [:]
        for r in results {
            if groups[r.file] == nil { order.append(r.file) }
            groups[r.file, default: []].append(r)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    func run(in workspace: Workspace) {
        task?.cancel()
        error = nil
        guard !query.isEmpty else {
            results = []
            return
        }
        var pattern = isRegex ? query : NSRegularExpression.escapedPattern(for: query)
        if isWholeWord { pattern = #"(?<![\p{L}\p{N}_@])(?:"# + pattern + #")(?![\p{L}\p{N}_@])"# }
        guard let regex = try? NSRegularExpression(pattern: pattern, options: isCaseSensitive ? [] : [.caseInsensitive]) else {
            error = "Invalid regular expression"
            results = []
            return
        }
        // Unsaved buffers take precedence over disk.
        let sources: [(URL, String?)] = workspace.projectFiles
            .filter { FileTypes.isEditable($0) }
            .map { ($0, workspace.document(for: $0)?.editor.text) }

        isSearching = true
        task = Task {
            let (found, truncated) = await Task.detached(priority: .userInitiated) {
                Self.search(regex, in: sources)
            }.value
            guard !Task.isCancelled else { return }
            results = found
            self.truncated = truncated
            isSearching = false
        }
    }

    nonisolated private static func search(_ regex: NSRegularExpression, in sources: [(URL, String?)])
        -> ([SearchResult], Bool) {
        var results: [SearchResult] = []
        for (url, buffer) in sources {
            guard let text = buffer ?? (try? String(contentsOf: url, encoding: .utf8)) else { continue }
            var lineNumber = 0
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                lineNumber += 1
                let s = String(line)
                let ns = s as NSString
                guard let m = regex.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)),
                      let range = Range(m.range, in: s) else { continue }
                // Trim long lines around the match.
                let lower = s.distance(from: s.startIndex, to: range.lowerBound)
                let upper = s.distance(from: s.startIndex, to: range.upperBound)
                let start = max(0, lower - 40)
                let previewStart = s.index(s.startIndex, offsetBy: start)
                let previewEnd = s.index(s.startIndex, offsetBy: min(s.count, upper + 80))
                let raw = String(s[previewStart..<previewEnd])
                let leadingTrim = raw.prefix { $0 == " " || $0 == "\t" }.count
                let preview = String(raw.dropFirst(leadingTrim))
                let matchStart = max(0, lower - start - leadingTrim)
                results.append(SearchResult(file: url, line: lineNumber, preview: preview,
                                            matchRange: matchStart..<min(preview.count, matchStart + (upper - lower))))
                if results.count >= limit { return (results, true) }
            }
        }
        return (results, false)
    }
}

struct ProjectSearchView: View {
    @Environment(Workspace.self) private var workspace
    @FocusState private var fieldFocused: Bool

    var body: some View {
        @Bindable var search = workspace.search
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                TextField("Search project", text: $search.query)
                    .textFieldStyle(.roundedBorder)
                    .focused($fieldFocused)
                    .onSubmit { search.run(in: workspace) }
                HStack(spacing: 4) {
                    OptionToggle(label: ".*", help: "Regular expression", isOn: $search.isRegex)
                    OptionToggle(label: "Aa", help: "Match case", isOn: $search.isCaseSensitive)
                    OptionToggle(label: "W", help: "Whole word", isOn: $search.isWholeWord)
                    Spacer()
                    if search.isSearching { ProgressView().controlSize(.small) }
                    Text(summary).font(.caption).foregroundStyle(.secondary)
                }
                if let error = search.error {
                    Text(error).font(.caption).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(10)
            .onChange(of: search.isRegex) { search.run(in: workspace) }
            .onChange(of: search.isCaseSensitive) { search.run(in: workspace) }
            .onChange(of: search.isWholeWord) { search.run(in: workspace) }

            Divider()

            List {
                ForEach(search.groupedResults, id: \.file) { group in
                    Section {
                        ForEach(group.results) { result in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("\(result.line)")
                                    .font(.ui(10).monospacedDigit())
                                    .foregroundStyle(.tertiary)
                                    .frame(minWidth: 24, alignment: .trailing)
                                highlighted(result)
                                    .font(.ui(11, design: .monospaced))
                                    .lineLimit(1)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { workspace.open(result.file, line: result.line) }
                        }
                    } header: {
                        Text(relativePath(group.file)).lineLimit(1).truncationMode(.head)
                    }
                }
            }
            .listStyle(.sidebar)
        }
        .onAppear { fieldFocused = true }
        .onChange(of: search.focusRequest) { fieldFocused = true }
    }

    private var summary: String {
        let search = workspace.search
        guard !search.query.isEmpty, !search.isSearching else { return "" }
        let files = Set(search.results.map(\.file)).count
        let more = search.truncated ? "+" : ""
        return "\(search.results.count)\(more) in \(files) file\(files == 1 ? "" : "s")"
    }

    private func highlighted(_ result: SearchResult) -> Text {
        var text = AttributedString(result.preview)
        let count = result.preview.count
        let r = result.matchRange.clamped(to: 0..<count)
        let start = text.index(text.startIndex, offsetByCharacters: r.lowerBound)
        let end = text.index(text.startIndex, offsetByCharacters: r.upperBound)
        text[start..<end].inlinePresentationIntent = .stronglyEmphasized
        text[start..<end].foregroundColor = .accentColor
        return Text(text)
    }

    private func relativePath(_ url: URL) -> String {
        guard let root = workspace.rootURL else { return url.lastPathComponent }
        let base = root.canonicalPath + "/"
        let path = url.canonicalPath
        return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : url.lastPathComponent
    }
}

/// Small toggle button used for search options (.*, Aa, W).
struct OptionToggle: View {
    let label: String
    let help: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            Text(label)
                .font(.ui(11, weight: .semibold, design: .monospaced))
                .frame(minWidth: 22, minHeight: 18)
                .background(isOn ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(isOn ? Color.accentColor : .secondary)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
