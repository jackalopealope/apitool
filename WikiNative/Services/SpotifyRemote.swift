import Foundation
import UIKit
import SpotifyiOS

/// App Remote wrapper. Playback commands go to the Spotify app through
/// the SpotifyiOS SDK when connected, with Web API player endpoints as
/// fallback. Audio always plays in the official Spotify app — Wiki
/// Native never streams Spotify audio itself (30-second previews via
/// PreviewPlayer are the only in-app audio, in browse mode).
@MainActor
final class SpotifyRemote: NSObject, ObservableObject {
    enum ConnectionState: Equatable {
        case notConnected
        case connecting
        case connected
        case failed(String)
    }

    @Published private(set) var connectionState: ConnectionState = .notConnected
    @Published private(set) var nowPlaying: SPNowPlaying?
    @Published private(set) var isPremium: Bool?
    @Published var lastError: String?

    let api: SpotifyAPI
    private let auth: SpotifyAuth

    private var appRemote: SPTAppRemote?
    private var configuredClientID: String?
    private var lastConnectUserInitiated = false
    private var triedAuthorizeAndPlay = false
    private var pollingTask: Task<Void, Never>?
    private var artworkTrackID: String?
    private var artworkURL: String?

    init(auth: SpotifyAuth) {
        self.auth = auth
        self.api = SpotifyAPI(auth: auth)
        super.init()
        connectionState = .notConnected
    }

    // No canOpenURL("spotify://") installed check: inside LiveContainer
    // the query runs against the host app's declared schemes and returns
    // false even with Spotify installed, which used to block App Remote
    // entirely. connect() now attempts the connection and lets the SDK
    // delegate report failure, with Web API controls as fallback.

    var isConnected: Bool { connectionState == .connected }

    // MARK: - Lifecycle

    func refreshUser() async {
        guard auth.isSignedIn else {
            isPremium = nil
            return
        }
        if let user = try? await api.currentUser() {
            auth.setCurrentUser(user)
            // `product` is gone from the profile response; only overwrite
            // Premium status when the response actually carries it.
            if let premium = user.isPremium {
                isPremium = premium
            }
        }
    }

    func connect(userInitiated: Bool = false) async {
        lastConnectUserInitiated = userInitiated
        if userInitiated { triedAuthorizeAndPlay = false }
        guard let clientID = KeychainStore.get(.spotifyClientID), !clientID.isEmpty else {
            connectionState = .failed("Add a Spotify client ID in Settings.")
            return
        }
        guard let token = await auth.validAccessToken() else {
            connectionState = .notConnected
            startPolling()
            return
        }
        if appRemote == nil || configuredClientID != clientID {
            let configuration = SPTConfiguration(
                clientID: clientID,
                redirectURL: URL(string: SpotifyAuth.redirectURI)!
            )
            let remote = SPTAppRemote(configuration: configuration, logLevel: .debug)
            remote.delegate = self
            remote.playerAPI?.delegate = self
            appRemote = remote
            configuredClientID = clientID
        }
        appRemote?.connectionParameters.accessToken = token
        connectionState = .connecting
        appRemote?.connect()
    }

    /// Handles the Spotify app's return from authorizeAndPlayURI: the
    /// redirect carries an access token for App Remote.
    func handleOpenURL(_ url: URL) {
        guard let appRemote,
              let parameters = appRemote.authorizationParameters(from: url),
              let token = parameters[SPTAppRemoteAccessTokenKey] as? String else {
            return
        }
        appRemote.connectionParameters.accessToken = token
        connectionState = .connecting
        appRemote.connect()
    }

    func disconnect() {
        pollingTask?.cancel()
        pollingTask = nil
        appRemote?.disconnect()
        if connectionState == .connected || connectionState == .connecting {
            connectionState = .notConnected
        }
    }

    func handleSignOut() {
        disconnect()
        nowPlaying = nil
        isPremium = nil
        artworkTrackID = nil
        artworkURL = nil
    }

    // MARK: - Polling fallback (Web API player state)

