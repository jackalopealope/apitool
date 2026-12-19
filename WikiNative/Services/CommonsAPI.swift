import Foundation

/// Native Wikimedia Commons client. JSON API in, SwiftUI views out —
/// images load as native image data, never through a web view.
final class CommonsAPI {
    static let shared = CommonsAPI()

    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.httpAdditionalHeaders = ["User-Agent": WikipediaAPI.userAgent]
        session = URLSession(configuration: config)
    }

    private func apiURL(queryItems: [URLQueryItem]) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "commons.wikimedia.org"
        components.path = "/w/api.php"
        components.queryItems = queryItems + [
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "formatversion", value: "2")
        ]
        return components.url
    }

    private func json(from url: URL) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.setValue(WikipediaAPI.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        do {
            let (body, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                throw APIError.http(http.statusCode)
            }
            data = body
        } catch let error as APIError {
            throw error
        } catch {
            throw APIError.network(error.localizedDescription)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.decoding
        }
        return object
    }

    private var imageInfoItems: [URLQueryItem] {
        [
            URLQueryItem(name: "prop", value: "imageinfo"),
            URLQueryItem(name: "iiprop", value: "url|size|mime|extmetadata"),
            URLQueryItem(name: "iiurlwidth", value: "900")
        ]
    }

    // MARK: - Queries

    func search(query: String) async throws -> [CommonsFile] {
        guard let url = apiURL(queryItems: [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "generator", value: "search"),
            URLQueryItem(name: "gsrsearch", value: query),
            URLQueryItem(name: "gsrnamespace", value: "6"),
            URLQueryItem(name: "gsrlimit", value: "30")
        ] + imageInfoItems) else { return [] }
        return try await files(from: url)
    }

    func file(title: String) async throws -> CommonsFile {
        let normalized = title.hasPrefix("File:") ? title : "File:\(title)"
        guard let url = apiURL(queryItems: [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "titles", value: normalized)
        ] + imageInfoItems) else { throw APIError.decoding }
        let results = try await files(from: url)
        guard let file = results.first else {
            throw APIError.missingArticle(normalized)
        }
        return file
    }

    func featuredPictures(limit: Int = 24) async throws -> [CommonsFile] {
        guard let url = apiURL(queryItems: [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "generator", value: "categorymembers"),
            URLQueryItem(name: "gcmtitle", value: "Category:Featured pictures on Wikimedia Commons"),
            URLQueryItem(name: "gcmtype", value: "file"),
            URLQueryItem(name: "gcmlimit", value: String(limit))
        ] + imageInfoItems) else { return [] }
        return try await files(from: url)
    }

    func randomFiles(limit: Int = 12) async throws -> [CommonsFile] {
        guard let url = apiURL(queryItems: [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "generator", value: "random"),
            URLQueryItem(name: "grnnamespace", value: "6"),
            URLQueryItem(name: "grnlimit", value: String(limit))
        ] + imageInfoItems) else { return [] }
        return try await files(from: url)
    }

    func categoryFiles(category: String, limit: Int = 30) async throws -> [CommonsFile] {
        let title = category.hasPrefix("Category:") ? category : "Category:\(category)"
        guard let url = apiURL(queryItems: [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "generator", value: "categorymembers"),
            URLQueryItem(name: "gcmtitle", value: title),
            URLQueryItem(name: "gcmtype", value: "file"),
            URLQueryItem(name: "gcmlimit", value: String(limit))
        ] + imageInfoItems) else { return [] }
        return try await files(from: url)
    }

    func pictureOfTheDay(date: Date = Date()) async throws -> CommonsFile? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let title = "Template:Potd/\(formatter.string(from: date))"
        guard let url = apiURL(queryItems: [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "titles", value: title),
            URLQueryItem(name: "prop", value: "revisions"),
            URLQueryItem(name: "rvprop", value: "content"),
            URLQueryItem(name: "rvslots", value: "main")
        ]) else { return nil }
        let object = try await json(from: url)
        guard let query = object["query"] as? [String: Any],
              let pages = query["pages"] as? [[String: Any]],
              let page = pages.first,
              let revisions = page["revisions"] as? [[String: Any]],
              let slots = revisions.first?["slots"] as? [String: Any],
              let main = slots["main"] as? [String: Any],
              let content = main["content"] as? String else {
            return nil
        }
        guard let fileName = Self.potdFileName(from: content) else { return nil }
        return try await file(title: fileName)
    }

    private static func potdFileName(from content: String) -> String? {
        // Potd templates hold the file name, sometimes wrapped in markup.
        var text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = text.range(of: "File:") {
            text = String(text[range.upperBound...])
        }
        let stops: [Character] = ["|", "]", "\n", "<"]
        if let stopIndex = text.firstIndex(where: { stops.contains($0) }) {
            text = String(text[..<stopIndex])
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    // MARK: - Parsing

    private func files(from url: URL) async throws -> [CommonsFile] {
        let object = try await json(from: url)
        guard let query = object["query"] as? [String: Any],
              let pages = query["pages"] as? [[String: Any]] else {
            return []
        }
        let sorted = pages.sorted {
            (($0["index"] as? NSNumber)?.intValue ?? 0) < (($1["index"] as? NSNumber)?.intValue ?? 0)
        }
        return sorted.compactMap { Self.parseFile(page: $0) }
    }

    private static func parseFile(page: [String: Any]) -> CommonsFile? {
        guard let title = page["title"] as? String,
              let infos = page["imageinfo"] as? [[String: Any]],
              let info = infos.first,
              let fullURL = info["url"] as? String else {
            return nil
        }
        let mime = info["mime"] as? String
        guard let mime, mime.hasPrefix("image/") else { return nil }
        let metadata = info["extmetadata"] as? [String: Any] ?? [:]
        return CommonsFile(
            title: title,
            previewURL: info["thumburl"] as? String ?? fullURL,
            fullURL: fullURL,
            width: (info["width"] as? NSNumber)?.intValue,
            height: (info["height"] as? NSNumber)?.intValue,
            mime: mime,
            byteSize: (info["size"] as? NSNumber)?.intValue,
            fileDescription: metadataText(metadata["ImageDescription"]),
            author: metadataText(metadata["Artist"]),
            license: metadataText(metadata["LicenseShortName"]),
            licenseURL: metadataText(metadata["LicenseUrl"]),
            dateText: metadataText(metadata["DateTimeOriginal"])
        )
    }

    private static func metadataText(_ value: Any?) -> String? {
        guard let dict = value as? [String: Any],
              let raw = dict["value"] as? String else { return nil }
        let cleaned = HTMLArticleParser.stripTags(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
