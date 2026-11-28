#if DEBUG
import AppKit

/// Debug builds only: renders the README screenshots from the real, active app window.
///
///     open -n -a SimpleTeX.app \
///         --env SIMPLETEX_SCREENSHOT_PROJECT=<project folder> \
///         --env SIMPLETEX_SCREENSHOT_OUTPUT=<output folder> \
///         --args -fontSize 13 -theme Automatic ...
///
/// Paths go in the environment (path arguments would make macOS treat the launch as "open these
/// documents"). Settings given as `-key value` arguments are read but never saved.
enum ScreenshotMode {
    private static var environment: [String: String] { ProcessInfo.processInfo.environment }
    static var isRequested: Bool { environment["SIMPLETEX_SCREENSHOT_PROJECT"] != nil }

    static func runIfRequested() {
        guard let project = environment["SIMPLETEX_SCREENSHOT_PROJECT"].map(URL.init(fileURLWithPath:)),
              let output = environment["SIMPLETEX_SCREENSHOT_OUTPUT"].map(URL.init(fileURLWithPath:)) else { return }
        Task { @MainActor in
            await capture(project: project, output: output)
            NSApp.terminate(nil)
        }
    }

    @MainActor
    private static func capture(project: URL, output: URL) async {
        try? await Task.sleep(for: .seconds(1.5))
        if WorkspaceRegistry.all.isEmpty { openWindowFromMenu() }
        var found: Workspace?
        for _ in 0..<100 {
            if let ws = WorkspaceRegistry.all.first, ws.window != nil { found = ws; break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard let workspace = found, let window = workspace.window else {
            NSLog("SimpleTeX screenshot: no window (windows: %d)", NSApp.windows.count)
            return
        }
        window.setContentSize(NSSize(width: 1180, height: 720))
        window.center()
        workspace.openFolder(project)
        workspace.open(project.appendingPathComponent("sections/estimates.tex"))
        workspace.open(project.appendingPathComponent("main.tex"))

        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            workspace.build()
            for _ in 0..<100 where workspace.buildState.isRunning || !workspace.index.isReady {
                try? await Task.sleep(for: .milliseconds(100))
            }
            if let editor = workspace.activeDocument?.editor {
                editor.textView.scrollToBeginningOfDocument(nil)
                let target = (editor.text as NSString).range(of: "K_t(x) =").location
                if target != NSNotFound { editor.textView.setSelectedRange(NSRange(location: target, length: 0)) }
                window.makeFirstResponder(editor.textView)
            }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .seconds(1.5))
            guard let frameView = window.contentView?.superview,
                  let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { continue }
            frameView.cacheDisplay(in: frameView.bounds, to: rep)
            let file = output.appendingPathComponent("screenshot-\(name).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: file)
            NSLog("SimpleTeX screenshot: wrote %@ (app active: %d)", file.lastPathComponent, NSApp.isActive ? 1 : 0)
        }
    }

    /// Window restoration can bring back "no windows"; open one like File ▸ New Window.
    @MainActor
    private static func openWindowFromMenu() {
        for item in NSApp.mainMenu?.items ?? [] {
            guard let menu = item.submenu,
                  let index = menu.items.firstIndex(where: { $0.title.hasPrefix("New") && $0.title.hasSuffix("Window") }) else { continue }
            menu.performActionForItem(at: index)
            return
        }
    }
}
#endif
