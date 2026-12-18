import Foundation

struct SearchResultItem: Identifiable, Hashable {
    var title: String
    var extract: String?
    var thumbnailURL: String?

    var id: String { title }
}

struct FeaturedFeed: Decodable {
    var tfa: FeedArticle?
    var onthisday: [OnThisDayItem]?
}

struct FeedArticle: Decodable, Identifiable {
    var titles: FeedTitles?
    var extract: String?
    var thumbnail: FeedThumbnail?
    var contentURLs: FeedContentURLs?

    var id: String { titles?.normalized ?? UUID().uuidString }
    var displayTitle: String { titles?.normalized ?? "Untitled" }

    enum CodingKeys: String, CodingKey {
        case titles
        case extract
        case thumbnail
        case contentURLs = "content_urls"
    }
}

struct FeedTitles: Decodable {
    var normalized: String?
    var display: String?
}

struct FeedThumbnail: Decodable {
    var source: String?
    var width: Int?
    var height: Int?
}

struct FeedContentURLs: Decodable {
    var desktop: FeedPageURL?
}

struct FeedPageURL: Decodable {
    var page: String?
}

struct OnThisDayItem: Decodable, Identifiable {
    var text: String?
    var year: Int?
    var pages: [FeedArticle]?

    var id: String { "\(year ?? 0)-\(text ?? "")" }
}
