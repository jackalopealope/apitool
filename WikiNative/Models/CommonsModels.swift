import Foundation

struct CommonsFile: Codable, Hashable, Identifiable {
    /// Full title including the File: prefix.
    var title: String
    /// Thumbnail/preview URL (about 900 px wide) used for display and offline saves.
    var previewURL: String
    /// Original file URL.
    var fullURL: String
    var width: Int?
    var height: Int?
    var mime: String?
    var byteSize: Int?
    var fileDescription: String?
    var author: String?
    var license: String?
    var licenseURL: String?
    var dateText: String?

    var id: String { title }

    var displayTitle: String {
        title.hasPrefix("File:") ? String(title.dropFirst(5)) : title
    }

    var dimensionsText: String? {
        guard let width, let height else { return nil }
        return "\(width) × \(height)"
    }

    var sizeText: String? {
        guard let byteSize else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(byteSize), countStyle: .file)
    }

    static func filePathURLString(fileName: String, width: Int) -> String {
        let underscored = fileName.replacingOccurrences(of: " ", with: "_")
        let encoded = underscored.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? underscored
        return "https://commons.wikimedia.org/wiki/Special:FilePath/\(encoded)?width=\(width)"
    }
}
