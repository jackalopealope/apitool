import Foundation

/// Resolves direct YouTube stream URLs through YouTube's internal
/// (Innertube) player API so videos play natively in AVPlayer — no web
/// view, no embedded player page. Client identities track yt-dlp's
/// known-good set: VISIONOS and IOS_PRODUCER currently serve direct
/// URLs with no proof-of-origin token and no JS challenge, while IOS
/// is SABR-only and ANDROID_VR is token-gated past the first minute.
/// The User-Agent that resolved a stream travels with it, because
/// googlevideo refuses URLs fetched under a different identity.
enum YTStream {
    case hls(URL, userAgent: String)
    case progressive(URL, quality: String, userAgent: String)
    case adaptive(video: URL, audio: URL, quality: String, userAgent: String)

    var qualityLabel: String {
        switch self {
        case .hls: return "Adaptive (HLS)"
        case .progressive(_, let quality, _): return quality
        case .adaptive(_, _, let quality, _): return quality
        }
    }

    var userAgent: String {
        switch self {
        case .hls(_, let ua), .progressive(_, _, let ua), .adaptive(_, _, _, let ua):
            return ua
        }
    }

    var probeURL: URL {
        switch self {
        case .hls(let url, _), .progressive(let url, _, _), .adaptive(let url, _, _, _):
            return url
        }
    }
}

enum YTStreamError: LocalizedError {
    case unplayable(String)
    case noStreams
    case network(String)

    var errorDescription: String? {
        switch self {
        case .unplayable(let reason):
            return "YouTube will not serve this video to third-party players: \(reason)"
        case .noStreams:
            return "No playable stream was returned for this video."
        case .network(let message):
            return "Network problem: \(message)"
        }
    }
}

final class YouTubeStreamResolver {
    static let shared = YouTubeStreamResolver()

    private struct ClientProfile {
        var name: String
        var id: String
        var version: String
        var userAgent: String
        var context: [String: Any]
    }

