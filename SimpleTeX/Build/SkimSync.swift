import AppKit

enum SyncError: LocalizedError {
    case skimNotInstalled
    case pdfMissing

    var errorDescription: String? {
        switch self {
        case .skimNotInstalled: "Skim is not installed"
        case .pdfMissing: "No PDF yet — build first"
        }
    }
}

/// Forward search (source → PDF) using Skim's `displayline` script and SyncTeX.
enum SkimSync {
    static let bundleID = "net.sourceforge.skim-app.skim"

    static func forwardSearch(pdf: URL, source: URL, line: Int) throws {
        guard let skim = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            throw SyncError.skimNotInstalled
        }
        guard FileManager.default.fileExists(atPath: pdf.path) else { throw SyncError.pdfMissing }

        let displayline = skim.appendingPathComponent("Contents/SharedSupport/displayline")
        let process = Process()
        process.executableURL = displayline
        // -r: revert (reload) the PDF if it changed, -b: highlight the line.
        process.arguments = ["-r", "-b", String(line), pdf.path, source.path]
        try process.run()
    }
}
