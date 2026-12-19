import Foundation

/// Resolves direct YouTube stream URLs through YouTube's internal
/// (Innertube) player API so videos play natively in AVPlayer — no web
/// view, no embedded player page. This is the same route third-party
/// clients use; YouTube can change its checks over time, so resolution
/// tries several client profiles and the UI keeps the official-app
/// handoff as a fallback.
enum YTStream {
    case hls(URL)
    case progressive(URL, quality: String)
    case adaptive(video: URL, audio: URL, quality: String)

    var qualityLabel: String {
        switch self {
        case .hls: return "Adaptive (HLS)"
        case .progressive(_, let quality): return quality
        case .adaptive(_, _, let quality): return quality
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
                name: "IOS",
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
                name: "ANDROID_VR",
                version: "1.60.19",
                userAgent: "com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12L; Quest 3 Build/SQ3A.220605.009.A1) gzip",
                context: [
                    "clientName": "ANDROID_VR",
                    "clientVersion": "1.60.19",
                    "deviceMake": "Oculus",
                    "deviceModel": "Quest 3",
                    "osName": "Android",
                    "osVersion": "12L",
                    "hl": "en",
                    "gl": "US"
                ]
            ),
            ClientProfile(
                name: "TVHTML5_SIMPLY_EMBEDDED_PLAYER",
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

    func resolve(videoID: String) async throws -> YTStream {
        cacheLock.lock()
        if let cached = cache[videoID], cached.expires > Date() {
            cacheLock.unlock()
            return cached.stream
        }
        cacheLock.unlock()

        var lastError: Error = YTStreamError.noStreams
        for client in clients {
            do {
                let stream = try await resolve(videoID: videoID, client: client)
                cacheLock.lock()
                cache[videoID] = (stream, Date().addingTimeInterval(4 * 3600))
                cacheLock.unlock()
                return stream
            } catch {
                lastError = error
            }
        }
        throw lastError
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
        request.setValue(client.name, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.version, forHTTPHeaderField: "X-YouTube-Client-Version")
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
            return .hls(hlsURL)
        }

        let formats = streaming["formats"] as? [[String: Any]] ?? []
        let progressive = formats
            .filter { $0["url"] is String }
            .sorted { Self.height(of: $0) > Self.height(of: $1) }
        if let best = progressive.first(where: { Self.height(of: $0) <= 720 }) ?? progressive.first,
           let urlString = best["url"] as? String, let streamURL = URL(string: urlString) {
            return .progressive(streamURL, quality: best["qualityLabel"] as? String ?? "SD")
        }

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
            .first(where: { Self.height(of: $0) <= 720 }) ?? videoPool.first
        let preferredAudios = audios.filter { ($0["mimeType"] as? String)?.contains("mp4a") == true }
        let audioPool = preferredAudios.isEmpty ? audios : preferredAudios
        let bestAudio = audioPool.sorted {
            (($0["bitrate"] as? NSNumber)?.intValue ?? 0) > (($1["bitrate"] as? NSNumber)?.intValue ?? 0)
        }.first

        if let bestVideo, let bestAudio,
           let videoString = bestVideo["url"] as? String, let videoURL = URL(string: videoString),
           let audioString = bestAudio["url"] as? String, let audioURL = URL(string: audioString) {
            return .adaptive(video: videoURL, audio: audioURL, quality: bestVideo["qualityLabel"] as? String ?? "SD")
        }

        throw YTStreamError.noStreams
    }

    private static func height(of format: [String: Any]) -> Int {
        (format["height"] as? NSNumber)?.intValue ?? 0
    }
}
