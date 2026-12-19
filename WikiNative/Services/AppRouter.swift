import Foundation

/// Tab selection shared across the app so setup states can send Jack
/// straight to the Settings tab.
@MainActor
final class AppRouter: ObservableObject {
    @Published var selectedTab: Int = 0

    enum Tab {
        static let wiki = 0
        static let youtube = 1
        static let rule34 = 2
        static let spotify = 3
        static let library = 4
        static let settings = 5
    }

    func openSettings() {
        selectedTab = Tab.settings
    }
}
