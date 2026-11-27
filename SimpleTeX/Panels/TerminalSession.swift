import AppKit
import SwiftTerm
import SwiftUI

/// A login shell running in the project folder. The view lives as long as the window,
/// so switching panel tabs doesn't kill the shell.
final class TerminalSession: NSObject, LocalProcessTerminalViewDelegate {
    let view: LocalProcessTerminalView
    private var directory: URL?
    private var isRunning = false

    override init() {
        view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 600, height: 200))
        super.init()
        view.processDelegate = self
        applyFont()
        NotificationCenter.default.addObserver(self, selector: #selector(applyFont),
                                               name: EditorSettings.didChange, object: nil)
    }

    @objc private func applyFont() {
        let size = 12 * EditorSettings.shared.interfaceTextSize.scale
        if view.font.pointSize != size { view.font = NSFont.monospacedSystemFont(ofSize: size, weight: .regular) }
    }

    func restart(in directory: URL) {
        self.directory = directory
        if isRunning {
            // Move the running shell instead of killing it.
            let escaped = directory.path.replacingOccurrences(of: "'", with: "'\\''")
            view.send(txt: "cd '\(escaped)' && clear\r")
        }
    }

    func startIfNeeded() {
        guard !isRunning else { return }
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        var env = TeXEnvironment.processEnvironment
        env["TERM"] = "xterm-256color"
        env["TERM_PROGRAM"] = "SimpleTeX"
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        view.startProcess(executable: shell,
                          args: ["-l"],
                          environment: env.map { "\($0.key)=\($0.value)" },
                          execName: "-" + (shell as NSString).lastPathComponent,
                          currentDirectory: directory?.path ?? NSHomeDirectory())
        isRunning = true
    }

    // MARK: LocalProcessTerminalViewDelegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        // The shell exited (e.g. `exit`); start a fresh one next time the panel is shown.
        isRunning = false
    }
}

struct TerminalPanel: NSViewRepresentable {
    let session: TerminalSession

    func makeNSView(context: Context) -> LocalProcessTerminalView {
        session.startIfNeeded()
        return session.view
    }

    func updateNSView(_ nsView: LocalProcessTerminalView, context: Context) {
        session.startIfNeeded()
    }
}
