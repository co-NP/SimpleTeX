import AppKit
import Testing
@testable import SimpleTeX

/// Opening individual files without a project folder.
@MainActor
@Suite(.serialized)
struct SingleFileTests {
    /// A folder with a loose paper and an unrelated subproject that must not be scanned.
    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("single-\(UUID().uuidString)")
        let sub = folder.appendingPathComponent("other-project")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try "\\documentclass{article}\n\\newcommand{\\R}{\\mathbb{R}}\n\\begin{document}\n\\section{One}\\label{sec:one}\n\\end{document}\n"
            .write(to: folder.appendingPathComponent("paper.tex"), atomically: true, encoding: .utf8)
        try "\\documentclass{book}\n\\label{deep}\n".write(to: sub.appendingPathComponent("book.tex"), atomically: true, encoding: .utf8)
        try "@book{knuth, title={TeX}}\n".write(to: folder.appendingPathComponent("refs.bib"), atomically: true, encoding: .utf8)
        return folder
    }

    @Test func opensOneFileWithoutScanningTheFolder() async throws {
        let folder = try makeFolder()
        let paper = folder.appendingPathComponent("paper.tex")
        let ws = Workspace()
        ws.openFile(paper)

        #expect(ws.isSingleFileMode)
        #expect(ws.fileTree.map(\.name) == ["paper.tex"])
        #expect(ws.activeDocument?.url.isSameFile(as: paper) == true)
        #expect(ws.effectiveMainFile?.isSameFile(as: paper) == true)
        #expect(ws.windowTitle == "paper.tex")
        #expect(ws.outline.map(\.title) == ["One"])

        // The index covers the folder's own files (macros, the .bib next to it) but not subfolders.
        for _ in 0..<50 where !ws.index.isReady { try await Task.sleep(for: .milliseconds(100)) }
        #expect(ws.index.macros["R"] != nil)
        #expect(ws.index.citations["knuth"] != nil)
        #expect(ws.index.labels["deep"] == nil)
    }

    @Test func ownershipAndExtraTabs() throws {
        let folder = try makeFolder()
        let ws = Workspace()
        ws.openFile(folder.appendingPathComponent("paper.tex"))
        #expect(ws.owns(folder.appendingPathComponent("refs.bib")))
        #expect(!ws.owns(folder.appendingPathComponent("other-project/book.tex")))

        ws.open(folder.appendingPathComponent("refs.bib"))
        #expect(ws.documents.count == 2)
        #expect(Set(ws.fileTree.map(\.name)) == ["paper.tex", "refs.bib"])
    }

    @Test func routingUsesTheEmptyWindow() throws {
        let folder = try makeFolder()
        let empty = Workspace()
        WorkspaceRegistry.register(empty)
        WorkspaceRegistry.open(folder.appendingPathComponent("paper.tex"), from: empty)
        #expect(empty.isSingleFileMode)
        #expect(empty.activeDocument?.name == "paper.tex")

        // A second file from the same folder joins that window as a tab.
        WorkspaceRegistry.open(folder.appendingPathComponent("refs.bib"))
        #expect(empty.documents.map(\.name) == ["paper.tex", "refs.bib"])
    }

    @Test func promoteToProjectKeepsTabs() throws {
        let folder = try makeFolder()
        let ws = Workspace()
        ws.openFile(folder.appendingPathComponent("paper.tex"))
        ws.open(folder.appendingPathComponent("refs.bib"))
        ws.promoteToProject()
        #expect(!ws.isSingleFileMode)
        #expect(ws.rootURL?.isSameFile(as: folder) == true)
        #expect(ws.fileTree.contains { $0.name == "other-project" })
        #expect(Set(ws.documents.map(\.name)) == ["paper.tex", "refs.bib"])
    }
}
