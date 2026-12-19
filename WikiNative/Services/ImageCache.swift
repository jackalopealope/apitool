import Foundation
import CryptoKit

actor ImageCache {
    static let shared = ImageCache()

    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.httpAdditionalHeaders = ["User-Agent": WikipediaAPI.userAgent]
        session = URLSession(configuration: config)
    }

    static func fileName(for urlString: String) -> String {
        let digest = SHA256.hash(data: Data(urlString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private var cacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("WikiNativeImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func savedDirectory(savedID: UUID) -> URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base
            .appendingPathComponent("SavedImages", isDirectory: true)
            .appendingPathComponent(savedID.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func data(for urlString: String) async throws -> Data {
        let fileURL = cacheDirectory.appendingPathComponent(Self.fileName(for: urlString))
        if let cached = try? Data(contentsOf: fileURL), !cached.isEmpty {
            return cached
        }
        guard let url = URL(string: urlString) else { throw APIError.decoding }
        var request = URLRequest(url: url)
        request.setValue(WikipediaAPI.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw APIError.http(http.statusCode)
        }
        try? data.write(to: fileURL, options: .atomic)
        return data
    }

    /// Downloads every image in the article into the saved-article folder.
    /// Returns total bytes written.
    func saveImages(for article: ParsedArticle, savedID: UUID) async -> Int {
        let dir = savedDirectory(savedID: savedID)
        var total = 0
        for urlString in article.imageURLs {
            if let data = try? await data(for: urlString) {
                let destination = dir.appendingPathComponent(Self.fileName(for: urlString))
                if (try? data.write(to: destination, options: .atomic)) != nil {
                    total += data.count
                }
            }
        }
        return total
    }

    /// Downloads one image into the saved folder for `savedID`.
    /// Returns bytes written (0 on failure).
    func saveImage(urlString: String, savedID: UUID) async -> Int {
        guard let data = try? await data(for: urlString) else { return 0 }
        let destination = savedDirectory(savedID: savedID)
            .appendingPathComponent(Self.fileName(for: urlString))
        if (try? data.write(to: destination, options: .atomic)) != nil {
            return data.count
        }
        return 0
    }

    func savedData(for urlString: String, savedID: UUID) -> Data? {
        let fileURL = savedDirectory(savedID: savedID)
            .appendingPathComponent(Self.fileName(for: urlString))
        return try? Data(contentsOf: fileURL)
    }

    func deleteSavedImages(savedID: UUID) {
        try? FileManager.default.removeItem(at: savedDirectory(savedID: savedID))
    }
}
