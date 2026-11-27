import SwiftUI

@main
struct SimpleTeXApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup(id: "workspace") {
            WorkspaceWindow()
        }
        .defaultSize(width: 1200, height: 800)
        .commands {
            SidebarCommands()
            TextEditingCommands()
            AppCommands()
        }

        Settings {
            SettingsView()
        }

        Window("Keyboard Shortcuts", id: "shortcuts") {
            ShortcutsWindow()
        }
        .defaultSize(width: 860, height: 640)
    }
}

/// One window = one project folder.
struct WorkspaceWindow: View {
    @State private var workspace = Workspace()
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if workspace.rootURL == nil {
                WelcomeView()
            } else {
                MainView()
            }
        }
        .background(WindowAccessor { [workspace, openWindow] window in
            WorkspaceRegistry.openNewWindow = { openWindow(id: "workspace") }
            workspace.attach(window: window)
        })
        // Drop folders or files onto any window to open them.
        .dropDestination(for: URL.self) { urls, _ in
            let fileURLs = urls.filter(\.isFileURL)
            guard !fileURLs.isEmpty else { return false }
            WorkspaceRegistry.open(fileURLs, from: workspace)
            return true
        }
        .environment(workspace)
        .focusedSceneValue(\.workspace, workspace)
        .navigationTitle(workspace.windowTitle)
    }
}

extension FocusedValues {
    @Entry var workspace: Workspace?
}
