import Foundation

// MARK: - View models

struct SPTrack: Identifiable, Hashable {
    let id: String
    var uri: String
    var name: String
    var artistsText: String
    var artistIDs: [String]
    var albumID: String?
    var albumName: String
    var artworkURL: String?
    var durationMs: Int
    var isExplicit: Bool
    var previewURL: String?
    var isPlayable: Bool

    var durationText: String {
        let totalSeconds = durationMs / 1000
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }

    var displayTitle: String {
        isExplicit ? "\(name) [E]" : name
    }
}

struct SPAlbum: Identifiable, Hashable {
    let id: String
    var uri: String
    var name: String
    var artistsText: String
    var artworkURL: String?
    var releaseDate: String?
    var totalTracks: Int?
}

struct SPArtist: Identifiable, Hashable {
    let id: String
    var uri: String
    var name: String
    var artworkURL: String?
    var followersText: String?
    var genres: [String]
}

struct SPPlaylist: Identifiable, Hashable {
    let id: String
    var uri: String
    var name: String
    var ownerName: String
    var artworkURL: String?
    var trackCount: Int?
    var description: String
}

struct SPDevice: Identifiable, Hashable {
    let id: String
    var name: String
    var type: String
    var isActive: Bool
    var isRestricted: Bool
}

struct SPNowPlaying {
    var track: SPTrack?
    var isPlaying: Bool
    var positionMs: Int
    var durationMs: Int
    var isShuffling: Bool
    var repeatMode: SPRepeatMode
    var deviceName: String?
    var contextURI: String?
    var fetchedAt: Date

    var livePositionMs: Int {
        guard isPlaying else { return positionMs }
        let elapsed = Int(Date().timeIntervalSince(fetchedAt) * 1000)
        return min(positionMs + elapsed, durationMs)
    }
}

enum SPRepeatMode: String, CaseIterable {
    case off
    case track
    case context

    var label: String {
        switch self {
        case .off: return "Repeat off"
        case .track: return "Repeat track"
        case .context: return "Repeat all"
        }
    }

    var next: SPRepeatMode {
        switch self {
        case .off: return .context
        case .context: return .track
        case .track: return .off
        }
    }
}

struct SPQueue {
    var currentlyPlaying: SPTrack?
    var upNext: [SPTrack]
}

struct SPUser {
    var id: String
    var displayName: String
    var product: String

    var isPremium: Bool { product == "premium" }
}

// MARK: - API wire models (Spotify Web API)

struct SPPage<Item: Decodable>: Decodable {
    var items: [Item]
    var next: String?
    var total: Int?
}

struct SPSearchResponse: Decodable {
    var tracks: SPPage<SPTrackItem>?
    var albums: SPPage<SPAlbumItem>?
    var artists: SPPage<SPArtistItem>?
    var playlists: SPPage<SPPlaylistItem?>?
}

struct SPImage: Decodable, Hashable {
    var url: String
    var width: Int?
    var height: Int?
}

struct SPSimpleArtist: Decodable, Hashable {
    var id: String?
    var name: String
    var uri: String?
}

struct SPTrackItem: Decodable {
    struct Album: Decodable {
        var id: String?
        var name: String
        var images: [SPImage]?
    }
    var id: String?
    var uri: String
    var name: String
    var artists: [SPSimpleArtist]
    var album: Album?
    var durationMs: Int
    var explicit: Bool
    var previewUrl: String?
    var isPlayable: Bool?

    enum CodingKeys: String, CodingKey {
        case id, uri, name, artists, album, explicit
        case durationMs = "duration_ms"
        case previewUrl = "preview_url"
        case isPlayable = "is_playable"
    }

    var track: SPTrack? {
        guard let id else { return nil }
        return SPTrack(
            id: id,
            uri: uri,
            name: name,
            artistsText: artists.map(\.name).joined(separator: ", "),
            artistIDs: artists.compactMap(\.id),
            albumID: album?.id,
            albumName: album?.name ?? "",
            artworkURL: album?.images?.first?.url,
            durationMs: durationMs,
            isExplicit: explicit,
            previewURL: previewUrl,
            isPlayable: isPlayable ?? true
        )
    }
}

struct SPPlaylistTrackItem: Decodable {
    var track: SPTrackItem?
    var addedAt: String?

    enum CodingKeys: String, CodingKey {
        case track
        case addedAt = "added_at"
    }
}

struct SPAlbumItem: Decodable {
    var id: String
    var uri: String
    var name: String
    var artists: [SPSimpleArtist]
    var images: [SPImage]?
    var releaseDate: String?
    var totalTracks: Int?

    enum CodingKeys: String, CodingKey {
        case id, uri, name, artists, images
        case releaseDate = "release_date"
        case totalTracks = "total_tracks"
    }

    var album: SPAlbum {
        SPAlbum(
            id: id,
            uri: uri,
            name: name,
            artistsText: artists.map(\.name).joined(separator: ", "),
            artworkURL: images?.first?.url,
            releaseDate: releaseDate,
            totalTracks: totalTracks
        )
    }
}

