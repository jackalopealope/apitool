import Foundation

enum SpotifyError: LocalizedError {
    case notSignedIn
    case noCredentials
    case premiumRequired
    case insufficientScope
    case noActiveDevice
    case http(Int, String?)
    case decoding
    case network(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "Sign in to Spotify to use this."
        case .noCredentials:
            return "Add a Spotify client ID in Settings to use the Spotify tab."
        case .premiumRequired:
            return "Playback control needs Spotify Premium. Browsing and 30-second previews still work."
        case .insufficientScope:
            return "Spotify needs a fresh sign-in to grant a missing permission. Tap Re-authorize Spotify in the Spotify tab."
        case .noActiveDevice:
            return "No active Spotify device. Open the Spotify app, play something once, then control it here."
        case .http(let code, let message):
            return message ?? "Spotify request failed (HTTP \(code))."
        case .decoding:
            return "Spotify returned data Wiki Native could not read."
        case .network(let message):
            return message
        }
    }
}

/// Spotify Web API client. Playback commands here are the fallback for
/// App Remote; audio always plays in the official Spotify app.
final class SpotifyAPI {
    private let auth: SpotifyAuth
    private let session: URLSession
    private let base = "https://api.spotify.com/v1"

    init(auth: SpotifyAuth) {
        self.auth = auth
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        session = URLSession(configuration: config)
    }

    // MARK: - Catalog / library reads

