import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var spotifyAuth: SpotifyAuth
    @EnvironmentObject private var spotifyRemote: SpotifyRemote

    @AppStorage(SettingsKey.showNowPlayingBar) private var showNowPlayingBar: Bool = true

    @State private var wikiPath: [Route] = []
    @State private var youtubePath: [YTRoute] = []
    @State private var spotifyPath: [SPRoute] = []
    @State private var rule34Path: [String] = []
    @State private var libraryPath: [Route] = []
    @State private var libraryYTPath: [YTRoute] = []
    @State private var expiryInfo = ExpiryManager.current()
    @State private var showNowPlaying = false

    private var barVisible: Bool {
        showNowPlayingBar && spotifyAuth.isSignedIn && spotifyRemote.nowPlaying?.track != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            if expiryInfo.isExpiringSoon {
                ExpiryBannerView(info: expiryInfo)
                    .padding([.horizontal, .top])
            }
            TabView(selection: $router.selectedTab) {
                NavigationStack(path: $wikiPath) {
                    HomeView(path: $wikiPath)
                        .wikiDestinations(path: $wikiPath)
                }
                .tabItem { Label("Wiki", systemImage: "book") }
                .tag(AppRouter.Tab.wiki)

                NavigationStack(path: $youtubePath) {
                    YouTubeHomeView(path: $youtubePath)
                        .ytDestinations(path: $youtubePath)
                }
                .tabItem { Label("YouTube", systemImage: "play.rectangle") }
                .tag(AppRouter.Tab.youtube)

                NavigationStack(path: $rule34Path) {
                    Rule34HomeView()
                }
                .tabItem { Label("Rule34", systemImage: "photo.on.rectangle") }
                .tag(AppRouter.Tab.rule34)

                NavigationStack(path: $spotifyPath) {
                    SpotifyHomeView(path: $spotifyPath)
                        .spDestinations(path: $spotifyPath)
                }
                .tabItem { Label("Spotify", systemImage: "music.note") }
                .tag(AppRouter.Tab.spotify)

                NavigationStack(path: $libraryPath) {
                    LibraryView(path: $libraryPath, ytPath: $libraryYTPath)
                        .wikiDestinations(path: $libraryPath)
                }
                .tabItem { Label("Library", systemImage: "books.vertical") }
                .tag(AppRouter.Tab.library)

                NavigationStack {
                    SettingsView()
                }
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppRouter.Tab.settings)
            }
            // Reserve bottom space while the mini-bar is visible so tab
            // content (lists, bottom-placed search bars, keyboard
            // avoidance) lifts clear of the floating bar instead of
            // sliding underneath it.
            .safeAreaPadding(.bottom, barVisible ? 72 : 0)
            .overlay(alignment: .bottom) {
                // safeAreaInset on a TabView lands the bar on top of the
                // tab bar, blocking the tabs. Float it above the tab bar
                // instead: bottom safe-area inset + tab bar height (49)
                // + spacing, so tabs stay tappable on every device.
                if barVisible {
                    GeometryReader { geo in
                        VStack {
                            Spacer()
                            NowPlayingBar {
                                showNowPlaying = true
                            }
                            .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
                            .padding(.bottom, geo.safeAreaInsets.bottom + 57)
                        }
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: barVisible)
        }
        .sheet(isPresented: $showNowPlaying) {
            NavigationStack {
                SpotifyNowPlayingView()
            }
            .presentationDetents([.large])
        }
        .onAppear {
            expiryInfo = ExpiryManager.current()
        }
    }
}

extension View {
    func wikiDestinations(path: Binding<[Route]>) -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .article(let title, let language):
                ArticleView(title: title, language: language, path: path)
            case .saved(let article, let savedID):
                ArticleView(article: article, savedID: savedID, path: path)
            case .search:
                SearchView(path: path)
            case .entity(let id):
                EntityDetailView(entityID: id, path: path)
            case .savedEntity(let entity, let savedID):
                EntityDetailView(entity: entity, savedID: savedID, path: path)
            case .commonsFile(let file):
                CommonsFileDetailView(file: file, path: path)
            case .savedCommons(let file, let savedID):
                CommonsFileDetailView(file: file, savedID: savedID, path: path)
            }
        }
    }

    func ytDestinations(path: Binding<[YTRoute]>) -> some View {
        navigationDestination(for: YTRoute.self) { route in
            switch route {
            case .video(let summary):
                YouTubeVideoView(summary: summary, path: path)
            case .channel(let channelID):
                YouTubeChannelView(channelID: channelID, path: path)
            case .playlist(let playlist):
                YouTubePlaylistView(playlist: playlist, path: path)
            case .comments(let videoID):
                YouTubeCommentsView(videoID: videoID)
            case .watchLater:
                YouTubeWatchLaterView(path: path)
            case .history:
                YouTubeHistoryView(path: path)
            case .subscriptions:
                YouTubeSubscriptionsView(path: path)
            case .myPlaylists:
                YouTubeMyPlaylistsView(path: path)
            }
        }
    }

    func spDestinations(path: Binding<[SPRoute]>) -> some View {
        navigationDestination(for: SPRoute.self) { route in
            switch route {
            case .playlist(let playlist):
                SpotifyPlaylistView(playlist: playlist, path: path)
            case .album(let album):
                SpotifyAlbumView(album: album, path: path)
            case .artist(let artist):
                SpotifyArtistView(artist: artist, path: path)
            case .likedSongs:
                SpotifyLikedSongsView(path: path)
            case .queue:
                SpotifyQueueView(path: path)
            case .nowPlaying:
                SpotifyNowPlayingView()
            }
        }
    }
}
