import Foundation

/// Tab selection shared across the app so setup states can send Jack
/// straight to the Settings tab.
@MainActor
final class AppRouter: ObservableObject {
    @Published var selectedTab: Int = 0

    enum Tab {
        static let wiki = 0
        static let youtube = 1
        static let spotify = 2
        static let library = 3
        static let settings = 4
    }

    func openSettings() {
        selectedTab = Tab.settings
    }
}
