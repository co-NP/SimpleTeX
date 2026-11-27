import AppKit
import Observation

enum WrapMode: String, CaseIterable, Identifiable {
    case none, window, column
    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "No wrapping"
        case .window: "Wrap at window edge"
        case .column: "Wrap at column"
        }
    }
}

/// Light/dark appearance of the whole app window (sidebar, panels, menus' popovers).
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark, matchTheme
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "Follow System"
        case .light: "Light"
        case .dark: "Dark"
        case .matchTheme: "Match Editor Theme"
        }
    }
}

/// Text size for the sidebar, panels, status bar and popups. `.system` leaves macOS's own sizes alone
/// (including System Settings ▸ Appearance ▸ Sidebar icon size).
enum InterfaceTextSize: String, CaseIterable, Identifiable {
    case system, small, medium, large, extraLarge
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System Default"
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        case .extraLarge: "Extra Large"
        }
    }

    var scale: CGFloat {
        switch self {
        case .system: 1
        case .small: 0.9
        case .medium: 1.08
        case .large: 1.2
        case .extraLarge: 1.38
        }
    }
}

/// All editor preferences. Editors listen for `EditorSettings.didChange`.
@Observable
final class EditorSettings {
    static let shared = EditorSettings()
    static let didChange = Notification.Name("EditorSettingsDidChange")
    static let automatic = "Automatic"
    static let systemFont = ""   // fontFamily value meaning SF Mono

    private(set) var themes: [Theme] = []

    // Appearance
    var appAppearance: AppAppearance { didSet { applyAppAppearance(); store(appAppearance.rawValue, "appAppearance") } }
    var interfaceTextSize: InterfaceTextSize { didSet { store(interfaceTextSize.rawValue, "interfaceTextSize") } }
    /// A theme name, or "Automatic" to switch between `lightTheme` and `darkTheme` with the system.
    var selectedName: String { didSet { applyAppAppearance(); store(selectedName, "theme") } }
    var lightTheme: String { didSet { store(lightTheme, "lightTheme") } }
    var darkTheme: String { didSet { store(darkTheme, "darkTheme") } }
    var fontFamily: String { didSet { store(fontFamily, "fontFamily") } }
    var fontSize: Double { didSet { store(fontSize, "fontSize") } }
    var lineSpacing: Double { didSet { store(lineSpacing, "lineSpacing") } }

    // Layout
    var wrapMode: WrapMode { didSet { store(wrapMode.rawValue, "wrapMode") } }
    var wrapColumn: Int { didSet { store(wrapColumn, "wrapColumn") } }
    var showPageGuide: Bool { didSet { store(showPageGuide, "showPageGuide") } }
    var showLineNumbers: Bool { didSet { store(showLineNumbers, "showLineNumbers") } }
    var highlightCurrentLine: Bool { didSet { store(highlightCurrentLine, "highlightCurrentLine") } }

    // Typing
    var tabWidth: Int { didSet { store(tabWidth, "tabWidth") } }
    var indentWithTabs: Bool { didSet { store(indentWithTabs, "indentWithTabs") } }
    var indentWidth: Int { didSet { store(indentWidth, "indentWidth") } }
    var autoPairBrackets: Bool { didSet { store(autoPairBrackets, "autoPairBrackets") } }
    var autoCloseEnvironments: Bool { didSet { store(autoCloseEnvironments, "autoCloseEnvironments") } }
    var autoComplete: Bool { didSet { store(autoComplete, "autoComplete") } }
    var spellCheck: Bool { didSet { store(spellCheck, "spellCheck") } }
    var checkCommands: Bool { didSet { store(checkCommands, "checkCommands") } }
    var mathPreview: Bool { didSet { store(mathPreview, "mathPreview") } }
    var vimMode: Bool { didSet { store(vimMode, "vimMode") } }