struct SPAlbumDetail: Decodable {
    var id: String
    var uri: String
    var name: String
    var artists: [SPSimpleArtist]
    var images: [SPImage]?
    var releaseDate: String?
    var totalTracks: Int?
    var tracks: SPPage<SPTrackItem>

    enum CodingKeys: String, CodingKey {
        case id, uri, name, artists, images, tracks
        case releaseDate = "release_date"
        case totalTracks = "total_tracks"
    }

    var album: SPAlbum {
        SPAlbum(
            id: id,
            uri: uri,
            name: name,
            artistsText: artists.map(\.name).joined(separator: ", "),
            artworkURL: images?.first?.url,
            releaseDate: releaseDate,
            totalTracks: totalTracks
        )
    }
}

struct SPArtistItem: Decodable {
    struct Followers: Decodable { var total: Int? }
    var id: String
    var uri: String
    var name: String
    var images: [SPImage]?
    var followers: Followers?
    var genres: [String]?

    var artist: SPArtist {
        SPArtist(
            id: id,
            uri: uri,
            name: name,
            artworkURL: images?.first?.url,
            followersText: followers?.total.map { $0.formatted(.number.notation(.compactName)) },
            genres: genres ?? []
        )
    }
}

struct SPPlaylistItem: Decodable {
    struct Owner: Decodable { var displayName: String? }
    struct TracksRef: Decodable { var total: Int? }
    var id: String
    var uri: String
    var name: String
    var description: String?
    var images: [SPImage]?
    var owner: Owner?
    var tracks: TracksRef?

    var playlist: SPPlaylist {
        SPPlaylist(
            id: id,
            uri: uri,
            name: name,
            ownerName: owner?.displayName ?? "",
            artworkURL: images?.first?.url,
            trackCount: tracks?.total,
            description: description ?? ""
        )
    }
}

struct SPPlaylistDetail: Decodable {
    struct Owner: Decodable { var displayName: String? }
    struct TracksPage: Decodable {
        var items: [SPPlaylistTrackItem]
        var next: String?
        var total: Int?
    }
    var id: String
    var uri: String
    var name: String
    var description: String?
    var images: [SPImage]?
    var owner: Owner?
    var tracks: TracksPage

    var playlist: SPPlaylist {
        SPPlaylist(
            id: id,
            uri: uri,
            name: name,
            ownerName: owner?.displayName ?? "",
            artworkURL: images?.first?.url,
            trackCount: tracks.total,
            description: description ?? ""
        )
    }
}

struct SPUserItem: Decodable {
    var id: String
    var displayName: String?
    var product: String?

    enum CodingKeys: String, CodingKey {
        case id, product
        case displayName = "display_name"
    }

    var user: SPUser {
        SPUser(id: id, displayName: displayName ?? id, product: product ?? "free")
    }
}

struct SPDeviceItem: Decodable {
    var id: String?
    var name: String
    var type: String
    var isActive: Bool
    var isRestricted: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, type
        case isActive = "is_active"
        case isRestricted = "is_restricted"
    }

    var device: SPDevice? {
        guard let id else { return nil }
        return SPDevice(id: id, name: name, type: type, isActive: isActive, isRestricted: isRestricted)
    }
}

struct SPDevicesResponse: Decodable {
    var devices: [SPDeviceItem]
}

struct SPPlaybackItem: Decodable {
    struct Context: Decodable { var uri: String? }
    var device: SPDeviceItem?
    var isPlaying: Bool
    var progressMs: Int?
    var item: SPTrackItem?
    var shuffleState: Bool?
    var repeatState: String?
    var context: Context?

    enum CodingKeys: String, CodingKey {
        case device, item, context
        case isPlaying = "is_playing"
        case progressMs = "progress_ms"
        case shuffleState = "shuffle_state"
        case repeatState = "repeat_state"
    }

    var nowPlaying: SPNowPlaying {
        SPNowPlaying(
            track: item?.track,
            isPlaying: isPlaying,
            positionMs: progressMs ?? 0,
            durationMs: item?.durationMs ?? 0,
            isShuffling: shuffleState ?? false,
            repeatMode: SPRepeatMode(rawValue: repeatState ?? "off") ?? .off,
            deviceName: device?.name,
            contextURI: context?.uri,
            fetchedAt: Date()
        )
    }
}

struct SPQueueItem: Decodable {
    var currentlyPlaying: SPTrackItem?
    var queue: [SPTrackItem]

    enum CodingKeys: String, CodingKey {
        case queue
        case currentlyPlaying = "currently_playing"
    }

    var spQueue: SPQueue {
        SPQueue(
            currentlyPlaying: currentlyPlaying?.track,
            upNext: queue.compactMap(\.track)
        )
    }
}

struct SPTokenResponse: Decodable {
    var accessToken: String
    var tokenType: String?
    var expiresIn: Int
    var refreshToken: String?
    var scope: String?

    enum CodingKeys: String, CodingKey {
        case scope
        case accessToken = "access_token"
        case tokenType = "token_type"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
    }
}

struct SPAPIErrorBody: Decodable {
    struct ErrorDetail: Decodable {
        var status: Int?
        var message: String?
        var reason: String?
    }
    var error: ErrorDetail?
}
