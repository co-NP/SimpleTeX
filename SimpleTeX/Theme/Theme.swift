import AppKit

/// An editor color theme. Themes are plain JSON files, so users can add their own in
/// ~/Library/Application Support/SimpleTeX/Themes/.
///
/// A color is either a hex string (`#RRGGBB` or `#RRGGBBAA`) or `system:<name>` for a macOS
/// semantic color (e.g. `system:textColor`, `system:controlAccentColor`), which follows the
/// system appearance and accent color automatically.
nonisolated struct Theme: Codable, Hashable, Identifiable, Sendable {
    var name: String
    var isDark: Bool

    var background: String
    var foreground: String
    var selection: String
    var cursor: String
    var currentLine: String
    var gutterBackground: String
    var gutterForeground: String

    var command: String
    var environment: String
    var math: String
    var comment: String
    var bracket: String

    var error: String
    var warning: String

    var id: String { name }

    /// Built from system colors: adapts to light/dark on its own.
    var isSystem: Bool { background.hasPrefix("system:") }
}

extension Theme {
    func color(_ value: String) -> NSColor {
        if value.hasPrefix("system:") { return Self.systemColor(String(value.dropFirst(7))) ?? .textColor }
        return NSColor(hex: value) ?? .textColor
    }

    private static func systemColor(_ name: String) -> NSColor? {
        switch name {
        case "textColor": .textColor
        case "textBackgroundColor": .textBackgroundColor
        case "selectedTextBackgroundColor": .selectedTextBackgroundColor
        case "unemphasizedSelectedTextBackgroundColor": .unemphasizedSelectedTextBackgroundColor
        case "insertionPointColor": .textInsertionPointColor
        case "controlAccentColor": .controlAccentColor
        case "labelColor": .labelColor
        case "secondaryLabelColor": .secondaryLabelColor
        case "tertiaryLabelColor": .tertiaryLabelColor
        case "quaternaryLabelColor": .quaternaryLabelColor
        case "separatorColor": .separatorColor
        case "windowBackgroundColor": .windowBackgroundColor
        case "underPageBackgroundColor": .underPageBackgroundColor
        case "controlBackgroundColor": .controlBackgroundColor
        case "currentLineColor": NSColor.labelColor.withAlphaComponent(0.05)
        case "systemRed": .systemRed
        case "systemOrange": .systemOrange
        case "systemYellow": .systemYellow
        case "systemGreen": .systemGreen
        case "systemMint": .systemMint
        case "systemTeal": .systemTeal
        case "systemCyan": .systemCyan
        case "systemBlue": .systemBlue
        case "systemIndigo": .systemIndigo
        case "systemPurple": .systemPurple
        case "systemPink": .systemPink
        case "systemBrown": .systemBrown
        case "systemGray": .systemGray
        default: nil
        }
    }
}

