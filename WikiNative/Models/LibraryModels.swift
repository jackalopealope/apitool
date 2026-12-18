import Foundation
import SwiftData

@Model
final class Bookmark {
    @Attribute(.unique) var id: UUID
    var title: String
    var language: String
    var createdAt: Date

    init(title: String, language: String) {
        self.id = UUID()
        self.title = title
        self.language = language
        self.createdAt = Date()
    }
}

@Model
final class HistoryEntry {
    @Attribute(.unique) var id: UUID
    var title: String
    var language: String
    var visitedAt: Date

    init(title: String, language: String) {
        self.id = UUID()
        self.title = title
        self.language = language
        self.visitedAt = Date()
    }
}

@Model
final class SavedArticle {
    @Attribute(.unique) var id: UUID
    var title: String
    var language: String
    var savedAt: Date
    var snapshotData: Data
    var byteSize: Int
    var imageCount: Int

    init(article: ParsedArticle, snapshotData: Data, byteSize: Int, imageCount: Int) {
        self.id = UUID()
        self.title = article.title
        self.language = article.language
        self.savedAt = Date()
        self.snapshotData = snapshotData
        self.byteSize = byteSize
        self.imageCount = imageCount
    }

    var parsedArticle: ParsedArticle? {
        try? JSONDecoder().decode(ParsedArticle.self, from: snapshotData)
    }

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: Int64(byteSize), countStyle: .file)
    }

    var savedDateText: String {
        savedAt.formatted(date: .abbreviated, time: .shortened)
    }
}
