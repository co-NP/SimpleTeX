import Foundation

nonisolated enum TeXEngine: String, CaseIterable, Identifiable, Sendable {
    case pdflatex, xelatex, lualatex

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pdflatex: "pdfLaTeX"
        case .xelatex: "XeLaTeX"
        case .lualatex: "LuaLaTeX"
        }
    }

    var latexmkFlag: String {
        switch self {
        case .pdflatex: "-pdf"
        case .xelatex: "-pdfxe"
        case .lualatex: "-pdflua"
        }
    }
}

/// Finds the TeX installation. Apps launched from the Dock don't inherit the shell's PATH,
/// so the usual MacTeX and Homebrew locations are searched explicitly.
nonisolated enum TeXEnvironment {
    static let searchPaths = [
        "/Library/TeX/texbin",   // MacTeX
        "/opt/homebrew/bin",     // Homebrew (Apple silicon)
        "/usr/local/bin",        // Homebrew (Intel)
        "/usr/texbin",
    ]

    static func find(_ tool: String) -> URL? {
        let fm = FileManager.default
        let pathDirs = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for dir in searchPaths + pathDirs {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent(tool)
            if fm.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    static var isInstalled: Bool { find("latexmk") != nil }

    /// Environment for TeX processes.
    static var processEnvironment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let existing = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = (searchPaths + [existing]).joined(separator: ":")
        // Stop TeX from wrapping log lines at 79 characters, which breaks error parsing.
        env["max_print_line"] = "10000"
        env["error_line"] = "254"
        env["half_error_line"] = "238"
        return env
    }
}
