import SwiftUI
import SwiftData

@main
struct WikiNativeApp: App {
    @AppStorage(SettingsKey.theme) private var themeRaw: String = AppTheme.system.rawValue
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var router = AppRouter()
    @StateObject private var youTubeAuth = YouTubeAuth()
    @StateObject private var spotifyAuth: SpotifyAuth
    @StateObject private var spotifyRemote: SpotifyRemote
    @StateObject private var previewPlayer = PreviewPlayer()
    @StateObject private var appLock = AppLock()

    init() {
        let auth = SpotifyAuth()
        _spotifyAuth = StateObject(wrappedValue: auth)
        _spotifyRemote = StateObject(wrappedValue: SpotifyRemote(auth: auth))
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                ContentView()
                .preferredColorScheme(AppTheme(rawValue: themeRaw)?.colorScheme)
                .environmentObject(router)
                .environmentObject(youTubeAuth)
                .environmentObject(spotifyAuth)
                .environmentObject(spotifyRemote)
                .environmentObject(previewPlayer)
                .environmentObject(appLock)
                if appLock.isLocked {
                    AppLockView()
                        .environmentObject(appLock)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: appLock.isLocked)
                .onOpenURL { url in
                    spotifyRemote.handleOpenURL(url)
                }
                .task {
                    ExpiryManager.scheduleNotifications()
                    let auth = youTubeAuth
                    await YouTubeAPI.shared.setTokenProvider {
                        await auth.validAccessToken()
                    }
                    if spotifyAuth.isSignedIn {
                        await spotifyRemote.refreshUser()
                        await spotifyRemote.connect()
                        spotifyRemote.startPolling()
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .background:
                        // App Remote courtesy: disconnect in background so
                        // Spotify can release the connection.
                        spotifyRemote.disconnect()
                        previewPlayer.stop()
                        appLock.noteBackground()
                    case .active:
                        appLock.noteForeground()
                        if spotifyAuth.isSignedIn {
                            Task { await spotifyRemote.connect() }
                            spotifyRemote.startPolling()
                        }
                        youTubeAuth.refreshSignedInState()
                        spotifyAuth.refreshSignedInState()
                    default:
                        break
                    }
                }
                .onChange(of: spotifyAuth.isSignedIn) { _, signedIn in
                    if signedIn {
                        Task {
                            await spotifyRemote.refreshUser()
                            await spotifyRemote.connect()
                        }
                        spotifyRemote.startPolling()
                    } else {
                        spotifyRemote.handleSignOut()
                    }
                }
        }
        .modelContainer(for: [Bookmark.self, HistoryEntry.self, SavedArticle.self, SavedEntity.self, SavedCommonsFile.self, YTWatchLater.self, YTWatchHistory.self])
    }
}
