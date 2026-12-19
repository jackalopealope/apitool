import SwiftUI
import UIKit

// MARK: - Playlist

struct SpotifyPlaylistView: View {
    let playlist: SPPlaylist
    @Binding var path: [SPRoute]

    @EnvironmentObject private var auth: SpotifyAuth
    @EnvironmentObject private var remote: SpotifyRemote

    @State private var tracks: [SPTrack] = []
    @State private var likedIDs: Set<String> = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                CachedImageView(urlString: playlist.artworkURL ?? "", caption: playlist.name)
                    .frame(maxWidth: .infinity)
                Text(playlist.name)
                    .font(.headline)
                if !playlist.ownerName.isEmpty {
                    Text("by \(playlist.ownerName)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if !playlist.description.isEmpty {
                    Text(playlist.description)
                        .font(.subheadline)
                        .lineLimit(4)
                }
                Button {
                    Task { await remote.playContext(uri: playlist.uri) }
                } label: {
                    Label("Play in Spotify", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!auth.isSignedIn)
                if !auth.isSignedIn {
                    Text("Sign in to play. Previews on each track still work in browse mode.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if isLoading {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading tracks…")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                        Button("Retry") {
                            Task { await load() }
                        }
                    }
                }
            } else {
                Section("Tracks") {
                    ForEach(tracks) { track in
                        SPTrackRow(track: track, likedIDs: $likedIDs, path: $path, contextURI: playlist.uri)
                    }
                }
            }
        }
        .navigationTitle("Playlist")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await load()
        }
    }

    private func load() async {
        guard tracks.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let result = try await remote.api.playlist(id: playlist.id)
            tracks = result.tracks
            errorMessage = nil
            if auth.isSignedIn, let saved = try? await remote.api.savedTrackIDs(ids: tracks.map(\.id)) {
                likedIDs = saved
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Album

struct SpotifyAlbumView: View {
    let album: SPAlbum
    @Binding var path: [SPRoute]

    @EnvironmentObject private var auth: SpotifyAuth
    @EnvironmentObject private var remote: SpotifyRemote

    @State private var tracks: [SPTrack] = []
    @State private var loadedAlbum: SPAlbum?
    @State private var likedIDs: Set<String> = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    private var displayAlbum: SPAlbum { loadedAlbum ?? album }

    var body: some View {
        List {
            Section {
                CachedImageView(urlString: displayAlbum.artworkURL ?? "", caption: displayAlbum.name)
                    .frame(maxWidth: .infinity)
                Text(displayAlbum.name)
                    .font(.headline)
                Text(displayAlbum.artistsText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let release = displayAlbum.releaseDate {
                    Text(release)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button {
                    Task { await remote.playContext(uri: displayAlbum.uri) }
                } label: {
                    Label("Play in Spotify", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!auth.isSignedIn)
            }

            if isLoading {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading tracks…")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                        Button("Retry") {
                            Task { await load() }
                        }
                    }
                }
            } else {
                Section("Tracks") {
                    ForEach(tracks) { track in
                        SPTrackRow(track: track, likedIDs: $likedIDs, path: $path, contextURI: displayAlbum.uri)
                    }
                }
            }
        }
        .navigationTitle("Album")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await load()
        }
    }

    private func load() async {
        guard tracks.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let result = try await remote.api.album(id: album.id)
            loadedAlbum = result.album
            tracks = result.tracks
            errorMessage = nil
            if auth.isSignedIn, let saved = try? await remote.api.savedTrackIDs(ids: tracks.map(\.id)) {
                likedIDs = saved
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Artist

struct SpotifyArtistView: View {
    let artist: SPArtist
    @Binding var path: [SPRoute]

    @EnvironmentObject private var auth: SpotifyAuth
    @EnvironmentObject private var remote: SpotifyRemote

    @State private var loadedArtist: SPArtist?
    @State private var topTracks: [SPTrack] = []
    @State private var albums: [SPAlbum] = []
    @State private var likedIDs: Set<String> = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    private var displayArtist: SPArtist { loadedArtist ?? artist }

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    CachedImageView(urlString: displayArtist.artworkURL ?? "", caption: displayArtist.name)
                        .frame(width: 72, height: 72)
                        .clipShape(Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        Text(displayArtist.name)
                            .font(.headline)
                        if let followers = displayArtist.followersText {
                            Text("\(followers) followers")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if !displayArtist.genres.isEmpty {
                            Text(displayArtist.genres.prefix(3).joined(separator: ", "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
            }

            if isLoading {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading artist…")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                        Button("Retry") {
                            Task { await load() }
                        }
                    }
                }
            } else {
                if !topTracks.isEmpty {
                    Section("Popular tracks") {
                        ForEach(topTracks) { track in
                            SPTrackRow(track: track, likedIDs: $likedIDs, path: $path)
                        }
                    }
                }
                if !albums.isEmpty {
                    Section("Albums & singles") {
                        ForEach(albums) { album in
                            Button {
                                path.append(.album(album: album))
                            } label: {
                                SPAlbumRow(album: album)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(displayArtist.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await load()
        }
    }

    private func load() async {
        guard topTracks.isEmpty && albums.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        var firstError: Error?
        do { loadedArtist = try await remote.api.artist(id: artist.id) } catch { firstError = error }
        do { topTracks = try await remote.api.artistTopTracks(id: artist.id) } catch { firstError = firstError ?? error }
        do { albums = try await remote.api.artistAlbums(id: artist.id) } catch { firstError = firstError ?? error }
        if topTracks.isEmpty && albums.isEmpty, let firstError {
            errorMessage = firstError.localizedDescription
        } else {
            errorMessage = nil
        }
        if auth.isSignedIn, let saved = try? await remote.api.savedTrackIDs(ids: topTracks.map(\.id)) {
            likedIDs = saved
        }
    }
}

// MARK: - Liked Songs

struct SpotifyLikedSongsView: View {
    @Binding var path: [SPRoute]

    @EnvironmentObject private var remote: SpotifyRemote

    @State private var tracks: [SPTrack] = []
    @State private var likedIDs: Set<String> = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if isLoading {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading liked songs…")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                        Button("Retry") {
                            Task { await load() }
                        }
                    }
                }
            } else if tracks.isEmpty {
                Section {
                    Text("No liked songs yet. Tap the heart on any track to save it here.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Button {
                        Task {
                            if let first = tracks.first {
                                await remote.play(track: first)
                            }
                        }
                    } label: {
                        Label("Play in Spotify", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Section("Liked Songs") {
                    ForEach(tracks) { track in
                        SPTrackRow(track: track, likedIDs: $likedIDs, path: $path)
                    }
                }
            }
        }
        .navigationTitle("Liked Songs")
        .refreshable {
            await load(force: true)
        }
        .task {
            await load()
        }
    }

    private func load(force: Bool = false) async {
        guard tracks.isEmpty || force else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            tracks = try await remote.api.likedSongs()
            likedIDs = Set(tracks.map(\.id))
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Queue

struct SpotifyQueueView: View {
    @Binding var path: [SPRoute]

    @EnvironmentObject private var remote: SpotifyRemote

    @State private var queue: SPQueue?
    @State private var likedIDs: Set<String> = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if isLoading {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading queue…")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                        Button("Retry") {
                            Task { await load() }
                        }
                    }
                }
            } else if let queue {
                if let current = queue.currentlyPlaying {
                    Section("Now playing") {
                        SPTrackRow(track: current, likedIDs: $likedIDs, path: $path)
                    }
                }
                Section("Up next") {
                    if queue.upNext.isEmpty {
                        Text("Nothing queued. Long-press a track anywhere to add it.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(queue.upNext) { track in
                        SPTrackRow(track: track, likedIDs: $likedIDs, path: $path)
                    }
                }
            }
        }
        .navigationTitle("Queue")
        .refreshable {
            await load(force: true)
        }
        .task {
            await load()
        }
    }

    private func load(force: Bool = false) async {
        guard queue == nil || force else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            queue = try await remote.api.queue()
            errorMessage = nil
            if let queue {
                let ids = ([queue.currentlyPlaying].compactMap { $0 } + queue.upNext).map(\.id)
                if let saved = try? await remote.api.savedTrackIDs(ids: ids) {
                    likedIDs = saved
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Now Playing (full)

struct SpotifyNowPlayingView: View {
    @EnvironmentObject private var auth: SpotifyAuth
    @EnvironmentObject private var remote: SpotifyRemote
    @EnvironmentObject private var previewPlayer: PreviewPlayer

    @State private var likedIDs: Set<String> = []
    @State private var scrubPosition: Double?
    @State private var tick = Date()

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if let nowPlaying = remote.nowPlaying, let track = nowPlaying.track {
                content(nowPlaying: nowPlaying, track: track)
            } else {
                ContentUnavailableView {
                    Label("Nothing playing", systemImage: "music.note")
                } description: {
                    Text(emptyText)
                } actions: {
                    if SpotifyRemote.isSpotifyInstalled {
                        Button("Open Spotify") {
                            if let url = URL(string: "spotify://") {
                                UIApplication.shared.open(url)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Button("Refresh") {
                        Task { await remote.refreshNowPlaying() }
                    }
                }
            }
        }
        .navigationTitle("Now Playing")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await remote.refreshNowPlaying()
            await refreshLiked()
        }
        .onReceive(timer) { date in
            tick = date
        }
        .onChange(of: remote.nowPlaying?.track?.id) { _, _ in
            Task { await refreshLiked() }
        }
    }

    private var emptyText: String {
        if !SpotifyRemote.isSpotifyInstalled {
            return "The Spotify app is not installed. Playback control needs it; previews in the Spotify tab still work."
        }
        if !auth.isSignedIn {
            return "Sign in to Spotify to see and control playback."
        }
        if remote.isPremium == false {
            return "Playback control needs Spotify Premium. Start something in the Spotify app and it will show here."
        }
        return "Start a track in the Spotify tab or the Spotify app, then control it here."
    }

    private func content(nowPlaying: SPNowPlaying, track: SPTrack) -> some View {
        let duration = max(nowPlaying.durationMs, 1)
        let position = scrubPosition ?? Double(nowPlaying.livePositionMs)
        let controlsEnabled = remote.isPremium != false

        return ScrollView {
            VStack(spacing: 20) {
                CachedImageView(urlString: track.artworkURL ?? "", caption: track.name)
                    .frame(maxWidth: 320, maxHeight: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 16))

                VStack(spacing: 4) {
                    Text(track.displayTitle)
                        .font(.title3.bold())
                        .multilineTextAlignment(.center)
                    Text(track.artistsText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if let device = nowPlaying.deviceName {
                        Label(device, systemImage: "speaker.wave.2")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(spacing: 6) {
                    Slider(
                        value: Binding(
                            get: { position },
                            set: { scrubPosition = $0 }
                        ),
                        in: 0...Double(duration)
                    ) { editing in
                        if !editing, let scrubPosition {
                            Task { await remote.seek(positionMs: Int(scrubPosition)) }
                            self.scrubPosition = nil
                        }
                    }
                    .disabled(!controlsEnabled)
                    .accessibilityLabel("Seek")
                    HStack {
                        Text(formatMs(Int(position)))
                        Spacer()
                        Text(formatMs(duration))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal)

                HStack(spacing: 28) {
                    Button {
                        Task { await remote.setShuffle(!nowPlaying.isShuffling) }
                    } label: {
                        Image(systemName: "shuffle")
                            .foregroundStyle(nowPlaying.isShuffling ? Color.accentColor : Color.secondary)
                    }
                    .disabled(!controlsEnabled)
                    .accessibilityLabel(nowPlaying.isShuffling ? "Turn shuffle off" : "Turn shuffle on")

                    Button {
                        Task { await remote.previous() }
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.title2)
                    }
                    .disabled(!controlsEnabled)
                    .accessibilityLabel("Previous track")

                    Button {
                        Task { await remote.togglePlayPause() }
                    } label: {
                        Image(systemName: nowPlaying.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 64))
                    }
                    .disabled(!controlsEnabled)
                    .accessibilityLabel(nowPlaying.isPlaying ? "Pause" : "Play")

                    Button {
                        Task { await remote.next() }
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.title2)
                    }
                    .disabled(!controlsEnabled)
                    .accessibilityLabel("Next track")

                    Button {
                        Task { await remote.setRepeat(nowPlaying.repeatMode.next) }
                    } label: {
                        Image(systemName: nowPlaying.repeatMode == .track ? "repeat.1" : "repeat")
                            .foregroundStyle(nowPlaying.repeatMode == .off ? Color.secondary : Color.accentColor)
                    }
                    .disabled(!controlsEnabled)
                    .accessibilityLabel(nowPlaying.repeatMode.label)
                }

                HStack(spacing: 20) {
                    Button {
                        Task { await toggleLike(track: track) }
                    } label: {
                        Label(likedIDs.contains(track.id) ? "Liked" : "Like",
                              systemImage: likedIDs.contains(track.id) ? "heart.fill" : "heart")
                    }
                    if track.previewURL != nil {
                        Button {
                            previewPlayer.toggle(track: track)
                        } label: {
                            Label("Preview", systemImage: "play.circle")
                        }
                    }
                }
                .font(.subheadline)

                if remote.isPremium == false {
                    Text("Playback control needs Spotify Premium. This account is Free, so controls are disabled — previews still play.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
                if !remote.isConnected && auth.isSignedIn {
                    Button("Connect to Spotify app") {
                        Task { await remote.connect(userInitiated: true) }
                    }
                    .font(.subheadline)
                }
            }
            .padding()
        }
    }

    private func formatMs(_ ms: Int) -> String {
        let totalSeconds = max(ms, 0) / 1000
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }

    private func refreshLiked() async {
        guard auth.isSignedIn, let track = remote.nowPlaying?.track else { return }
        if let saved = try? await remote.api.savedTrackIDs(ids: [track.id]) {
            likedIDs = saved
        }
    }

    private func toggleLike(track: SPTrack) async {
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