    private init() {
        let d = UserDefaults.standard
        func value<T>(_ key: String, _ fallback: T) -> T { d.object(forKey: key) as? T ?? fallback }
        appAppearance = AppAppearance(rawValue: value("appAppearance", "")) ?? .system
        interfaceTextSize = InterfaceTextSize(rawValue: value("interfaceTextSize", "")) ?? .system
        selectedName = value("theme", Self.automatic)
        lightTheme = value("lightTheme", Theme.light.name)
        darkTheme = value("darkTheme", Theme.dark.name)
        fontFamily = value("fontFamily", Self.systemFont)
        fontSize = value("fontSize", 13.0)
        lineSpacing = value("lineSpacing", 1.2)
        // Migrate the old on/off setting.
        let oldWrap = d.object(forKey: "wrapLines") as? Bool
        wrapMode = WrapMode(rawValue: value("wrapMode", "")) ?? (oldWrap == false ? .none : .window)
        wrapColumn = value("wrapColumn", 100)
        showPageGuide = value("showPageGuide", true)
        showLineNumbers = value("showLineNumbers", true)
        highlightCurrentLine = value("highlightCurrentLine", true)
        tabWidth = value("tabWidth", 4)
        indentWithTabs = value("indentWithTabs", false)
        indentWidth = value("indentWidth", 2)
        autoPairBrackets = value("autoPairBrackets", true)
        autoCloseEnvironments = value("autoCloseEnvironments", true)
        autoComplete = value("autoComplete", true)
        spellCheck = value("spellCheck", true)
        checkCommands = value("checkCommands", true)
        mathPreview = value("mathPreview", true)
        vimMode = value("vimMode", false)
        reload()

    }

    @ObservationIgnored private var appearanceObservation: NSKeyValueObservation?

    /// Applies the app-wide light/dark choice and re-themes editors whenever the effective appearance
    /// changes (System Settings, Control Center, or the app's own setting). Call once at launch.
    func applyAppAppearance() {
        guard let app = NSApp else { return }
        let target: NSAppearance?
        switch appAppearance {
        case .system: target = nil
        case .light: target = NSAppearance(named: .aqua)
        case .dark: target = NSAppearance(named: .darkAqua)
        case .matchTheme:
            // "Automatic" already follows the system, and system themes adapt to both.
            let theme = selectedName == Self.automatic ? nil : themes.first { $0.name == selectedName }
            if let theme, !theme.isSystem {
                target = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
            } else {
                target = nil
            }
        }
        if app.appearance?.name != target?.name { app.appearance = target }
        if appearanceObservation == nil {
            appearanceObservation = app.observe(\.effectiveAppearance, options: [.new]) { _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { EditorSettings.shared.notify() } }
            }
        }
    }

    // MARK: - Font size

    func adjustEditorFontSize(by delta: Double) {
        fontSize = min(48, max(8, fontSize + delta))
    }

    func adjustInterfaceTextSize(by step: Int) {
        let all = InterfaceTextSize.allCases
        guard let index = all.firstIndex(of: interfaceTextSize) else { return }
        // Treat "System" as sitting between Small and Medium.
        let order: [InterfaceTextSize] = [.small, .system, .medium, .large, .extraLarge]
        let position = order.firstIndex(of: all[index]) ?? 1
        interfaceTextSize = order[min(order.count - 1, max(0, position + step))]
    }

    private func store(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
        notify()
    }

    // MARK: - Derived

    var current: Theme {
        var name = selectedName
        if name == Self.automatic {
            let dark = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            name = dark ? darkTheme : lightTheme
        }
        return themes.first { $0.name == name } ?? .light
    }

    var font: NSFont {
        if !fontFamily.isEmpty,
           let font = NSFontManager.shared.font(withFamily: fontFamily, traits: [], weight: 5, size: fontSize) {
            return font
        }
        return NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    /// One level of indentation.
    var indentUnit: String {
        indentWithTabs ? "\t" : String(repeating: " ", count: max(1, indentWidth))
    }

    /// Installed fixed-pitch font families, for the font picker.
    static let monospacedFamilies: [String] = NSFontManager.shared.availableFontFamilies.filter { family in
        guard !family.hasPrefix("."),
              let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 12) else { return false }
        return font.isFixedPitch || NSFontManager.shared.traits(of: font).contains(.fixedPitchFontMask)
    }

    // MARK: - Themes

    static var themesFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SimpleTeX/Themes", isDirectory: true)
    }

    var lightThemes: [Theme] { themes.filter { !$0.isDark || $0.isSystem } }
    var darkThemes: [Theme] { themes.filter { $0.isDark || $0.isSystem } }

    func reload() {
        var loaded = Theme.builtIn
        let folder = Self.themesFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.pathExtension == "json" {
            if let data = try? Data(contentsOf: file), let theme = try? JSONDecoder().decode(Theme.self, from: data) {
                loaded.removeAll { $0.name == theme.name }
                loaded.append(theme)
            }
        }
        themes = loaded
        writeExampleIfNeeded(in: folder)
        notify()
    }

    /// Drops a copy of the dark theme in the themes folder as a starting point for custom themes.
    private func writeExampleIfNeeded(in folder: URL) {
        let example = folder.appendingPathComponent("Example.json.sample")
        guard !FileManager.default.fileExists(atPath: example.path) else { return }
        var sample = Theme.dark
        sample.name = "My Theme"
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(sample).write(to: example)
    }

    func notify() {
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}
