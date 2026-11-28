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
        #if DEBUG
        ScreenshotMode.runIfRequested()
        #endif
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
        let manager = NSAppleEventManager.shared()
        manager.setEventHandler(
            self, andSelector: #selector(handleURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        // Files from Finder (Open With, double-click) and drops on the Dock icon.
        manager.setEventHandler(
            self, andSelector: #selector(handleOpenDocuments(_:withReplyEvent:)),
            forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEOpenDocuments))
    }

    @objc private func handleOpenDocuments(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard let list = event.paramDescriptor(forKeyword: keyDirectObject) else { return }
        var urls: [URL] = []
        if list.numberOfItems > 0 {
            for i in 1...list.numberOfItems {
                if let url = list.atIndex(i)?.fileURLValue { urls.append(url) }
            }
        } else if let url = list.fileURLValue {
            urls.append(url)
        }
        WorkspaceRegistry.open(urls)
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

/// All open project windows, and the rules for which window a file or folder opens in.
enum WorkspaceRegistry {
    private static var workspaces: [WeakWorkspace] = []
    private enum Request {
        case folder(URL)
        case file(URL, line: Int?)
        case files([URL])
        case reveal(URL, line: Int)
    }
    private static var pending: [Request] = []

    /// Set by the first window; opens a new workspace window (SwiftUI's `openWindow`).
    static var openNewWindow: (() -> Void)?

    static var all: [Workspace] { workspaces.compactMap(\.value) }

    static func register(_ workspace: Workspace) {
        workspaces.removeAll { $0.value == nil }
        workspaces.append(WeakWorkspace(value: workspace))
        // A window created for a queued request takes the next one.
        if !pending.isEmpty, workspace.rootURL == nil {
            let request = pending.removeFirst()
            DispatchQueue.main.async { perform(request, in: workspace) }
        }
    }

    /// Opens a folder as a project or a file for editing, in the right window:
    /// a window that already has it (or its project) → that window; otherwise the requesting
    /// window if it's empty, any empty window, or a new window.
    static func open(_ url: URL, line: Int? = nil, from requester: Workspace? = nil) {
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        let request: Request = isFolder ? .folder(url) : .file(url, line: line)
        if !isFolder, let owner = all.first(where: { $0.owns(url) }) {
            owner.open(url, line: line)
            bringForward(owner)
            return
        }
        if isFolder, let existing = all.first(where: { $0.rootURL?.isSameFile(as: url) == true && !$0.isSingleFileMode }) {
            bringForward(existing)
            return
        }
        if let empty = [requester].compactMap({ $0 }).first(where: { $0.rootURL == nil }) ?? all.first(where: { $0.rootURL == nil }) {
            perform(request, in: empty)
            return
        }
        queueInNewWindow(request)
    }

    /// Opens several items at once (Finder, Dock, Open panel). Folders open as projects; files that
    /// no window owns open together in one window.
    static func open(_ urls: [URL], from requester: Workspace? = nil) {
        var loose: [URL] = []
        for url in urls {
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            if isFolder || all.contains(where: { $0.owns(url) }) {
                open(url, from: requester)
            } else {
                loose.append(url)
            }
        }
        guard !loose.isEmpty else { return }
        if loose.count == 1 { open(loose[0], from: requester); return }
        if let empty = [requester].compactMap({ $0 }).first(where: { $0.rootURL == nil }) ?? all.first(where: { $0.rootURL == nil }) {
            perform(.files(loose), in: empty)
        } else {
            queueInNewWindow(.files(loose))
        }
    }

    /// Inverse search from Skim: prefer the project containing the file.
    static func reveal(file: URL, line: Int) {
        if let owner = all.first(where: { $0.owns(file) }) {
            owner.open(file, line: line)
            bringForward(owner)
            return
        }
        if let empty = all.first(where: { $0.rootURL == nil }) {
            perform(.reveal(file, line: line), in: empty)
            return
        }
        queueInNewWindow(.reveal(file, line: line))
    }

    private static func perform(_ request: Request, in workspace: Workspace) {
        switch request {
        case .folder(let url):
            workspace.openFolder(url)
        case .file(let url, let line):
            workspace.openFile(url, line: line)
        case .files(let urls):
            guard let first = urls.first else { return }
            workspace.openFile(first)
            for url in urls.dropFirst() { workspace.open(url) }
            workspace.open(first)
        case .reveal(let url, let line):
            workspace.openFolder(MainFileDetector.projectFolder(containing: url))
            workspace.open(url, line: line)
        }
        bringForward(workspace)
    }

    private static func queueInNewWindow(_ request: Request) {
        pending.append(request)
        if let openNewWindow {
            openNewWindow()
        }
        // Otherwise the app is still launching; its first window will pick the request up.
    }

    private static func bringForward(_ workspace: Workspace) {
        workspace.window?.makeKeyAndOrderFront(nil)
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
