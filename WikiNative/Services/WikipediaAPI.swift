import Foundation

enum APIError: LocalizedError {
    case missingArticle(String)
    case http(Int)
    case network(String)
    case decoding

    var errorDescription: String? {
        switch self {
        case .missingArticle(let title):
            return "No article named “\(title)” exists in this Wikipedia edition."
        case .http(let code):
            return "Wikipedia returned HTTP \(code). Try again in a moment."
        case .network(let message):
            return "Network problem: \(message)"
        case .decoding:
            return "Wikipedia sent a response the app could not read."
        }
    }
}

final class WikipediaAPI {
    static let shared = WikipediaAPI()

    static let userAgent = "WikiNative/1.0 (iOS native reader; no web engine; contact: wikinative-local@example.invalid)"

    private let session: URLSession
    private let parser = HTMLArticleParser()

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.httpAdditionalHeaders = ["User-Agent": WikipediaAPI.userAgent]
        session = URLSession(configuration: config)
    }

    // MARK: - Core request

    func data(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue(WikipediaAPI.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                throw APIError.http(http.statusCode)
            }
            return data
        } catch let error as APIError {
            throw error
        } catch {
            throw APIError.network(error.localizedDescription)
        }
    }

    private func apiURL(language: String, queryItems: [URLQueryItem]) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "\(language).wikipedia.org"
        components.path = "/w/api.php"
        components.queryItems = queryItems + [
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "formatversion", value: "2")
        ]
        return components.url
    }

    // MARK: - Search

    func suggestions(query: String, language: String) async throws -> [String] {
        guard let url = apiURL(language: language, queryItems: [
            URLQueryItem(name: "action", value: "opensearch"),
            URLQueryItem(name: "search", value: query),
            URLQueryItem(name: "limit", value: "8"),
            URLQueryItem(name: "namespace", value: "0")
        ]) else { return [] }
        let data = try await data(from: url)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [Any],
              json.count > 1,
              let titles = json[1] as? [String] else {
            return []
        }
        return titles
    }

    func search(query: String, language: String) async throws -> [SearchResultItem] {
        guard let url = apiURL(language: language, queryItems: [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "generator", value: "search"),
            URLQueryItem(name: "gsrsearch", value: query),
            URLQueryItem(name: "gsrnamespace", value: "0"),
            URLQueryItem(name: "gsrlimit", value: "20"),
            URLQueryItem(name: "prop", value: "pageimages|extracts"),
            URLQueryItem(name: "piprop", value: "thumbnail"),
            URLQueryItem(name: "pithumbsize", value: "200"),
            URLQueryItem(name: "exintro", value: "1"),
            URLQueryItem(name: "explaintext", value: "1"),
            URLQueryItem(name: "exsentences", value: "2")
        ]) else { return [] }
        let data = try await data(from: url)
        let decoded: SearchResponse
        do {
            decoded = try JSONDecoder().decode(SearchResponse.self, from: data)
        } catch {
            throw APIError.decoding
        }
        let pages = decoded.query?.pages ?? []
        return pages
            .sorted { ($0.index ?? 0) < ($1.index ?? 0) }
            .map { SearchResultItem(title: $0.title, extract: $0.extract, thumbnailURL: $0.thumbnail?.source) }
    }

    // MARK: - Article

    func fetchArticle(title: String, language: String) async throws -> ParsedArticle {
        guard let url = apiURL(language: language, queryItems: [
            URLQueryItem(name: "action", value: "parse"),
            URLQueryItem(name: "page", value: title),
            URLQueryItem(name: "prop", value: "text|sections|pageprops"),
            URLQueryItem(name: "redirects", value: "1"),
            URLQueryItem(name: "disableeditsection", value: "1"),
            URLQueryItem(name: "disabletoc", value: "1")
        ]) else { throw APIError.decoding }
        let data = try await data(from: url)
        let decoded: ParseResponse
        do {
            decoded = try JSONDecoder().decode(ParseResponse.self, from: data)
        } catch {
            throw APIError.decoding
        }
        if let apiError = decoded.error {
            if apiError.code == "missingtitle" {
                throw APIError.missingArticle(title)
            }
            throw APIError.network(apiError.info ?? "Unknown API error")
        }
        guard let parse = decoded.parse, let html = parse.text else {
            throw APIError.missingArticle(title)
        }
        let isDisambiguation = parse.pageprops?.disambiguation != nil
        let sections = (parse.sections ?? []).map { dto in
            ArticleSection(
                title: HTMLArticleParser.stripTags(dto.line ?? ""),
                anchor: dto.anchor ?? "",
                level: Int(dto.level ?? "2") ?? 2
            )
        }.filter { !$0.anchor.isEmpty }
        var article = try parser.parse(
            html: html,
            title: parse.title ?? title,
            language: language,
            sections: sections,
            isDisambiguation: isDisambiguation
        )
        article.wikidataID = parse.pageprops?.wikibaseItem
        return article
    }

    // MARK: - Random and feed

    func randomTitle(language: String) async throws -> String {
        guard let url = apiURL(language: language, queryItems: [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "list", value: "random"),
            URLQueryItem(name: "rnnamespace", value: "0"),
            URLQueryItem(name: "rnlimit", value: "1")
        ]) else { throw APIError.decoding }
        let data = try await data(from: url)
        let decoded: RandomResponse
        do {
            decoded = try JSONDecoder().decode(RandomResponse.self, from: data)
        } catch {
            throw APIError.decoding
        }
        guard let title = decoded.query?.random?.first?.title else {
            throw APIError.decoding
        }
        return title
    }

    func featured(language: String, date: Date = Date()) async throws -> FeaturedFeed {
        let calendar = Calendar(identifier: .gregorian)
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        let path = String(format: "/feed/v1/wikipedia/%@/featured/%04d/%02d/%02d", language, year, month, day)
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.wikimedia.org"
        components.path = path
        guard let url = components.url else { throw APIError.decoding }
        let data = try await data(from: url)
        do {
            return try JSONDecoder().decode(FeaturedFeed.self, from: data)
        } catch {
            throw APIError.decoding
        }
    }
}

// MARK: - DTOs

private struct SearchResponse: Decodable {
    var query: SearchQuery?
}

private struct SearchQuery: Decodable {
    var pages: [SearchPage]?
}

private struct SearchPage: Decodable {
    var title: String
    var index: Int?
    var extract: String?
    var thumbnail: FeedThumbnail?
}

private struct RandomResponse: Decodable {
    var query: RandomQuery?
}

private struct RandomQuery: Decodable {
    var random: [RandomPage]?
}

private struct RandomPage: Decodable {
    var title: String
}

private struct ParseResponse: Decodable {
    var parse: ParseBody?
    var error: ParseErrorBody?
}

private struct ParseErrorBody: Decodable {
    var code: String?
    var info: String?
}

private struct ParseBody: Decodable {
    var title: String?
    var pageid: Int?
    var text: String?
    var sections: [SectionDTO]?
    var pageprops: PagePropsDTO?
}

private struct SectionDTO: Decodable {
    var line: String?
    var anchor: String?
    var level: String?
}

private struct PagePropsDTO: Decodable {
    var disambiguation: String?
    var pageImageFree: String?
    var wikibaseItem: String?

    enum CodingKeys: String, CodingKey {
        case disambiguation
        case pageImageFree = "page_image_free"
        case wikibaseItem = "wikibase_item"
    }
}
