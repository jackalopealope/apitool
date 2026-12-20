import SwiftUI

enum SettingsKey {
    static let textScale = "textScale"
    static let theme = "theme"
    static let language = "language"
    static let strictExternalLinks = "strictExternalLinks"
    static let showNowPlayingBar = "showNowPlayingBar"
}

enum AppTheme: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum WikiLanguage {
    static let presets: [(code: String, name: String)] = [
        ("en", "English"),
        ("simple", "Simple English"),
        ("es", "Spanish"),
        ("fr", "French"),
        ("de", "German"),
        ("it", "Italian"),
        ("pt", "Portuguese"),
        ("nl", "Dutch"),
        ("pl", "Polish"),
        ("sv", "Swedish"),
        ("ru", "Russian"),
        ("uk", "Ukrainian"),
        ("ar", "Arabic"),
        ("hi", "Hindi"),
        ("ja", "Japanese"),
        ("ko", "Korean"),
        ("zh", "Chinese"),
        ("vi", "Vietnamese"),
        ("id", "Indonesian"),
        ("tr", "Turkish")
    ]

    static func name(for code: String) -> String {
        presets.first(where: { $0.code == code })?.name ?? code
    }
}
