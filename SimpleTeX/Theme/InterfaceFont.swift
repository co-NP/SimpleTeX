import SwiftUI

extension Font {
    /// A system font scaled by Settings ▸ Appearance ▸ Interface text size.
    static func ui(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: size * EditorSettings.shared.interfaceTextSize.scale, weight: weight, design: design)
    }
}

extension View {
    /// Sets the default font for a panel unless the interface text size is left to the system.
    func interfaceFont(_ size: CGFloat = 13) -> some View {
        modifier(InterfaceFontModifier(size: size))
    }
}

private struct InterfaceFontModifier: ViewModifier {
    let size: CGFloat

    func body(content: Content) -> some View {
        if EditorSettings.shared.interfaceTextSize == .system {
            content
        } else {
            content.font(.ui(size))
        }
    }
}
