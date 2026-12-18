import Foundation
import CryptoKit
import UIKit

enum YouTubeError: LocalizedError {
    case missingAPIKey
    case notSignedIn
    case quotaExceeded
    case commentsDisabled
    case http(Int, String?)
    case decoding
    case network(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Add a YouTube Data API key in Settings to use the YouTube tab."
        case .notSignedIn:
            return "Sign in with the device code in Settings to load account data."
        case .quotaExceeded:
            return "Today's YouTube API quota is used up. Cached results still work; fresh searches resume tomorrow."
        case .commentsDisabled:
            return "Comments are turned off for this video."
        case .http(let code, let message):
            return message ?? "YouTube request failed (HTTP \(code))."
        case .decoding:
            return "YouTube returned data Wiki Native could not read."
        case .network(let message):
            return message
        }
    }
}

/// YouTube Data API v3 client. Quota-aware: search costs 100 units, so
/// searches run on submit only and every response is disk-cached.
/// Daily quota is 10,000 units on a fresh Google Cloud project.
actor YouTubeAPI {
    static let shared = YouTubeAPI()

    private var tokenProvider: (@Sendable () async -> String?)?
    private let session: URLSession
    private let base = "https://www.googleapis.com/youtube/v3"

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        session = URLSession(configuration: config)
    }

    func setTokenProvider(_ provider: @escaping @Sendable () async -> String?) {
        tokenProvider = provider
    }

    var hasAPIKey: Bool { KeychainStore.hasValue(for: .youtubeAPIKey) }

    // MARK: - Public API

    func search(query: String, pageToken: String? = nil) async throws -> (videos: [YTVideoSummary], nextPageToken: String?) {
        var params: [String: String] = [
            "part": "snippet",
            "type": "video",
            "q": query,
            "maxResults": "25",
            "safeSearch": "moderate"
        ]
        if let pageToken { params["pageToken"] = pageToken }
        let response: YTListResponse<YTSearchItem> = try await get(
            path: "search", params: params, quotaCost: 100, cacheTTL: 3600
        )
        let ids = (response.items ?? []).compactMap(\.id.videoId)
        let videos = try await videoSummaries(ids: ids)
        // Preserve search ranking order.
        let byID = Dictionary(uniqueKeysWithValues: videos.map { ($0.id, $0) })
        let ordered = ids.compactMap { byID[$0] }
        return (ordered, response.nextPageToken)
    }

    func videoSummaries(ids: [String]) async throws -> [YTVideoSummary] {
        guard !ids.isEmpty else { return [] }
        let response: YTListResponse<YTVideoItem> = try await get(
            path: "videos",
            params: ["part": "snippet,contentDetails,statistics", "id": ids.joined(separator: ",")],
            quotaCost: 1, cacheTTL: 6 * 3600
        )
        return (response.items ?? []).map(\.summary)
    }

    func videoDetail(id: String) async throws -> YTVideoDetail {
        let response: YTListResponse<YTVideoItem> = try await get(
            path: "videos",
            params: ["part": "snippet,contentDetails,statistics", "id": id],
            quotaCost: 1, cacheTTL: 6 * 3600
        )
        guard let item = response.items?.first else { throw YouTubeError.http(404, "Video not found.") }
        let description = item.snippet?.description ?? ""
        return YTVideoDetail(
            summary: item.summary,
            description: description,
            likeCountText: YTCount.compact(item.statistics?.likeCount),
            commentCountText: YTCount.compact(item.statistics?.commentCount),
            tags: item.snippet?.tags ?? [],
            chapters: YTChapter.parse(description: description)
        )
    }

    func channel(id: String) async throws -> YTChannel {
        let response: YTListResponse<YTChannelItem> = try await get(
            path: "channels",
            params: ["part": "snippet,statistics,contentDetails", "id": id],
            quotaCost: 1, cacheTTL: 12 * 3600
        )
        guard let item = response.items?.first else { throw YouTubeError.http(404, "Channel not found.") }
        return item.channel
    }

    func channelUploads(uploadsPlaylistID: String, pageToken: String? = nil, maxResults: Int = 25) async throws -> (videos: [YTVideoSummary], nextPageToken: String?) {
        var params: [String: String] = [
            "part": "snippet,contentDetails",
            "playlistId": uploadsPlaylistID,
            "maxResults": String(maxResults)
        ]
        if let pageToken { params["pageToken"] = pageToken }
        let response: YTListResponse<YTPlaylistVideoItem> = try await get(
            path: "playlistItems", params: params, quotaCost: 1, cacheTTL: 3600
        )
        let ids = (response.items ?? []).compactMap(\.videoID)
        let videos = try await videoSummaries(ids: ids)
        let byID = Dictionary(uniqueKeysWithValues: videos.map { ($0.id, $0) })
        return (ids.compactMap { byID[$0] }, response.nextPageToken)
    }

    func channelPlaylists(channelID: String, pageToken: String? = nil) async throws -> (playlists: [YTPlaylist], nextPageToken: String?) {
        var params: [String: String] = [
            "part": "snippet,contentDetails",
            "channelId": channelID,
            "maxResults": "25"
        ]
        if let pageToken { params["pageToken"] = pageToken }
        let response: YTListResponse<YTPlaylistItem> = try await get(
            path: "playlists", params: params, quotaCost: 1, cacheTTL: 6 * 3600
        )
        return ((response.items ?? []).map(\.playlist), response.nextPageToken)
    }

    func playlist(id: String) async throws -> YTPlaylist {
        let response: YTListResponse<YTPlaylistItem> = try await get(
            path: "playlists",
            params: ["part": "snippet,contentDetails", "id": id],
            quotaCost: 1, cacheTTL: 6 * 3600
        )
        guard let item = response.items?.first else { throw YouTubeError.http(404, "Playlist not found.") }
        return item.playlist
    }

    func comments(videoID: String, pageToken: String? = nil) async throws -> (comments: [YTComment], nextPageToken: String?) {
        var params: [String: String] = [
            "part": "snippet",
            "videoId": videoID,
            "order": "relevance",
            "maxResults": "20",
            "textFormat": "plainText"
        ]
        if let pageToken { params["pageToken"] = pageToken }
        do {
            let response: YTListResponse<YTCommentThreadItem> = try await get(
                path: "commentThreads", params: params, quotaCost: 1, cacheTTL: 3600
            )
            return ((response.items ?? []).compactMap(\.comment), response.nextPageToken)
        } catch YouTubeError.http(let code, _) where code == 403 {
            throw YouTubeError.commentsDisabled
        }
    }

    // MARK: - Account API (OAuth)

    func myChannel() async throws -> YTChannel {
        let response: YTListResponse<YTChannelItem> = try await get(
            path: "channels",
            params: ["part": "snippet,statistics,contentDetails", "mine": "true"],
            quotaCost: 1, cacheTTL: 3600, requiresAuth: true
        )
        guard let item = response.items?.first else { throw YouTubeError.http(404, "No channel on this account.") }
        return item.channel
    }

    func myPlaylists(pageToken: String? = nil) async throws -> (playlists: [YTPlaylist], nextPageToken: String?) {
        var params: [String: String] = [
            "part": "snippet,contentDetails",
            "mine": "true",
            "maxResults": "25"
        ]
        if let pageToken { params["pageToken"] = pageToken }
        let response: YTListResponse<YTPlaylistItem> = try await get(
            path: "playlists", params: params, quotaCost: 1, cacheTTL: 1800, requiresAuth: true
        )
        return ((response.items ?? []).map(\.playlist), response.nextPageToken)
    }

    /// Subscriptions feed: recent uploads from subscribed channels,
    /// newest first. Capped at 25 channels to stay quota-friendly
    /// (about 2 units per channel: uploads playlist + video details).
    func subscriptionsFeed() async throws -> [YTVideoSummary] {
        let response: YTListResponse<YTSubscriptionItem> = try await get(
            path: "subscriptions",
            params: ["part": "snippet", "mine": "true", "maxResults": "25", "order": "alphabetical"],
            quotaCost: 1, cacheTTL: 1800, requiresAuth: true
        )
        let channelIDs = (response.items ?? []).compactMap(\.channelID)
        guard !channelIDs.isEmpty else { return [] }

        let channelsResponse: YTListResponse<YTChannelItem> = try await get(
            path: "channels",
            params: ["part": "contentDetails", "id": channelIDs.joined(separator: ",")],
            quotaCost: 1, cacheTTL: 12 * 3600, requiresAuth: true
        )
        let uploadPlaylists = (channelsResponse.items ?? []).compactMap(\.contentDetails?.relatedPlaylists?.uploads)

        var allVideos: [YTVideoSummary] = []
        for playlistID in uploadPlaylists {
            if let page = try? await channelUploads(uploadsPlaylistID: playlistID, maxResults: 5) {
                allVideos.append(contentsOf: page.videos)
            }
        }
        allVideos.sort { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
        return Array(allVideos.prefix(50))
    }

    // MARK: - Quota + cache management

    nonisolated static func quotaUsedToday() -> Int {
        let defaults = UserDefaults.standard
        let today = Self.quotaDayString()
        guard defaults.string(forKey: "yt.quota.date") == today else { return 0 }
        return defaults.integer(forKey: "yt.quota.units")
    }

    nonisolated static func clearCache() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("YouTubeCache", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }

    private nonisolated static func quotaDayString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        return formatter.string(from: Date())
    }

    private func recordQuota(cost: Int) {
        let defaults = UserDefaults.standard
        let today = Self.quotaDayString()
        if defaults.string(forKey: "yt.quota.date") != today {
            defaults.set(today, forKey: "yt.quota.date")
            defaults.set(0, forKey: "yt.quota.units")
        }
        defaults.set(defaults.integer(forKey: "yt.quota.units") + cost, forKey: "yt.quota.units")
    }

    private var cacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("YouTubeCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private struct CacheEntry: Codable {
        var fetchedAt: Date
        var payload: Data
    }

    private func cacheKey(path: String, params: [String: String], requiresAuth: Bool) -> String {
        let joined = path + "?" + params.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }.joined(separator: "&")
            + (requiresAuth ? "|auth" : "|public")
        let digest = SHA256.hash(data: Data(joined.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func readCache(key: String, ttl: TimeInterval) -> Data? {
        let file = cacheDirectory.appendingPathComponent(key)
        guard let raw = try? Data(contentsOf: file),
              let entry = try? JSONDecoder().decode(CacheEntry.self, from: raw),
              Date().timeIntervalSince(entry.fetchedAt) < ttl else { return nil }
        return entry.payload
    }

    private func writeCache(key: String, payload: Data) {
        let entry = CacheEntry(fetchedAt: Date(), payload: payload)
        guard let raw = try? JSONEncoder().encode(entry) else { return }
        try? raw.write(to: cacheDirectory.appendingPathComponent(key), options: [.atomic])
    }

    // MARK: - Transport

    private func get<T: Decodable>(
        path: String,
        params: [String: String],
        quotaCost: Int,
        cacheTTL: TimeInterval,
        requiresAuth: Bool = false
    ) async throws -> T {
        let key = cacheKey(path: path, params: params, requiresAuth: requiresAuth)
        if let cached = readCache(key: key, ttl: cacheTTL) {
            if let decoded = try? JSONDecoder().decode(T.self, from: cached) {
                return decoded
            }
        }

        var components = URLComponents(string: "\(base)/\(path)")!
        var queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }

        var request = URLRequest(url: URL(string: "https://www.googleapis.com")!)
        if requiresAuth {
            guard let token = await tokenProvider?() else { throw YouTubeError.notSignedIn }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        } else if let apiKey = KeychainStore.get(.youtubeAPIKey), !apiKey.isEmpty {
            queryItems.append(URLQueryItem(name: "key", value: apiKey))
        } else if let token = await tokenProvider?() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        } else {
            throw YouTubeError.missingAPIKey
        }
        components.queryItems = queryItems
        guard let url = components.url else { throw YouTubeError.decoding }
        request.url = url

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw YouTubeError.network(error.localizedDescription)
        }
        recordQuota(cost: quotaCost)

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let body = try? JSONDecoder().decode(YTAPIErrorBody.self, from: data)
            let reason = body?.error?.errors?.first?.reason ?? ""
            if reason == "quotaExceeded" || reason == "dailyLimitExceeded" {
                throw YouTubeError.quotaExceeded
            }
            if reason == "commentsDisabled" {
                throw YouTubeError.commentsDisabled
            }
            throw YouTubeError.http(http.statusCode, body?.error?.message)
        }

        writeCache(key: key, payload: data)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw YouTubeError.decoding
        }
    }
}

// MARK: - Playback handoff

enum YouTubeHandoff {
    static var isAppInstalled: Bool {
        guard let url = URL(string: "youtube://") else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    /// Opens the video in the YouTube app (universal link), at the given
    /// position. Playback — and its Screen Time counting — stays in the
    /// YouTube app. Wiki Native never plays YouTube streams itself.
    static func open(videoID: String, seconds: Int = 0) {
        var urlString = "https://www.youtube.com/watch?v=\(videoID)"
        if seconds > 0 { urlString += "&t=\(seconds)s" }
        guard let url = URL(string: urlString) else { return }
        UIApplication.shared.open(url)
    }
}
