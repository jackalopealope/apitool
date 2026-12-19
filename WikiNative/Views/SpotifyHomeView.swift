import SwiftUI
import UIKit

enum SPRoute: Hashable {
    case playlist(playlist: SPPlaylist)
    case album(album: SPAlbum)
    case artist(artist: SPArtist)
    case likedSongs
    case queue
    case nowPlaying
}

struct SpotifyHomeView: View {
    @Binding var path: [SPRoute]

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var auth: SpotifyAuth
    @EnvironmentObject private var remote: SpotifyRemote

    @State private var query = ""
    @State private var searchTracks: [SPTrack] = []
    @State private var searchAlbums: [SPAlbum] = []
    @State private var searchArtists: [SPArtist] = []
    @State private var searchPlaylists: [SPPlaylist] = []
    @State private var hasSearched = false
    @State private var isSearching = false

    @State private var playlists: [SPPlaylist] = []
    @State private var albums: [SPAlbum] = []
    @State private var artists: [SPArtist] = []
    @State private var recent: [SPTrack] = []
    @State private var likedIDs: Set<String> = []
    @State private var isLoadingLibrary = false
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if !auth.hasClientID {
                setupState
            } else if !auth.isSignedIn && !auth.hasBrowseCredentials {
                signInState
            } else {
                content
            }
        }
        .navigationTitle("Spotify")
        .task {
            await refreshAll()
        }
        .onChange(of: auth.isSignedIn) { _, _ in
            Task { await refreshAll() }
        }
        .alert("Spotify", isPresented: Binding(
            get: { remote.lastError != nil },
            set: { if !$0 { remote.lastError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(remote.lastError ?? "")
        }
    }

    // MARK: - States

    private var setupState: some View {
        ContentUnavailableView {
            Label("Spotify needs a free client ID", systemImage: "key")
        } description: {
            Text("Create a free app at developer.spotify.com, add the redirect URI wikinative://spotify-callback, and paste the client ID in Settings. Playback always happens in the Spotify app — Wiki Native is the remote, so Spotify's Screen Time status keeps counting there. Sign-in uses Apple's system auth sheet, the one browser surface in this app, for login only.")
        } actions: {
            Button("Open Settings") {
                router.openSettings()
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var signInState: some View {
        ContentUnavailableView {
            Label("Sign in to Spotify", systemImage: "music.note")
        } description: {
            Text("Sign in to browse your library and control playback in the Spotify app. Playback control needs Spotify Premium; without it you can still browse and hear 30-second previews. Sign-in opens Apple's system auth sheet — the only browser surface in Wiki Native, used for login only.")
        } actions: {
            Button {
                auth.signIn()
            } label: {
                if auth.isSigningIn {
                    ProgressView()
                } else {
                    Text("Sign in with Spotify")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(auth.isSigningIn)
            if let error = auth.lastError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
    }

    // MARK: - Content

    private var content: some View {
        List {
            statusSection

            Section {
                HStack(spacing: 8) {
                    TextField("Search Spotify", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { Task { await runSearch() } }
                    Button {
                        Task { await runSearch() }
                    } label: {
                        if isSearching {
                            ProgressView()
                        } else {
                            Image(systemName: "magnifyingglass")
                        }
                    }
                    .disabled(isSearching || query.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityLabel("Search Spotify")
                }
            }

            if let errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                        Button("Retry") {
                            Task { await refreshAll() }
                        }
                    }
                }
            }

            if hasSearched {
                searchSections
            } else {
                librarySections
            }
        }
        .refreshable {
            await refreshAll()
        }
    }

    private var statusSection: some View {
        Section {
            if auth.isSignedIn {
                HStack(spacing: 10) {
                    Image(systemName: "person.crop.circle.fill")
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(auth.currentUser?.displayName ?? "Signed in")
                            .font(.subheadline.weight(.semibold))
                        Text(premiumText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    connectionBadge
                }
                if remote.connectionState == .notInstalled {
                    Text("The Spotify app is not installed. Playback control and full tracks need it; previews below still work.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Get Spotify on the App Store") {
                        if let url = URL(string: "https://apps.apple.com/app/spotify/id324684580") {
                            UIApplication.shared.open(url)
                        }
                    }
                } else if remote.isPremium == false {
                    Text("This account is on Spotify Free. On-demand playback control needs Premium — browsing, likes, and 30-second previews still work.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if !auth.hasCurrentScopes {
                    Text("Spotify permissions changed in this update. Re-authorize once so followed artists and likes load again.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Re-authorize Spotify") {
                        auth.signIn()
                    }
                    .font(.subheadline)
                }
                HStack {
                    Button("Queue") {
                        path.append(.queue)
                    }
                    Spacer()
                    Button("Now Playing") {
                        path.append(.nowPlaying)
                    }
                }
                .font(.subheadline)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "binoculars")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Browse mode")
                            .font(.subheadline.weight(.semibold))
                        Text("Public search and 30-second previews. Sign in for your library and playback control.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Button {
                    auth.signIn()
                } label: {
                    if auth.isSigningIn {
                        ProgressView()
                    } else {
                        Text("Sign in with Spotify")
                    }
                }
                .disabled(auth.isSigningIn)
            }
        }
    }

    private var premiumText: String {
        switch remote.isPremium {
        case .some(true): return "Spotify Premium"
        case .some(false): return "Spotify Free"
        case .none: return "Checking account…"
        }
    }

    private var connectionBadge: some View {
        Group {
            switch remote.connectionState {
            case .connected:
                Label("Connected", systemImage: "link.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            case .connecting:
                Label("Connecting…", systemImage: "link.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .notInstalled:
                Label("App missing", systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            case .failed:
                Button("Reconnect") {
                    Task { await remote.connect(userInitiated: true) }
                }
                .font(.caption)
            case .notConnected:
                Button("Connect") {
                    Task { await remote.connect(userInitiated: true) }
                }
                .font(.caption)
            }
        }
    }

    private var searchSections: some View {
        Group {
            if !searchTracks.isEmpty {
                Section("Tracks") {
                    ForEach(searchTracks) { track in
                        SPTrackRow(track: track, likedIDs: $likedIDs, path: $path)
                    }
                }
            }
            if !searchAlbums.isEmpty {
                Section("Albums") {
                    ForEach(searchAlbums) { album in
                        Button {
                            path.append(.album(album: album))
                        } label: {
                            SPAlbumRow(album: album)
                        }
                    }
                }
            }
            if !searchArtists.isEmpty {
                Section("Artists") {
                    ForEach(searchArtists) { artist in
                        Button {
                            path.append(.artist(artist: artist))
                        } label: {
                            SPArtistRow(artist: artist)
                        }
                    }
                }
            }
            if !searchPlaylists.isEmpty {
                Section("Playlists") {
                    ForEach(searchPlaylists) { playlist in
                        Button {
                            path.append(.playlist(playlist: playlist))
                        } label: {
                            SPPlaylistRow(playlist: playlist)
                        }
                    }
                }
            }
            if searchTracks.isEmpty && searchAlbums.isEmpty && searchArtists.isEmpty && searchPlaylists.isEmpty && !isSearching {
                Section {
                    Text("No results for “\(query)”.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var librarySections: some View {
        Group {
            if auth.isSignedIn {
                Section("Your library") {
                    Button {
                        path.append(.likedSongs)
                    } label: {
                        Label("Liked Songs", systemImage: "heart.fill")
                    }
                    if isLoadingLibrary {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading library…")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if !recent.isEmpty {
                    Section("Recently played") {
                        ForEach(recent) { track in
                            SPTrackRow(track: track, likedIDs: $likedIDs, path: $path)
                        }
                    }
                }
                if !playlists.isEmpty {
                    Section("Playlists") {
                        ForEach(playlists) { playlist in
                            Button {
                                path.append(.playlist(playlist: playlist))
                            } label: {
                                SPPlaylistRow(playlist: playlist)
                            }
                        }
                    }
                }
                if !albums.isEmpty {
                    Section("Albums") {
                        ForEach(albums) { album in
                            Button {
                                path.append(.album(album: album))
                            } label: {
                                SPAlbumRow(album: album)
                            }
                        }
                    }
                }
                if !artists.isEmpty {
                    Section("Artists you follow") {
                        ForEach(artists) { artist in
                            Button {
                                path.append(.artist(artist: artist))
                            } label: {
                                SPArtistRow(artist: artist)
                            }
                        }
                    }
                }
            } else {
                Section {
                    Text("Search above to browse the catalog and hear 30-second previews. Sign in to see your library.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Loading

    private func refreshAll() async {
        errorMessage = nil
        if auth.isSignedIn {
            await remote.refreshUser()
            await loadLibrary()
        }
        if hasSearched {
            await runSearch()
        }
    }

    private func loadLibrary() async {
        isLoadingLibrary = true
        defer { isLoadingLibrary = false }
        // Each section loads independently: one failing call (e.g. a
        // missing scope on followed artists) must not blank the rest.
        var firstError: Error?
        do { playlists = try await remote.api.myPlaylists() } catch { firstError = error }
        do { albums = try await remote.api.savedAlbums() } catch { firstError = firstError ?? error }
        do { artists = try await remote.api.followedArtists() } catch { firstError = firstError ?? error }
        recent = (try? await remote.api.recentlyPlayed()) ?? recent
        await refreshLiked(for: recent)
        if playlists.isEmpty && albums.isEmpty && artists.isEmpty, let firstError {
            errorMessage = firstError.localizedDescription
        } else {
            errorMessage = nil
        }
    }

    private func runSearch() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        hasSearched = true
        defer { isSearching = false }
        do {
            let results = try await remote.api.search(query: trimmed)
            searchTracks = results.tracks
            searchAlbums = results.albums
            searchArtists = results.artists
            searchPlaylists = results.playlists
            errorMessage = nil
            await refreshLiked(for: results.tracks)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshLiked(for tracks: [SPTrack]) async {
        guard auth.isSignedIn, !tracks.isEmpty else { return }
        if let saved = try? await remote.api.savedTrackIDs(ids: tracks.map(\.id)) {
            likedIDs.formUnion(saved)
        }
    }
}

// MARK: - Rows

struct SPTrackRow: View {
    let track: SPTrack
    @Binding var likedIDs: Set<String>
    @Binding var path: [SPRoute]
    var contextURI: String?

    @EnvironmentObject private var auth: SpotifyAuth
    @EnvironmentObject private var remote: SpotifyRemote
    @EnvironmentObject private var previewPlayer: PreviewPlayer

    var body: some View {
        HStack(spacing: 12) {
            Button {
                Task { await play() }
            } label: {
                HStack(spacing: 12) {
                    CachedImageView(urlString: track.artworkURL ?? "", caption: track.name)
                        .frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(track.artistsText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if track.previewURL != nil {
                Button {
                    previewPlayer.toggle(track: track)
                } label: {
                    Image(systemName: previewPlayer.isPlayingTrack(track) ? "pause.circle" : "play.circle")
                        .font(.title3)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(previewPlayer.isPlayingTrack(track) ? "Pause preview of \(track.name)" : "Play 30-second preview of \(track.name)")
            }

            if auth.isSignedIn {
                Button {
                    Task { await toggleLike() }
                } label: {
                    Image(systemName: likedIDs.contains(track.id) ? "heart.fill" : "heart")
                        .foregroundStyle(likedIDs.contains(track.id) ? .red : .secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(likedIDs.contains(track.id) ? "Unlike \(track.name)" : "Like \(track.name)")
            }
        }
        .contextMenu {
            Button {
                Task { await play() }
            } label: {
                Label("Play in Spotify", systemImage: "play.fill")
            }
            if auth.isSignedIn {
                Button {
                    Task { await remote.enqueue(uri: track.uri) }
                } label: {
                    Label("Add to queue", systemImage: "text.badge.plus")
                }
            }
            if let albumID = track.albumID {
                Button {
                    path.append(.album(album: SPAlbum(
                        id: albumID,
                        uri: "spotify:album:\(albumID)",
                        name: track.albumName,
                        artistsText: track.artistsText,
                        artworkURL: track.artworkURL,
                        releaseDate: nil,
                        totalTracks: nil
                    )))
                } label: {
                    Label("Go to album", systemImage: "square.stack")
                }
            }
            if let artistID = track.artistIDs.first {
                Button {
                    path.append(.artist(artist: SPArtist(
                        id: artistID,
                        uri: "spotify:artist:\(artistID)",
                        name: track.artistsText,
                        artworkURL: nil,
                        followersText: nil,
                        genres: []
                    )))
                } label: {
                    Label("Go to artist", systemImage: "person.crop.circle")
                }
            }
        }
        .accessibilityLabel("\(track.name) by \(track.artistsText). Tap to play in Spotify.")
    }

    private func play() async {
        previewPlayer.stop()
        if auth.isSignedIn {
            await remote.play(track: track, contextURI: contextURI)
        } else if track.previewURL != nil {
            previewPlayer.toggle(track: track)
        } else {
            remote.lastError = "Sign in to Spotify to play full tracks. This track has no preview."
        }
    }

    private func toggleLike() async {
        let liked = likedIDs.contains(track.id)
        do {
            try await remote.api.setTrackSaved(id: track.id, saved: !liked)
            if liked {
                likedIDs.remove(track.id)
            } else {
                likedIDs.insert(track.id)
            }
        } catch {
            remote.lastError = error.localizedDescription
        }
    }
}

struct SPAlbumRow: View {
    let album: SPAlbum

    var body: some View {
        HStack(spacing: 12) {
            CachedImageView(urlString: album.artworkURL ?? "", caption: album.name)
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(album.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(album.artistsText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel("Album \(album.name) by \(album.artistsText)")
    }
}

struct SPArtistRow: View {
    let artist: SPArtist

    var body: some View {
        HStack(spacing: 12) {
            CachedImageView(urlString: artist.artworkURL ?? "", caption: artist.name)
                .frame(width: 48, height: 48)
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(artist.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let followers = artist.followersText {
                    Text("\(followers) followers")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel("Artist \(artist.name)")
    }
}

struct SPPlaylistRow: View {
    let playlist: SPPlaylist

    var body: some View {
        HStack(spacing: 12) {
            CachedImageView(urlString: playlist.artworkURL ?? "", caption: playlist.name)
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if !playlist.ownerName.isEmpty {
                        Text(playlist.ownerName)
                    }
                    if let count = playlist.trackCount {
                        Text("· \(count) tracks")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel("Playlist \(playlist.name)")
    }
}
