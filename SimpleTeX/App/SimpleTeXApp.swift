import SwiftUI

@main
struct SimpleTeXApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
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

    var body: some View {
        Group {
            if workspace.rootURL == nil {
                WelcomeView()
            } else {
                MainView()
            }
        }
        .background(WindowAccessor { [workspace] in workspace.attach(window: $0) })
        .environment(workspace)
        .focusedSceneValue(\.workspace, workspace)
        .navigationTitle(workspace.windowTitle)
    }
}

extension FocusedValues {
    @Entry var workspace: Workspace?
}
