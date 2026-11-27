import SwiftUI

/// Hosts a document's long-lived scroll view. Give it `.id(document.id)` so switching tabs swaps views.
///
/// The scroll view sits inside a plain, clipping container: on macOS 26 SwiftUI extends hosted
/// NSScrollViews up under the toolbar, which let the gutter show through the tab bar and title bar.
struct EditorHost: NSViewRepresentable {
    let controller: EditorController

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.clipsToBounds = true
        let scrollView = controller.scrollView
        scrollView.removeFromSuperview()
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsetsZero
        scrollView.translatesAutoresizingMaskIntoConstraints = true
        scrollView.autoresizingMask = [.width, .height]
        scrollView.frame = container.bounds
        container.addSubview(scrollView)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
