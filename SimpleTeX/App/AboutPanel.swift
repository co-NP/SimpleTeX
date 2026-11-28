import AppKit

/// The standard About window, with credits under the version and copyright.
enum AboutPanel {
    static let repository = URL(string: "https://github.com/co-NP/SimpleTeX")!

    static func show() {
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        let body: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: center,
        ]
        var link = body
        link[.link] = repository
        link[.foregroundColor] = NSColor.linkColor

        let credits = NSMutableAttributedString()
        credits.append(NSAttributedString(string: "A minimal LaTeX editor by Shahid Hussain.\n", attributes: body))
        credits.append(NSAttributedString(string: "Vibe coded with Claude Code.\n\n", attributes: body))
        credits.append(NSAttributedString(string: "github.com/co-NP/SimpleTeX", attributes: link))

        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate()
    }
}
