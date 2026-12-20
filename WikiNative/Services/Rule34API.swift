import Foundation

enum Rule34Error: LocalizedError {
    case missingCredentials
    case http(Int, String?)
    case decoding
    case network(String)

    var errorDescription: String? {
        switch self {
        case .missingCredentials:
            return "Add your Rule34.xxx user ID and API key in Settings to search."
        case .http(let code, let message):
            return message ?? "Rule34.xxx request failed (HTTP \(code))."
        case .decoding:
            return "Rule34.xxx returned data this version of Wiki Native could not read."
        case .network(let message):
            return message
        }
    }
}

struct R34Post: Decodable, Identifiable, Hashable {
    let id: Int
    let file_url: String?
    let sample_url: String?
    let preview_url: String?
    let width: Int?
    let height: Int?
    let score: Int?
    let rating: String?
    let tags: String?

    var imageURL: URL? {
        [sample_url, file_url, preview_url].compactMap { $0 }.compactMap(URL.init(string:)).first
    }

    var dimensions: String {
        guard let width, let height else { return "Dimensions unavailable" }
        return "\(width) × \(height)"
    }

    var tagList: [String] {
        (tags ?? "").split(separator: " ").map(String.init)
    }

    private enum CodingKeys: String, CodingKey {
        case id, file_url, sample_url, preview_url, width, height, score, rating, tags
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let intID = try? values.decode(Int.self, forKey: .id) {
            id = intID
        } else if let stringID = try? values.decode(String.self, forKey: .id), let parsed = Int(stringID) {
            id = parsed
        } else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: values, debugDescription: "Invalid post ID")
        }
        file_url = try? values.decode(String.self, forKey: .file_url)
        sample_url = try? values.decode(String.self, forKey: .sample_url)
        preview_url = try? values.decode(String.self, forKey: .preview_url)
        width = try? values.decode(Int.self, forKey: .width)
        height = try? values.decode(Int.self, forKey: .height)
        score = try? values.decode(Int.self, forKey: .score)
        rating = try? values.decode(String.self, forKey: .rating)
        tags = try? values.decode(String.self, forKey: .tags)
    }
}

struct R34TagSuggestion: Decodable, Identifiable, Hashable {
    let label: String
    let value: String
    let type: String?

    var id: String { value }
}

actor Rule34API {
    static let shared = Rule34API()
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        session = URLSession(configuration: config)
    }

    func autocomplete(query: String) async throws -> [R34TagSuggestion] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var components = URLComponents(string: "https://api.rule34.xxx/autocomplete.php")!
        components.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        guard let url = components.url else { throw Rule34Error.decoding }

        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("WikiNative/1.2 (iOS)", forHTTPHeaderField: "User-Agent")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Rule34Error.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw Rule34Error.decoding }
        guard (200...299).contains(http.statusCode) else {
            throw Rule34Error.http(http.statusCode, String(data: data, encoding: .utf8))
        }
        do {
            return try JSONDecoder().decode([R34TagSuggestion].self, from: data)
        } catch {
            throw Rule34Error.decoding
        }
    }

    func search(tags: String, blacklist: String = "", page: Int = 0, limit: Int = 50) async throws -> [R34Post] {
        guard let apiKey = KeychainStore.get(.rule34APIKey), !apiKey.isEmpty,
              let userID = KeychainStore.get(.rule34UserID), !userID.isEmpty else {
            throw Rule34Error.missingCredentials
        }

        var components = URLComponents(string: "https://api.rule34.xxx/index.php")!
        // Apply the saved account blacklist to every request and always exclude AI-tagged posts.
        let requestedTags = tags.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init)
        let blacklistedTags = blacklist.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init)
        var searchTerms = requestedTags
        for tag in blacklistedTags where !tag.isEmpty {
            let exclusion = tag.hasPrefix("-") ? tag : "-\(tag)"
            if !searchTerms.contains(where: { $0.caseInsensitiveCompare(exclusion) == .orderedSame }) {
                searchTerms.append(exclusion)
            }
        }
        if !searchTerms.contains(where: { $0.caseInsensitiveCompare("-ai_generated") == .orderedSame }) {
            searchTerms.append("-ai_generated")
        }

        components.queryItems = [
            URLQueryItem(name: "page", value: "dapi"),
            URLQueryItem(name: "s", value: "post"),
            URLQueryItem(name: "q", value: "index"),
            URLQueryItem(name: "json", value: "1"),
            URLQueryItem(name: "limit", value: String(min(max(limit, 1), 100))),
            URLQueryItem(name: "pid", value: String(max(0, page))),
            URLQueryItem(name: "tags", value: searchTerms.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "user_id", value: userID)
        ]
        guard let url = components.url else { throw Rule34Error.decoding }

        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("WikiNative/1.2 (iOS)", forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Rule34Error.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw Rule34Error.decoding }
        guard (200...299).contains(http.statusCode) else {
            throw Rule34Error.http(http.statusCode, String(data: data, encoding: .utf8))
        }
        do {
            return try JSONDecoder().decode([R34Post].self, from: data)
        } catch {
            throw Rule34Error.decoding
        }
    }
}
