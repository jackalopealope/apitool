import Foundation

struct TextRun: Codable, Hashable {
    var text: String
    var linkTitle: String?
    var externalURL: String?
    var anchor: String?
    var isBold: Bool = false
    var isItalic: Bool = false
    var isReference: Bool = false

    var isLink: Bool {
        linkTitle != nil || externalURL != nil || anchor != nil
    }
}

struct KeyValuePair: Codable, Hashable {
    var key: String
    var value: String
}

enum BlockKind: String, Codable {
    case paragraph
    case heading
    case list
    case quote
    case image
    case keyValue
    case table
    case hatnote
    case references
    case disambiguationItem
}

struct ArticleBlock: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var kind: BlockKind
    var runs: [TextRun] = []
    var level: Int = 0
    var anchor: String?
    var imageURL: String?
    var caption: [TextRun] = []
    var items: [[TextRun]] = []
    var ordered: Bool = false
    var pairs: [KeyValuePair] = []
    var rows: [[String]] = []
    var referenceAnchors: [String] = []

    var plainText: String {
        runs.map(\.text).joined()
    }

    var scrollID: String {
        anchor ?? id.uuidString
    }
}

struct ArticleSection: Codable, Hashable, Identifiable {
    var title: String
    var anchor: String
    var level: Int

    var id: String { anchor }
}

struct ParsedArticle: Codable, Hashable {
    var title: String
    var displayTitle: String
    var language: String
    var blocks: [ArticleBlock]
    var sections: [ArticleSection]
    var leadImageURL: String?
    var isDisambiguation: Bool
    var sourceURL: String
    /// Wikidata item ID (Q…) for this article, when the page has one.
    var wikidataID: String? = nil

    var imageURLs: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for block in blocks {
            if let url = block.imageURL, !seen.contains(url) {
                seen.insert(url)
                result.append(url)
            }
        }
        return result
    }

    var previewText: String {
        for block in blocks where block.kind == .paragraph {
            let text = block.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                return String(text.prefix(220))
            }
        }
        return ""
    }
}
