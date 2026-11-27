import AppKit
import SwiftUI

/// Handles `simpletex://` links (inverse search from Skim) and unsaved changes at quit.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        installURLHandler()
        // Use the bundled icon directly, so the Dock tile and About panel are right even when
        // macOS still has an older, cached icon for this app's location.
        if let icon = NSImage(named: "AppIcon") { NSApp.applicationIconImage = icon }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // SwiftUI installs its own handler during launch; take it back.
        installURLHandler()
        EditorSettings.shared.applyAppAppearance()
        installZoomKeyMonitor()
    }

    private var keyMonitor: Any?

    /// ⌘= and ⌥⌘= act like ⌘+ / ⌥⌘+ (on most layouts "+" needs Shift).
    private func installZoomKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard event.charactersIgnoringModifiers == "=" else { return event }
            if flags == .command {
                EditorSettings.shared.adjustEditorFontSize(by: 1)
                return nil
            }
            if flags == [.command, .option] {
                EditorSettings.shared.adjustInterfaceTextSize(by: 1)
                return nil
            }
            return event
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for workspace in WorkspaceRegistry.all where !workspace.confirmClose() {
            return .terminateCancel
        }
        return .terminateNow
    }

    private func installURLHandler() {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    @objc private func handleURLEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard let string = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: string) else { return }
        InverseSearch.handle(url)
    }
}

/// `simpletex://open/path/to/file.tex?line=42`, sent by Skim on ⇧⌘-click.
enum InverseSearch {
    static let scheme = "simpletex"

    static func handle(_ url: URL) {
        guard url.scheme == scheme, url.host == "open" else { return }
        let path = url.path(percentEncoded: false)
        guard !path.isEmpty else { return }
        let line = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "line" }?.value.flatMap(Int.init) ?? 1
        WorkspaceRegistry.reveal(file: URL(fileURLWithPath: path), line: line)
    }

    /// Points Skim's PDF-TeX Sync setting at this app.
    static func configureSkim() {
        let app = "net.sourceforge.skim-app.skim" as CFString
        CFPreferencesSetAppValue("SKTeXEditorPreset" as CFString, "" as CFString, app)
        CFPreferencesSetAppValue("SKTeXEditorCommand" as CFString, "open" as CFString, app)
        CFPreferencesSetAppValue("SKTeXEditorArguments" as CFString,
                                 "\"\(scheme)://open%urlfile?line=%line\"" as CFString, app)
        CFPreferencesAppSynchronize(app)
    }

    static var currentSkimSetting: String {
        let app = "net.sourceforge.skim-app.skim" as CFString
        let preset = CFPreferencesCopyAppValue("SKTeXEditorPreset" as CFString, app) as? String
        let arguments = CFPreferencesCopyAppValue("SKTeXEditorArguments" as CFString, app) as? String ?? ""
        if arguments.contains("\(scheme)://") { return "SimpleTeX" }
        if let preset, !preset.isEmpty { return preset }
        return arguments.isEmpty ? "Not set" : "Custom"
    }
}

/// All open project windows, for inverse search and quit confirmation.
enum WorkspaceRegistry {
    private static var workspaces: [WeakWorkspace] = []
    private static var pending: (URL, Int)?

    static var all: [Workspace] { workspaces.compactMap(\.value) }

    static func register(_ workspace: Workspace) {
        workspaces.removeAll { $0.value == nil }
        workspaces.append(WeakWorkspace(value: workspace))
        if let (file, line) = pending {
            pending = nil
            DispatchQueue.main.async { reveal(file: file, line: line) }
        }
    }

    static func reveal(file: URL, line: Int) {
        let path = file.canonicalPath
        let candidates = all
        guard !candidates.isEmpty else {
            pending = (file, line)   // the window is still being created
            return
        }
        let target = candidates.first { ws in ws.rootURL.map { path.hasPrefix($0.canonicalPath + "/") } ?? false }
            ?? candidates.first { $0.rootURL == nil }
            ?? candidates.first { $0.window?.isKeyWindow == true }
            ?? candidates[0]
        if target.rootURL == nil { target.openFolder(MainFileDetector.projectFolder(containing: file)) }
        target.open(file, line: line)
        target.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private struct WeakWorkspace {
        weak var value: Workspace?
    }
}

/// Puts a confirmation in front of closing a window with unsaved files. Everything else is
/// forwarded to SwiftUI's own window delegate.
final class WindowCloseGuard: NSObject, NSWindowDelegate {
    // Read from the Objective-C runtime's forwarding machinery, which isn't actor-aware.
    private nonisolated(unsafe) weak var original: NSWindowDelegate?
    private let shouldClose: () -> Bool

    init(original: NSWindowDelegate?, shouldClose: @escaping () -> Bool) {
        self.original = original
        self.shouldClose = shouldClose
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard shouldClose() else { return false }
        return original?.windowShouldClose?(sender) ?? true
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || (original?.responds(to: selector) ?? false)
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
        original?.responds(to: selector) == true ? original : nil
    }
}

/// Reports the hosting NSWindow to SwiftUI code.
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = WindowReportingView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    final class WindowReportingView: NSView {
        var onWindow: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow?(window) }
        }
    }
}