    func startPolling() {
        guard pollingTask == nil else { return }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.isConnected {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    continue
                }
                if self.auth.isSignedIn {
                    if let playback = try? await self.api.currentPlayback() {
                        self.nowPlaying = playback
                    }
                }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func refreshNowPlaying() async {
        if isConnected {
            appRemote?.playerAPI?.getPlayerState { [weak self] result, _ in
                Task { @MainActor [weak self] in
                    if let state = result as? SPTAppRemotePlayerState {
                        self?.apply(playerState: state)
                    }
                }
            }
        } else if auth.isSignedIn {
            if let playback = try? await api.currentPlayback() {
                nowPlaying = playback
            }
        }
    }

    // MARK: - Commands

    /// Free accounts cannot be remote-controlled on demand; hand the
    /// track to the Spotify app itself instead of surfacing a 403.
    private func openInSpotifyApp(uri: String) {
        if let url = URL(string: uri) {
            UIApplication.shared.open(url)
        }
    }

    func play(track: SPTrack, contextURI: String? = nil) async {
        if isPremium == false {
            openInSpotifyApp(uri: contextURI ?? track.uri)
            return
        }
        await runCommand(
            remote: { remote, done in
                if let contextURI {
                    // App Remote cannot seek to an offset inside a context;
                    // use the Web API for context + offset plays.
                    Task {
                        do {
                            try await self.api.play(contextURI: contextURI, offsetURI: track.uri)
                            done(nil)
                        } catch { done(error) }
                    }
                } else {
                    remote.playerAPI?.play(track.uri) { _, error in done(error) }
                }
            },
            web: { try await self.api.play(trackURI: track.uri, contextURI: contextURI, offsetURI: contextURI == nil ? nil : track.uri) }
        )
        await refreshNowPlaying()
    }

    func playContext(uri: String) async {
        if isPremium == false {
            openInSpotifyApp(uri: uri)
            return
        }
        await runCommand(
            remote: { remote, done in
                remote.playerAPI?.play(uri) { _, error in done(error) }
            },
            web: { try await self.api.play(contextURI: uri) }
        )
        await refreshNowPlaying()
    }

    func togglePlayPause() async {
        let paused = nowPlaying?.isPlaying == false
        await runCommand(
            remote: { remote, done in
                if paused {
                    remote.playerAPI?.resume { _, error in done(error) }
                } else {
                    remote.playerAPI?.pause { _, error in done(error) }
                }
            },
            web: {
                if paused { try await self.api.resume() } else { try await self.api.pause() }
            }
        )
        await refreshNowPlaying()
    }

    func next() async {
        await runCommand(
            remote: { remote, done in remote.playerAPI?.skip(toNext: { _, error in done(error) }) },
            web: { try await self.api.next() }
        )
        await refreshNowPlaying()
    }

    func previous() async {
        await runCommand(
            remote: { remote, done in remote.playerAPI?.skip(toPrevious: { _, error in done(error) }) },
            web: { try await self.api.previous() }
        )
        await refreshNowPlaying()
    }

    func seek(positionMs: Int) async {
        await runCommand(
            remote: { remote, done in
                remote.playerAPI?.seek(toPosition: positionMs) { _, error in done(error) }
            },
            web: { try await self.api.seek(positionMs: positionMs) }
        )
        await refreshNowPlaying()
    }

    func setShuffle(_ on: Bool) async {
        await runCommand(
            remote: { remote, done in
                remote.playerAPI?.setShuffle(on) { _, error in done(error) }
            },
            web: { try await self.api.setShuffle(on) }
        )
        await refreshNowPlaying()
    }

    func setRepeat(_ mode: SPRepeatMode) async {
        let remoteMode: SPTAppRemotePlaybackOptionsRepeatMode
        switch mode {
        case .off: remoteMode = .off
        case .track: remoteMode = .track
        case .context: remoteMode = .context
        }
        await runCommand(
            remote: { remote, done in
                remote.playerAPI?.setRepeatMode(remoteMode) { _, error in done(error) }
            },
            web: { try await self.api.setRepeat(mode) }
        )
        await refreshNowPlaying()
    }

    func enqueue(uri: String) async {
        await runCommand(
            remote: { remote, done in
                remote.playerAPI?.enqueueTrackUri(uri) { _, error in done(error) }
            },
            web: { try await self.api.addToQueue(uri: uri) }
        )
    }

    /// Runs a command through App Remote when connected, falling back to
    /// the Web API once on failure. Surfaces Premium / no-device states.
    private func runCommand(
        remote: (SPTAppRemote, @escaping (Error?) -> Void) -> Void,
        web: () async throws -> Void
    ) async {
        lastError = nil
        if isConnected, let appRemote {
            let remoteError: Error? = await withCheckedContinuation { continuation in
                remote(appRemote) { error in continuation.resume(returning: error) }
            }
            if remoteError == nil { return }
            // Fall through to Web API once.
        }
        do {
            try await web()
        } catch {
            lastError = error.localizedDescription
            if case SpotifyError.premiumRequired = error {
                isPremium = false
            }
        }
    }

    // MARK: - Player state mapping

    private func apply(playerState: SPTAppRemotePlayerState) {
        let track = playerState.track
        let trackID = Self.trackID(fromURI: track.uri)
        let repeatMode: SPRepeatMode
        switch playerState.playbackOptions.repeatMode {
        case .track: repeatMode = .track
        case .context: repeatMode = .context
        default: repeatMode = .off
        }
        let mapped = SPTrack(
            id: trackID ?? track.uri,
            uri: track.uri,
            name: track.name,
            artistsText: track.artist.name,
            artistIDs: Self.trackID(fromURI: track.artist.uri).map { [$0] } ?? [],
            albumID: Self.trackID(fromURI: track.album.uri),
            albumName: track.album.name,
            artworkURL: (trackID != nil && trackID == artworkTrackID) ? artworkURL : nil,
            durationMs: Int(track.duration),
            isExplicit: false,
            previewURL: nil,
            isPlayable: true
        )
        nowPlaying = SPNowPlaying(
            track: mapped,
            isPlaying: !playerState.isPaused,
            positionMs: playerState.playbackPosition,
            durationMs: Int(track.duration),
            isShuffling: playerState.playbackOptions.isShuffling,
            repeatMode: repeatMode,
            deviceName: "Spotify app",
            contextURI: nil,
            fetchedAt: Date()
        )
        if let trackID, trackID != artworkTrackID {
            artworkTrackID = trackID
            Task {
                if let full = try? await api.track(id: trackID) {
                    artworkURL = full.artworkURL
                    if var current = nowPlaying, current.track?.id == trackID {
                        current.track = full
                        nowPlaying = current
                    }
                }
            }
        }
    }

    static func trackID(fromURI uri: String) -> String? {
        let parts = uri.split(separator: ":")
        guard parts.count == 3 else { return nil }
        return String(parts[2])
    }
}

// MARK: - SPTAppRemoteDelegate

extension SpotifyRemote: SPTAppRemoteDelegate {
    nonisolated func appRemoteDidEstablishConnection(_ appRemote: SPTAppRemote) {
        Task { @MainActor in
            connectionState = .connected
            lastError = nil
            appRemote.playerAPI?.subscribe(toPlayerState: { _, _ in })
            appRemote.userAPI?.fetchCapabilities { [weak self] result, _ in
                Task { @MainActor [weak self] in
                    if let capabilities = result as? SPTAppRemoteUserCapabilities {
                        self?.isPremium = capabilities.canPlayOnDemand
                    }
                }
            }
            await refreshNowPlaying()
            await refreshUser()
        }
    }

