import SwiftUI

struct WelcomeView: View {
    @Environment(Workspace.self) private var workspace
    @State private var recents = RecentFolders.all

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 6) {
                Image(systemName: "function")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(.secondary)
                Text("SimpleTeX").font(.largeTitle.weight(.semibold))
            }

            Button("Open Folder…") { workspace.presentOpenPanel() }
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)

            if !TeXEnvironment.isInstalled {
                Label("No TeX installation found. Install MacTeX to build documents.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.callout)
            }

            if !recents.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recent").font(.headline).foregroundStyle(.secondary)
                    ForEach(recents, id: \.self) { url in
                        Button { workspace.openFolder(url) } label: {
                            HStack {
                                Image(systemName: "folder")
                                Text(url.lastPathComponent)
                                Text(url.deletingLastPathComponent().path(percentEncoded: false))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                    .truncationMode(.head)
                            }
                        }
                        .buttonStyle(.link)
                    }
                }
                .frame(maxWidth: 460, alignment: .leading)
            }
        }
        .padding(40)
        .frame(minWidth: 600, maxWidth: .infinity, minHeight: 400, maxHeight: .infinity)
    }
}
