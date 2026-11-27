import SwiftUI

/// Hosts a document's long-lived scroll view. Give it `.id(document.id)` so switching tabs swaps views.
struct EditorHost: NSViewRepresentable {
    let controller: EditorController

    func makeNSView(context: Context) -> NSScrollView {
        controller.scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {}
}
