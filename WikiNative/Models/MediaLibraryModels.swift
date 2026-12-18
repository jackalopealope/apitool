import Foundation
import SwiftData

/// A YouTube video saved to the local Watch Later list.
/// This is device-local only — it never touches the YouTube account.
@Model
final class YTWatchLater {
    @Attribute(.unique) var id: UUID
    @Attribute(.unique) var videoID: String
    var title: String
    var channelID: String
    var channelTitle: String
    var thumbnailURL: String?
    var durationText: String?
    var addedAt: Date

    init(video: YTVideoSummary) {
        self.id = UUID()
        self.videoID = video.id
        self.title = video.title
        self.channelID = video.channelID
        self.channelTitle = video.channelTitle
        self.thumbnailURL = video.thumbnailURL
        self.durationText = video.durationText
        self.addedAt = Date()
    }
}

/// Local YouTube watch history. Recorded when playback is handed off
/// to the YouTube app (and when a chapter is tapped).
@Model
final class YTWatchHistory {
    @Attribute(.unique) var id: UUID
    @Attribute(.unique) var videoID: String
    var title: String
    var channelID: String
    var channelTitle: String
    var thumbnailURL: String?
    var durationText: String?
    var watchedAt: Date
    var lastPositionSeconds: Int

    init(video: YTVideoSummary, positionSeconds: Int = 0) {
        self.id = UUID()
        self.videoID = video.id
        self.title = video.title
        self.channelID = video.channelID
        self.channelTitle = video.channelTitle
        self.thumbnailURL = video.thumbnailURL
        self.durationText = video.durationText
        self.watchedAt = Date()
        self.lastPositionSeconds = positionSeconds
    }

    var summary: YTVideoSummary {
        YTVideoSummary(
            id: videoID,
            title: title,
            channelID: channelID,
            channelTitle: channelTitle,
            thumbnailURL: thumbnailURL,
            publishedAt: nil,
            durationText: durationText,
            viewCountText: nil
        )
    }
}