extension NSColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let value = UInt64(s, radix: 16) else { return nil }
        let hasAlpha = s.count == 8
        let r = CGFloat((value >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let g = CGFloat((value >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let b = CGFloat((value >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        let a = hasAlpha ? CGFloat(value & 0xFF) / 255 : 1
        self.init(srgbRed: r, green: g, blue: b, alpha: a)
    }

    /// `RRGGBB` of this color in the given appearance (for passing colors to TeX).
    func hexString(for appearance: NSAppearance?) -> String {
        var result = "000000"
        let resolve = {
            guard let c = self.usingColorSpace(.sRGB) else { return }
            result = String(format: "%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255),
                            Int(c.blueComponent * 255))
        }
        if let appearance { appearance.performAsCurrentDrawingAppearance(resolve) } else { resolve() }
        return result
    }
}

// MARK: - Built-in themes

extension Theme {
    private init(_ name: String, dark: Bool, bg: String, fg: String, sel: String, cursor: String, line: String,
                 gutterBg: String, gutterFg: String, command: String, env: String, math: String, comment: String,
                 bracket: String, error: String, warning: String) {
        self.init(name: name, isDark: dark, background: bg, foreground: fg, selection: sel, cursor: cursor,
                  currentLine: line, gutterBackground: gutterBg, gutterForeground: gutterFg, command: command,
                  environment: env, math: math, comment: comment, bracket: bracket, error: error, warning: warning)
    }

    static let system = Theme(
        "System", dark: false, bg: "system:textBackgroundColor", fg: "system:textColor",
        sel: "system:selectedTextBackgroundColor", cursor: "system:insertionPointColor", line: "system:currentLineColor",
        gutterBg: "system:textBackgroundColor", gutterFg: "system:tertiaryLabelColor", command: "system:systemPurple",
        env: "system:systemBlue", math: "system:systemTeal", comment: "system:secondaryLabelColor",
        bracket: "system:systemIndigo", error: "system:systemRed", warning: "system:systemOrange")

    static let systemAccent = Theme(
        "System Accent", dark: false, bg: "system:textBackgroundColor", fg: "system:textColor",
        sel: "system:selectedTextBackgroundColor", cursor: "system:controlAccentColor", line: "system:currentLineColor",
        gutterBg: "system:windowBackgroundColor", gutterFg: "system:tertiaryLabelColor",
        command: "system:controlAccentColor", env: "system:systemPink", math: "system:systemGreen",
        comment: "system:tertiaryLabelColor", bracket: "system:secondaryLabelColor", error: "system:systemRed",
        warning: "system:systemOrange")

    static let light = Theme(
        "Default Light", dark: false, bg: "#FFFFFF", fg: "#1F1F24", sel: "#B4D8FD", cursor: "#1F1F24",
        line: "#F5F7FA", gutterBg: "#FAFAFA", gutterFg: "#A0A4AB", command: "#9B2393", env: "#0F68A0",
        math: "#326D74", comment: "#5D6C79", bracket: "#6C36A9", error: "#D12F1B", warning: "#C68400")

    static let dark = Theme(
        "Default Dark", dark: true, bg: "#1F1F24", fg: "#DFDFE0", sel: "#515B70", cursor: "#DFDFE0",
        line: "#26272C", gutterBg: "#1F1F24", gutterFg: "#6C6C72", command: "#FF7AB2", env: "#6BDFFF",
        math: "#78C2B3", comment: "#7F8C98", bracket: "#DABAFF", error: "#FF5F57", warning: "#FFBD2E")

    static let builtIn: [Theme] = [
        .system, .systemAccent, .light, .dark,
        Theme("Paper", dark: false, bg: "#FAF8F5", fg: "#2D2A26", sel: "#E3DCCF", cursor: "#2D2A26",
              line: "#F2EEE7", gutterBg: "#FAF8F5", gutterFg: "#B0A99F", command: "#7A3E9D", env: "#325CC0",
              math: "#448C27", comment: "#A8A29A", bracket: "#8A6D3B", error: "#C0392B", warning: "#B7791F"),
        Theme("Solarized Light", dark: false, bg: "#FDF6E3", fg: "#586E75", sel: "#EEE8D5", cursor: "#586E75",
              line: "#EEE8D5", gutterBg: "#EEE8D5", gutterFg: "#93A1A1", command: "#268BD2", env: "#859900",
              math: "#2AA198", comment: "#93A1A1", bracket: "#6C71C4", error: "#DC322F", warning: "#B58900"),
        Theme("Solarized Dark", dark: true, bg: "#002B36", fg: "#839496", sel: "#073642", cursor: "#93A1A1",
              line: "#073642", gutterBg: "#002B36", gutterFg: "#586E75", command: "#268BD2", env: "#859900",
              math: "#2AA198", comment: "#586E75", bracket: "#6C71C4", error: "#DC322F", warning: "#B58900"),
        Theme("GitHub Light", dark: false, bg: "#FFFFFF", fg: "#24292F", sel: "#ADD6FF", cursor: "#24292F",
              line: "#F6F8FA", gutterBg: "#FFFFFF", gutterFg: "#8C959F", command: "#CF222E", env: "#0550AE",
              math: "#116329", comment: "#6E7781", bracket: "#8250DF", error: "#CF222E", warning: "#9A6700"),
        Theme("GitHub Dark", dark: true, bg: "#0D1117", fg: "#E6EDF3", sel: "#264F78", cursor: "#E6EDF3",
              line: "#161B22", gutterBg: "#0D1117", gutterFg: "#6E7681", command: "#FF7B72", env: "#79C0FF",
              math: "#7EE787", comment: "#8B949E", bracket: "#D2A8FF", error: "#F85149", warning: "#D29922"),
        Theme("Gruvbox Light", dark: false, bg: "#FBF1C7", fg: "#3C3836", sel: "#EBDBB2", cursor: "#3C3836",
              line: "#F2E5BC", gutterBg: "#FBF1C7", gutterFg: "#A89984", command: "#AF3A03", env: "#076678",
              math: "#79740E", comment: "#928374", bracket: "#8F3F71", error: "#9D0006", warning: "#B57614"),
        Theme("Gruvbox Dark", dark: true, bg: "#282828", fg: "#EBDBB2", sel: "#504945", cursor: "#EBDBB2",
              line: "#32302F", gutterBg: "#282828", gutterFg: "#7C6F64", command: "#FE8019", env: "#83A598",
              math: "#B8BB26", comment: "#928374", bracket: "#D3869B", error: "#FB4934", warning: "#FABD2F"),
        Theme("One Dark", dark: true, bg: "#282C34", fg: "#ABB2BF", sel: "#3E4451", cursor: "#528BFF",
              line: "#2C313C", gutterBg: "#282C34", gutterFg: "#636D83", command: "#C678DD", env: "#61AFEF",
              math: "#98C379", comment: "#5C6370", bracket: "#D19A66", error: "#E06C75", warning: "#E5C07B"),
        Theme("Dracula", dark: true, bg: "#282A36", fg: "#F8F8F2", sel: "#44475A", cursor: "#F8F8F2",
              line: "#343746", gutterBg: "#282A36", gutterFg: "#6272A4", command: "#FF79C6", env: "#8BE9FD",
              math: "#50FA7B", comment: "#6272A4", bracket: "#BD93F9", error: "#FF5555", warning: "#F1FA8C"),
        Theme("Nord", dark: true, bg: "#2E3440", fg: "#D8DEE9", sel: "#434C5E", cursor: "#D8DEE9",
              line: "#3B4252", gutterBg: "#2E3440", gutterFg: "#4C566A", command: "#81A1C1", env: "#88C0D0",
              math: "#A3BE8C", comment: "#616E88", bracket: "#B48EAD", error: "#BF616A", warning: "#EBCB8B"),
        Theme("Monokai", dark: true, bg: "#272822", fg: "#F8F8F2", sel: "#49483E", cursor: "#F8F8F0",
              line: "#3E3D32", gutterBg: "#272822", gutterFg: "#75715E", command: "#F92672", env: "#66D9EF",
              math: "#A6E22E", comment: "#75715E", bracket: "#AE81FF", error: "#FF4A4A", warning: "#E6DB74"),
        Theme("Tomorrow Night", dark: true, bg: "#1D1F21", fg: "#C5C8C6", sel: "#373B41", cursor: "#AEAFAD",
              line: "#282A2E", gutterBg: "#1D1F21", gutterFg: "#5A5D63", command: "#B294BB", env: "#81A2BE",
              math: "#B5BD68", comment: "#969896", bracket: "#DE935F", error: "#CC6666", warning: "#F0C674"),
    ]
}
