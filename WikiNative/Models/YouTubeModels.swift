import Foundation

// MARK: - View models

struct YTVideoSummary: Identifiable, Hashable {
    let id: String
    var title: String
    var channelID: String
    var channelTitle: String
    var thumbnailURL: String?
    var publishedAt: Date?
    var durationText: String?
    var viewCountText: String?

    var publishedText: String? {
        guard let publishedAt else { return nil }
        return publishedAt.formatted(date: .abbreviated, time: .omitted)
    }
}

struct YTChapter: Identifiable, Hashable {
    let id = UUID()
    var seconds: Int
    var title: String

    var timestampText: String {
        YTTime.format(seconds: seconds)
    }

    /// Parses chapter/timestamp lines out of a video description.
    /// Returns chapters only when the description follows YouTube's
    /// chapter rules (first timestamp 0:00, at least three entries);
    /// otherwise returns every timestamp found, so they can still be
    /// offered as seek points.
    static func parse(description: String) -> [YTChapter] {
        let pattern = #"(?m)^[ \t]*(?:\[(\d{1,2}:\d{2}(?::\d{2})?)\]|(\d{1,2}:\d{2}(?::\d{2})?))[ \t]*[-–—:.]?[ \t]*(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsText = description as NSString
        let matches = regex.matches(in: description, range: NSRange(location: 0, length: nsText.length))

        var chapters: [YTChapter] = []
        for match in matches {
            let stampRange = match.range(at: 1).location != NSNotFound ? match.range(at: 1) : match.range(at: 2)
            guard stampRange.location != NSNotFound, match.range(at: 3).location != NSNotFound else { continue }
            let stamp = nsText.substring(with: stampRange)
            let rawTitle = nsText.substring(with: match.range(at: 3))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let seconds = YTTime.parseTimestamp(stamp), !rawTitle.isEmpty else { continue }
            // Skip bare links and URL-only lines.
            if rawTitle.hasPrefix("http://") || rawTitle.hasPrefix("https://") { continue }
            chapters.append(YTChapter(seconds: seconds, title: rawTitle))
        }

        chapters.sort { $0.seconds < $1.seconds }
        // Dedupe identical timestamps, keep first title.
        var seen = Set<Int>()
        chapters = chapters.filter { seen.insert($0.seconds).inserted }
        return chapters
    }

    static func hasProperChapters(_ chapters: [YTChapter]) -> Bool {
        chapters.count >= 3 && chapters.first?.seconds == 0
    }
}

struct YTVideoDetail: Identifiable {
    var summary: YTVideoSummary
    var description: String
    var likeCountText: String?
    var commentCountText: String?
    var tags: [String]
    var chapters: [YTChapter]

    var id: String { summary.id }
}

struct YTChannel: Identifiable, Hashable {
    let id: String
    var title: String
    var description: String
    var thumbnailURL: String?
    var subscriberCountText: String?
    var videoCountText: String?
    var uploadsPlaylistID: String?
    var customURL: String?
}

struct YTPlaylist: Identifiable, Hashable {
    let id: String
    var title: String
    var description: String
    var channelID: String
    var channelTitle: String
    var thumbnailURL: String?
    var itemCount: Int?
}

struct YTComment: Identifiable {
    let id: String
    var author: String
    var authorAvatarURL: String?
    var text: String
    var likeCountText: String?
    var publishedText: String?
    var replyCount: Int
}

// MARK: - Time helpers

enum YTTime {
    static func parseTimestamp(_ stamp: String) -> Int? {
        let parts = stamp.split(separator: ":").compactMap { Int($0) }
        switch parts.count {
        case 2: return parts[0] * 60 + parts[1]
        case 3: return parts[0] * 3600 + parts[1] * 60 + parts[2]
        default: return nil
        }
    }

    static func format(seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// ISO-8601 duration (PT1H2M3S) -> "1:02:03"
    static func formatISO8601Duration(_ iso: String) -> String? {
        guard iso.hasPrefix("PT") else { return nil }
        var seconds = 0
        var number = ""
        var sawAny = false
        for char in iso.dropFirst(2) {
            if char.isNumber {
                number.append(char)
            } else {
                guard let value = Int(number) else { return nil }
                number = ""
                sawAny = true
                switch char {
                case "H": seconds += value * 3600
                case "M": seconds += value * 60
                case "S": seconds += value
                default: return nil
                }
            }
        }
        return sawAny ? format(seconds: seconds) : nil
    }
}

enum YTCount {
    static func compact(_ raw: String?) -> String? {
        guard let raw, let value = Int(raw) else { return nil }
        return value.formatted(.number.notation(.compactName))
    }
}

// MARK: - API wire models (YouTube Data API v3)

struct YTListResponse<Item: Decodable>: Decodable {
    var items: [Item]?
    var nextPageToken: String?
}

struct YTSearchItem: Decodable {
    struct ID: Decodable {
        var videoId: String?
        var channelId: String?
        var playlistId: String?
    }
    var id: ID
    var snippet: YTSnippet?
}

struct YTSnippet: Decodable {
    struct Thumbnails: Decodable {
        struct Thumb: Decodable { var url: String? }
        var `default`: Thumb?
        var medium: Thumb?
        var high: Thumb?
        var standard: Thumb?
        var maxres: Thumb?