    nonisolated func appRemote(_ appRemote: SPTAppRemote, didFailConnectionAttemptWithError error: Error?) {
        Task { @MainActor in
            // connect() can only attach to an already-running Spotify.
            // When the user tapped Reconnect, wake Spotify through the
            // SDK's authorize-and-play handoff once, then reconnect.
            if lastConnectUserInitiated, !triedAuthorizeAndPlay {
                triedAuthorizeAndPlay = true
                connectionState = .connecting
                appRemote.authorizeAndPlayURI("")
                // The authorize callback returns via wikinative://, which
                // cannot reach a LiveContainer guest. If no connection
                // lands shortly, fall back to Web API controls instead of
                // sitting in .connecting forever.
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 20_000_000_000)
                    if connectionState == .connecting {
                        connectionState = .failed("Could not reach the Spotify app from here. Open Spotify, play something once, then tap Reconnect — Web API controls work meanwhile.")
                        startPolling()
                    }
                }
                return
            }
            connectionState = .failed(error?.localizedDescription ?? "Could not connect to the Spotify app. Open Spotify, play something once, then tap Reconnect.")
            startPolling()
        }
    }

    nonisolated func appRemote(_ appRemote: SPTAppRemote, didDisconnectWithError error: Error?) {
        Task { @MainActor in
            connectionState = .notConnected
            startPolling()
        }
    }
}

// MARK: - SPTAppRemotePlayerStateDelegate

extension SpotifyRemote: SPTAppRemotePlayerStateDelegate {
    nonisolated func playerStateDidChange(_ playerState: SPTAppRemotePlayerState) {
        Task { @MainActor in
            apply(playerState: playerState)
        }
    }
}