    func search(query: String) async throws -> (tracks: [SPTrack], albums: [SPAlbum], artists: [SPArtist], playlists: [SPPlaylist]) {
        let response: SPSearchResponse = try await get(
            path: "search",
            query: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "type", value: "track,album,artist,playlist"),
                // Feb 2026: search limit max dropped from 50 to 10.
                URLQueryItem(name: "limit", value: "10")
            ],
            allowBrowseToken: true
        )
        return (
            tracks: (response.tracks?.items ?? []).compactMap(\.track),
            albums: (response.albums?.items ?? []).map(\.album),
            artists: (response.artists?.items ?? []).map(\.artist),
            playlists: (response.playlists?.items ?? []).compactMap { $0?.playlist }
        )
    }

    func currentUser() async throws -> SPUser {
        let response: SPUserItem = try await get(path: "me")
        return response.user
    }

    func myPlaylists() async throws -> [SPPlaylist] {
        let response: SPPage<SPPlaylistItem> = try await get(
            path: "me/playlists",
            query: [URLQueryItem(name: "limit", value: "50")]
        )
        return response.items.map(\.playlist)
    }

    func likedSongs() async throws -> [SPTrack] {
        let response: SPPage<SPSavedTrackItem> = try await get(
            path: "me/tracks",
            query: [URLQueryItem(name: "limit", value: "50")]
        )
        return response.items.compactMap(\.track.track)
    }

    func savedAlbums() async throws -> [SPAlbum] {
        let response: SPPage<SPSavedAlbumItem> = try await get(
            path: "me/albums",
            query: [URLQueryItem(name: "limit", value: "50")]
        )
        return response.items.map(\.album.album)
    }

    func followedArtists() async throws -> [SPArtist] {
        let response: SPFollowedArtistsResponse = try await get(
            path: "me/following",
            query: [
                URLQueryItem(name: "type", value: "artist"),
                URLQueryItem(name: "limit", value: "50")
            ]
        )
        return response.artists.items.map(\.artist)
    }

    func recentlyPlayed() async throws -> [SPTrack] {
        let response: SPPage<SPRecentItem> = try await get(
            path: "me/player/recently-played",
            query: [URLQueryItem(name: "limit", value: "20")]
        )
        var seen = Set<String>()
        return response.items.compactMap(\.track.track).filter { seen.insert($0.id).inserted }
    }

    func playlist(id: String) async throws -> (playlist: SPPlaylist, tracks: [SPTrack]) {
        let response: SPPlaylistDetail = try await get(path: "playlists/\(id)", allowBrowseToken: true)
        let embedded = response.trackItems.compactMap(\.track?.track)
        // Feb 2026: contents come from GET /playlists/{id}/items, and
        // playlists the user does not own return metadata only.
        do {
            var tracks: [SPTrack] = []
            var offset = 0
            for _ in 0..<4 {
                let page: SPPage<SPPlaylistTrackItem> = try await get(
                    path: "playlists/\(id)/items",
                    query: [
                        URLQueryItem(name: "limit", value: "50"),
                        URLQueryItem(name: "offset", value: String(offset))
                    ],
                    allowBrowseToken: true
                )
                tracks.append(contentsOf: page.items.compactMap(\.track?.track))
                offset += page.items.count
                if page.next == nil || page.items.isEmpty { break }
            }
            return (response.playlist, tracks.isEmpty && !embedded.isEmpty ? embedded : tracks)
        } catch {
            if !embedded.isEmpty { return (response.playlist, embedded) }
            if case SpotifyError.http(let code, _) = error, code == 403 {
                throw SpotifyError.http(403, "Spotify only shares the contents of your own playlists with Wiki Native. Play in Spotify still works for this one.")
            }
            throw error
        }
    }

    func album(id: String) async throws -> (album: SPAlbum, tracks: [SPTrack]) {
        let response: SPAlbumDetail = try await get(path: "albums/\(id)", allowBrowseToken: true)
        // Album track items omit album artwork; backfill from the album.
        let album = response.album
        let tracks = response.tracks.items.compactMap { item -> SPTrack? in
            guard var track = item.track else { return nil }
            if track.artworkURL == nil { track.artworkURL = album.artworkURL }
            if track.albumName.isEmpty { track.albumName = album.name }
            if track.albumID == nil { track.albumID = album.id }
            return track
        }
        return (album, tracks)
    }

    func artist(id: String) async throws -> SPArtist {
        let response: SPArtistItem = try await get(path: "artists/\(id)", allowBrowseToken: true)
        return response.artist
    }

    func artistTopTracks(id: String) async throws -> [SPTrack] {
        // Feb 2026 removed GET /artists/{id}/top-tracks. Approximate with
        // a catalog search for the artist, filtered to their own tracks.
        let artist = try await artist(id: id)
        let results = try await search(query: artist.name)
        let own = results.tracks.filter { $0.artistIDs.contains(id) }
        return own.isEmpty ? results.tracks : own
    }

    func artistAlbums(id: String) async throws -> [SPAlbum] {
        let response: SPPage<SPAlbumItem> = try await get(
            path: "artists/\(id)/albums",
            query: [
                URLQueryItem(name: "include_groups", value: "album,single"),
                URLQueryItem(name: "limit", value: "20")
            ],
            allowBrowseToken: true
        )
        return response.items.map(\.album)
    }

    func track(id: String) async throws -> SPTrack {
        let response: SPTrackItem = try await get(path: "tracks/\(id)", allowBrowseToken: true)
        guard let track = response.track else { throw SpotifyError.decoding }
        return track
    }

    // MARK: - Library writes

    func savedTrackIDs(ids: [String]) async throws -> Set<String> {
        guard !ids.isEmpty else { return [] }
        // Feb 2026: per-type contains endpoints unified into /me/library.
        let uris = ids.map { "spotify:track:\($0)" }.joined(separator: ",")
        let response: [Bool] = try await get(
            path: "me/library/contains",
            query: [URLQueryItem(name: "uris", value: uris)]
        )
        var saved = Set<String>()
        for (index, flag) in response.enumerated() where flag && index < ids.count {
            saved.insert(ids[index])
        }
        return saved
    }

    func setTrackSaved(id: String, saved: Bool) async throws {
        // Feb 2026: save/remove unified into /me/library with URIs.
        try await send(
            method: saved ? "PUT" : "DELETE",
            path: "me/library",
            query: [URLQueryItem(name: "uris", value: "spotify:track:\(id)")]
        )
    }

    // MARK: - Player (Web API fallback)

    func devices() async throws -> [SPDevice] {
        let response: SPDevicesResponse = try await get(path: "me/player/devices")
        return response.devices.compactMap(\.device)
    }

    func currentPlayback() async throws -> SPNowPlaying? {
        do {
            let response: SPPlaybackItem = try await get(path: "me/player")
            return response.nowPlaying
        } catch SpotifyError.http(let code, _) where code == 204 {
            return nil
        }
    }

    func queue() async throws -> SPQueue {
        let response: SPQueueItem = try await get(path: "me/player/queue")
        return response.spQueue
    }

    func play(trackURI: String? = nil, contextURI: String? = nil, offsetURI: String? = nil, deviceID: String? = nil) async throws {
        var body: [String: Any] = [:]
        // Spotify rejects uris + context_uri together; with a context the
        // track is selected via offset instead.
        if let trackURI, contextURI == nil { body["uris"] = [trackURI] }
        if let contextURI {
            body["context_uri"] = contextURI
            if let offsetURI { body["offset"] = ["uri": offsetURI] }
        }
        var query: [URLQueryItem] = []
        if let deviceID { query.append(URLQueryItem(name: "device_id", value: deviceID)) }
        try await send(method: "PUT", path: "me/player/play", query: query, jsonBody: body.isEmpty ? nil : body)
    }

    func pause() async throws { try await send(method: "PUT", path: "me/player/pause") }
    func resume() async throws { try await send(method: "PUT", path: "me/player/play") }
    func next() async throws { try await send(method: "POST", path: "me/player/next") }
    func previous() async throws { try await send(method: "POST", path: "me/player/previous") }

    func seek(positionMs: Int) async throws {
        try await send(
            method: "PUT", path: "me/player/seek",
            query: [URLQueryItem(name: "position_ms", value: String(positionMs))]
        )
    }

    func setShuffle(_ on: Bool) async throws {
        try await send(
            method: "PUT", path: "me/player/shuffle",
            query: [URLQueryItem(name: "state", value: on ? "true" : "false")]
        )
    }

    func setRepeat(_ mode: SPRepeatMode) async throws {
        try await send(
            method: "PUT", path: "me/player/repeat",
            query: [URLQueryItem(name: "state", value: mode.rawValue)]
        )
    }

    func addToQueue(uri: String) async throws {
        try await send(
            method: "POST", path: "me/player/queue",
            query: [URLQueryItem(name: "uri", value: uri)]
        )
    }

    // MARK: - Transport

    private func get<T: Decodable>(path: String, query: [URLQueryItem] = [], allowBrowseToken: Bool = false) async throws -> T {
        let data = try await perform(method: "GET", path: path, query: query, jsonBody: nil, allowBrowseToken: allowBrowseToken)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw SpotifyError.decoding
        }
    }

    private func send(method: String, path: String, query: [URLQueryItem] = [], jsonBody: [String: Any]? = nil) async throws {
        _ = try await perform(method: method, path: path, query: query, jsonBody: jsonBody, allowBrowseToken: false)
    }

    private func perform(method: String, path: String, query: [URLQueryItem], jsonBody: [String: Any]?, allowBrowseToken: Bool) async throws -> Data {
        guard await auth.hasClientID else { throw SpotifyError.noCredentials }
        let token: String?
        if allowBrowseToken {
            token = await auth.anyAccessToken()
        } else {
            token = await auth.validAccessToken()
        }
        guard let token else {
            throw allowBrowseToken ? SpotifyError.noCredentials : SpotifyError.notSignedIn
        }

        var components = URLComponents(string: "\(base)/\(path)")!
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw SpotifyError.decoding }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let jsonBody {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: jsonBody)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw SpotifyError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw SpotifyError.decoding }
        if http.statusCode == 204 {
            // Player endpoints return 204 with no body; GET current playback
            // treats this as "nothing playing" via the thrown code below.
            if method == "GET" { throw SpotifyError.http(204, nil) }
            return data
        }
        guard (200...299).contains(http.statusCode) else {
            let body = try? JSONDecoder().decode(SPAPIErrorBody.self, from: data)
            let message = body?.error?.message
            let reason = body?.error?.reason ?? ""
            if http.statusCode == 403 && (message?.localizedCaseInsensitiveContains("insufficient client scope") ?? false) {
                throw SpotifyError.insufficientScope
            }
            if http.statusCode == 403 && (reason == "PREMIUM_REQUIRED" || (message?.localizedCaseInsensitiveContains("premium") ?? false)) {
                throw SpotifyError.premiumRequired
            }
            if http.statusCode == 404 && (reason == "NO_ACTIVE_DEVICE" || path.hasPrefix("me/player")) {
                throw SpotifyError.noActiveDevice
            }
            if http.statusCode == 401 {
                throw SpotifyError.notSignedIn
            }
            throw SpotifyError.http(http.statusCode, message)
        }
        return data
    }
}

// MARK: - Extra wire models

struct SPSavedTrackItem: Decodable {
    var track: SPTrackItem
}

struct SPSavedAlbumItem: Decodable {
    var album: SPAlbumItem
}

struct SPFollowedArtistsResponse: Decodable {
    var artists: SPPage<SPArtistItem>
}

struct SPRecentItem: Decodable {
    var track: SPTrackItem
}

struct SPTopTracksResponse: Decodable {
    var tracks: [SPTrackItem]
}