        var bestURL: String? {
            maxres?.url ?? standard?.url ?? high?.url ?? medium?.url ?? `default`?.url
        }
    }

    var title: String?
    var description: String?
    var channelId: String?
    var channelTitle: String?
    var publishedAt: String?
    var thumbnails: Thumbnails?
    var tags: [String]?
    var resourceId: ResourceID?

    struct ResourceID: Decodable {
        var videoId: String?
        var channelId: String?
        var playlistId: String?
    }

    var publishedDate: Date? {
        guard let publishedAt else { return nil }
        return ISO8601DateFormatter().date(from: publishedAt)
    }
}

struct YTVideoItem: Decodable {
    struct ContentDetails: Decodable { var duration: String? }
    struct Statistics: Decodable {
        var viewCount: String?
        var likeCount: String?
        var commentCount: String?
    }
    var id: String
    var snippet: YTSnippet?
    var contentDetails: ContentDetails?
    var statistics: Statistics?

    var summary: YTVideoSummary {
        YTVideoSummary(
            id: id,
            title: snippet?.title ?? "Untitled video",
            channelID: snippet?.channelId ?? "",
            channelTitle: snippet?.channelTitle ?? "",
            thumbnailURL: snippet?.thumbnails?.bestURL,
            publishedAt: snippet?.publishedDate,
            durationText: contentDetails?.duration.flatMap(YTTime.formatISO8601Duration),
            viewCountText: YTCount.compact(statistics?.viewCount)
        )
    }
}

struct YTChannelItem: Decodable {
    struct Statistics: Decodable {
        var subscriberCount: String?
        var videoCount: String?
        var hiddenSubscriberCount: Bool?
    }
    struct ContentDetails: Decodable {
        struct RelatedPlaylists: Decodable { var uploads: String? }
        var relatedPlaylists: RelatedPlaylists?
    }
    var id: String
    var snippet: YTSnippet?
    var statistics: Statistics?
    var contentDetails: ContentDetails?

    var channel: YTChannel {
        YTChannel(
            id: id,
            title: snippet?.title ?? "Channel",
            description: snippet?.description ?? "",
            thumbnailURL: snippet?.thumbnails?.bestURL,
            subscriberCountText: (statistics?.hiddenSubscriberCount == true)
                ? nil : YTCount.compact(statistics?.subscriberCount),
            videoCountText: YTCount.compact(statistics?.videoCount),
            uploadsPlaylistID: contentDetails?.relatedPlaylists?.uploads,
            customURL: nil
        )
    }
}

struct YTPlaylistItem: Decodable {
    struct ContentDetails: Decodable { var itemCount: Int? }
    var id: String
    var snippet: YTSnippet?
    var contentDetails: ContentDetails?

    var playlist: YTPlaylist {
        YTPlaylist(
            id: id,
            title: snippet?.title ?? "Playlist",
            description: snippet?.description ?? "",
            channelID: snippet?.channelId ?? "",
            channelTitle: snippet?.channelTitle ?? "",
            thumbnailURL: snippet?.thumbnails?.bestURL,
            itemCount: contentDetails?.itemCount
        )
    }
}

struct YTPlaylistVideoItem: Decodable {
    struct ContentDetails: Decodable { var videoId: String? }
    var snippet: YTSnippet?
    var contentDetails: ContentDetails?

    var videoID: String? {
        contentDetails?.videoId ?? snippet?.resourceId?.videoId
    }
}

struct YTSubscriptionItem: Decodable {
    var snippet: YTSnippet?

    var channelID: String? { snippet?.resourceId?.channelId }
    var channelTitle: String { snippet?.title ?? "Channel" }
    var thumbnailURL: String? { snippet?.thumbnails?.bestURL }
}

struct YTCommentThreadItem: Decodable {
    struct Snippet: Decodable {
        struct TopLevelComment: Decodable {
            struct CommentSnippet: Decodable {
                var authorDisplayName: String?
                var authorProfileImageUrl: String?
                var textDisplay: String?
                var textOriginal: String?
                var likeCount: Int?
                var publishedAt: String?
            }
            var id: String
            var snippet: CommentSnippet?
        }
        var topLevelComment: TopLevelComment?
        var totalReplyCount: Int?
    }
    var id: String
    var snippet: Snippet?

    var comment: YTComment? {
        guard let top = snippet?.topLevelComment, let s = top.snippet else { return nil }
        let published = s.publishedAt.flatMap { ISO8601DateFormatter().date(from: $0) }
        return YTComment(
            id: top.id,
            author: s.authorDisplayName ?? "Unknown",
            authorAvatarURL: s.authorProfileImageUrl,
            text: s.textOriginal ?? s.textDisplay ?? "",
            likeCountText: s.likeCount.map { $0.formatted(.number.notation(.compactName)) },
            publishedText: published?.formatted(date: .abbreviated, time: .omitted),
            replyCount: snippet?.totalReplyCount ?? 0
        )
    }
}

struct YTAPIErrorBody: Decodable {
    struct ErrorDetail: Decodable {
        struct Item: Decodable {
            var reason: String?
            var message: String?
        }
        var code: Int?
        var message: String?
        var errors: [Item]?
    }
    var error: ErrorDetail?
}