    private let session: URLSession
    private var cache: [String: (stream: YTStream, expires: Date)] = [:]
    private let cacheLock = NSLock()

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        session = URLSession(configuration: config)
    }

    private var clients: [ClientProfile] {
        [
            ClientProfile(
                name: "VISIONOS",
                id: "101",
                version: "1.02",
                userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
                context: [
                    "clientName": "VISIONOS",
                    "clientVersion": "1.02",
                    "deviceMake": "Apple",
                    "deviceModel": "RealityDevice17,1",
                    "osName": "visionOS",
                    "osVersion": "26.5.23O471",
                    "hl": "en",
                    "gl": "US"
                ]
            ),
            ClientProfile(
                name: "IOS_PRODUCER",
                id: "92",
                version: "0.147.945",
                userAgent: "com.google.ios.youtube.producer/0.147.945 (iPhone16,2; U; CPU iOS 17_5_1 like Mac OS X)",
                context: [
                    "clientName": "IOS_PRODUCER",
                    "clientVersion": "0.147.945",
                    "deviceMake": "Apple",
                    "deviceModel": "iPhone16,2",
                    "osName": "iPhone",
                    "osVersion": "17.5.1.21F90",
                    "hl": "en",
                    "gl": "US"
                ]
            ),
            ClientProfile(
                name: "ANDROID_VR",
                id: "28",
                version: "1.65.10",
                userAgent: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; Quest 3 Build/SQ3A.220605.009.A1) gzip",
                context: [
                    "clientName": "ANDROID_VR",
                    "clientVersion": "1.65.10",
                    "deviceMake": "Oculus",
                    "deviceModel": "Quest 3",
                    "osName": "Android",
                    "osVersion": "12L",
                    "hl": "en",
                    "gl": "US"
                ]
            ),
            ClientProfile(
                name: "IOS",
                id: "5",
                version: "19.45.4",
                userAgent: "com.google.ios.youtube/19.45.4 (iPhone16,2; U; CPU iOS 17_5_1 like Mac OS X)",
                context: [
                    "clientName": "IOS",
                    "clientVersion": "19.45.4",
                    "deviceMake": "Apple",
                    "deviceModel": "iPhone16,2",
                    "osName": "iPhone",
                    "osVersion": "17.5.1.21F90",
                    "hl": "en",
                    "gl": "US"
                ]
            ),
            ClientProfile(
                name: "TVHTML5_SIMPLY_EMBEDDED_PLAYER",
                id: "85",
                version: "2.0",
                userAgent: "Mozilla/5.0 (SMART-TV; Linux; Tizen 6.0) AppleWebKit/538.1 (KHTML, like Gecko) Version/6.0 TV Safari/538.1",
                context: [
                    "clientName": "TVHTML5_SIMPLY_EMBEDDED_PLAYER",
                    "clientVersion": "2.0",
                    "hl": "en",
                    "gl": "US"
                ]
            )
        ]
    }

    func invalidate(videoID: String) {
        cacheLock.lock()
        cache.removeValue(forKey: videoID)
        cacheLock.unlock()
    }

    func resolve(videoID: String) async throws -> YTStream {
        cacheLock.lock()
        if let cached = cache[videoID], cached.expires > Date() {
            cacheLock.unlock()
            return cached.stream
        }
        cacheLock.unlock()

        var lastError: Error = YTStreamError.noStreams
        var lastUnplayable: Error?
        for client in clients {
            do {
                let stream = try await resolve(videoID: videoID, client: client)
                try await probe(stream)
                cacheLock.lock()
                cache[videoID] = (stream, Date().addingTimeInterval(2 * 3600))
                cacheLock.unlock()
                return stream
            } catch let error as YTStreamError {
                if case .unplayable = error { lastUnplayable = error }
                lastError = error
            } catch {
                lastError = error
            }
        }
        // A playability refusal (bot check, age gate) explains more than
        // a bare 403 from the last client tried.
        throw lastUnplayable ?? lastError
    }

    /// Confirms googlevideo actually serves the URL under the resolving
    /// client's identity before handing it to AVPlayer.
    private func probe(_ stream: YTStream) async throws {
        var request = URLRequest(url: stream.probeURL)
        request.setValue(stream.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw YTStreamError.noStreams
        }
        guard http.statusCode == 200 || http.statusCode == 206 else {
            throw YTStreamError.network("HTTP \(http.statusCode)")
        }
    }

    private func resolve(videoID: String, client: ClientProfile) async throws -> YTStream {
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else {
            throw YTStreamError.noStreams
        }
        var context: [String: Any] = ["client": client.context]
        if client.name == "TVHTML5_SIMPLY_EMBEDDED_PLAYER" {
            context["thirdParty"] = ["embedUrl": "https://www.youtube.com"]
        }
        let body: [String: Any] = [
            "context": context,
            "videoId": videoID,
            "playbackContext": [
                "contentPlaybackContext": [
                    "html5Preference": "HTML5_PREF_WANTS",
                    "signatureTimestamp": 0
                ]
            ],
            "racyCheckOk": true,
            "contentCheckOk": true
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(client.id, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data
        do {
            let (bodyData, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                throw YTStreamError.network("HTTP \(http.statusCode)")
            }
            data = bodyData
        } catch let error as YTStreamError {
            throw error
        } catch {
            throw YTStreamError.network(error.localizedDescription)
        }

        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw YTStreamError.noStreams
        }

        if let status = object["playabilityStatus"] as? [String: Any],
           let state = status["status"] as? String, state != "OK" {
            let reason = status["reason"] as? String ?? state
            throw YTStreamError.unplayable(reason)
        }

        guard let streaming = object["streamingData"] as? [String: Any] else {
            throw YTStreamError.noStreams
        }

        if let hls = streaming["hlsManifestUrl"] as? String, let hlsURL = URL(string: hls) {
            return .hls(hlsURL, userAgent: client.userAgent)
        }

        let formats = streaming["formats"] as? [[String: Any]] ?? []
        let progressive = formats
            .filter { $0["url"] is String }
            .sorted { Self.height(of: $0) > Self.height(of: $1) }
        let bestProgressive = progressive.first(where: { Self.height(of: $0) <= 720 }) ?? progressive.first

        let adaptive = streaming["adaptiveFormats"] as? [[String: Any]] ?? []
        let videos = adaptive.filter {
            ($0["mimeType"] as? String)?.hasPrefix("video/") == true && $0["url"] is String
        }
        let audios = adaptive.filter {
            ($0["mimeType"] as? String)?.hasPrefix("audio/") == true && $0["url"] is String
        }
        let preferredVideos = videos.filter { ($0["mimeType"] as? String)?.contains("avc1") == true }
        let videoPool = preferredVideos.isEmpty ? videos : preferredVideos
        let bestVideo = videoPool
            .sorted { Self.height(of: $0) > Self.height(of: $1) }
            .first(where: { Self.height(of: $0) <= 1080 }) ?? videoPool.first
        let preferredAudios = audios.filter { ($0["mimeType"] as? String)?.contains("mp4a") == true }
        let audioPool = preferredAudios.isEmpty ? audios : preferredAudios
        let bestAudio = audioPool.sorted {
            (($0["bitrate"] as? NSNumber)?.intValue ?? 0) > (($1["bitrate"] as? NSNumber)?.intValue ?? 0)
        }.first

        // Prefer the merged adaptive pair when it beats the best muxed
        // format (VISIONOS muxed tops out at 360p; adaptive reaches 1080p).
        let progressiveHeight = bestProgressive.map { Self.height(of: $0) } ?? 0
        let adaptiveHeight = bestVideo.map { Self.height(of: $0) } ?? 0
        if adaptiveHeight > progressiveHeight,
           let bestVideo, let bestAudio,
           let videoString = bestVideo["url"] as? String, let videoURL = URL(string: videoString),
           let audioString = bestAudio["url"] as? String, let audioURL = URL(string: audioString) {
            return .adaptive(video: videoURL, audio: audioURL, quality: bestVideo["qualityLabel"] as? String ?? "SD", userAgent: client.userAgent)
        }

        if let bestProgressive,
           let urlString = bestProgressive["url"] as? String, let streamURL = URL(string: urlString) {
            return .progressive(streamURL, quality: bestProgressive["qualityLabel"] as? String ?? "SD", userAgent: client.userAgent)
        }

        if let bestVideo, let bestAudio,
           let videoString = bestVideo["url"] as? String, let videoURL = URL(string: videoString),
           let audioString = bestAudio["url"] as? String, let audioURL = URL(string: audioString) {
            return .adaptive(video: videoURL, audio: audioURL, quality: bestVideo["qualityLabel"] as? String ?? "SD", userAgent: client.userAgent)
        }

        throw YTStreamError.noStreams
    }

    private static func height(of format: [String: Any]) -> Int {
        (format["height"] as? NSNumber)?.intValue ?? 0
    }
}
