import Foundation

/// Native Wikidata client. All responses are JSON from the Wikidata API,
/// rendered with SwiftUI views — no web engine anywhere.
final class WikidataAPI {
    static let shared = WikidataAPI()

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
        components.host = "www.wikidata.org"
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

    // MARK: - Search

    func search(query: String) async throws -> [WDSearchResult] {
        guard let url = apiURL(queryItems: [
            URLQueryItem(name: "action", value: "wbsearchentities"),
            URLQueryItem(name: "search", value: query),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "uselang", value: "en"),
            URLQueryItem(name: "type", value: "item"),
            URLQueryItem(name: "limit", value: "20")
        ]) else { return [] }
        let object = try await json(from: url)
        let results = object["search"] as? [[String: Any]] ?? []
        return results.compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            return WDSearchResult(
                id: id,
                label: item["label"] as? String ?? id,
                entityDescription: item["description"] as? String
            )
        }
    }

    func randomEntityID() async throws -> String {
        guard let url = apiURL(queryItems: [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "list", value: "random"),
            URLQueryItem(name: "rnnamespace", value: "0"),
            URLQueryItem(name: "rnlimit", value: "1")
        ]) else { throw APIError.decoding }
        let object = try await json(from: url)
        let query = object["query"] as? [String: Any]
        let random = query?["random"] as? [[String: Any]]
        guard let title = random?.first?["title"] as? String else {
            throw APIError.decoding
        }
        return title
    }

    // MARK: - Entity

    func fetchEntity(id: String) async throws -> WDEntity {
        guard let url = apiURL(queryItems: [
            URLQueryItem(name: "action", value: "wbgetentities"),
            URLQueryItem(name: "ids", value: id),
            URLQueryItem(name: "props", value: "labels|descriptions|aliases|claims|sitelinks"),
            URLQueryItem(name: "languages", value: "en")
        ]) else { throw APIError.decoding }
        let object = try await json(from: url)
        guard let entities = object["entities"] as? [String: Any],
              let raw = entities[id] as? [String: Any],
              raw["missing"] == nil else {
            throw APIError.missingArticle(id)
        }

        let label = languageValue(raw["labels"]) ?? id
        let description = languageValue(raw["descriptions"])
        var aliases: [String] = []
        if let aliasDict = raw["aliases"] as? [String: Any],
           let english = aliasDict["en"] as? [[String: Any]] {
            aliases = english.compactMap { $0["value"] as? String }
        }

        // First pass: collect every ID whose label we need (properties,
        // item values, quantity units).
        let claims = raw["claims"] as? [String: Any] ?? [:]
        var idsToResolve = Set<String>()
        for (propertyID, value) in claims {
            idsToResolve.insert(propertyID)
            for claim in value as? [[String: Any]] ?? [] {
                if let itemID = Self.itemID(from: claim) {
                    idsToResolve.insert(itemID)
                }
                if let unitID = Self.unitID(from: claim) {
                    idsToResolve.insert(unitID)
                }
            }
        }
        let labels = try await fetchLabels(ids: Array(idsToResolve))

        var groups: [WDClaimGroup] = []
        var imageFileName: String?
        var commonsCategory: String?
        for propertyID in claims.keys.sorted(by: Self.propertySort) {
            let claimList = claims[propertyID] as? [[String: Any]] ?? []
            var values: [WDValue] = []
            for claim in claimList {
                if (claim["rank"] as? String) == "deprecated" { continue }
                guard let value = Self.formatValue(claim: claim, labels: labels) else { continue }
                values.append(value)
                if propertyID == "P18", imageFileName == nil, value.kind == .commonsMedia {
                    imageFileName = value.target
                }
                if propertyID == "P373", commonsCategory == nil {
                    commonsCategory = value.displayText
                }
            }
            if !values.isEmpty {
                groups.append(WDClaimGroup(
                    propertyID: propertyID,
                    propertyLabel: labels[propertyID] ?? propertyID,
                    values: values
                ))
            }
        }

        var sitelinks: [WDSitelink] = []
        if let linkDict = raw["sitelinks"] as? [String: Any] {
            for (site, value) in linkDict {
                if let link = value as? [String: Any], let title = link["title"] as? String {
                    sitelinks.append(WDSitelink(site: site, title: title))
                }
            }
        }
        sitelinks.sort {
            if $0.site == "enwiki" { return true }
            if $1.site == "enwiki" { return false }
            return $0.displayName < $1.displayName
        }

        return WDEntity(
            id: id,
            label: label,
            entityDescription: description,
            aliases: aliases,
            claimGroups: groups,
            sitelinks: sitelinks,
            imageFileName: imageFileName,
            commonsCategory: commonsCategory
        )
    }

    private func languageValue(_ value: Any?) -> String? {
        guard let dict = value as? [String: Any],
              let english = dict["en"] as? [String: Any] else { return nil }
        return english["value"] as? String
    }

    private func fetchLabels(ids: [String]) async throws -> [String: String] {
        var labels: [String: String] = [:]
        let chunks = stride(from: 0, to: ids.count, by: 50).map {
            Array(ids[$0..<min($0 + 50, ids.count)])
        }
        for chunk in chunks where !chunk.isEmpty {
            guard let url = apiURL(queryItems: [
                URLQueryItem(name: "action", value: "wbgetentities"),
                URLQueryItem(name: "ids", value: chunk.joined(separator: "|")),
                URLQueryItem(name: "props", value: "labels"),
                URLQueryItem(name: "languages", value: "en")
            ]) else { continue }
            let object = try await json(from: url)
            guard let entities = object["entities"] as? [String: Any] else { continue }
            for (entityID, value) in entities {
                if let raw = value as? [String: Any], let label = languageValue(raw["labels"]) {
                    labels[entityID] = label
                }
            }
        }
        return labels
    }

    // MARK: - Value formatting

    private static func propertySort(_ a: String, _ b: String) -> Bool {
        let aNumber = Int(a.dropFirst()) ?? Int.max
        let bNumber = Int(b.dropFirst()) ?? Int.max
        return aNumber < bNumber
    }

    private static func mainsnak(_ claim: [String: Any]) -> [String: Any]? {
        claim["mainsnak"] as? [String: Any]
    }

    private static func datavalue(_ claim: [String: Any]) -> (value: Any, type: String)? {
        guard let snak = mainsnak(claim),
              let datavalue = snak["datavalue"] as? [String: Any],
              let value = datavalue["value"],
              let type = datavalue["type"] as? String else { return nil }
        return (value, type)
    }

    private static func itemID(from claim: [String: Any]) -> String? {
        guard let (value, type) = datavalue(claim), type == "wikibase-entityid",
              let dict = value as? [String: Any] else { return nil }
        return dict["id"] as? String
    }

    private static func unitID(from claim: [String: Any]) -> String? {
        guard let (value, type) = datavalue(claim), type == "quantity",
              let dict = value as? [String: Any],
              let unit = dict["unit"] as? String,
              let last = unit.split(separator: "/").last,
              last.hasPrefix("Q") else { return nil }
        return String(last)
    }

    private static func formatValue(claim: [String: Any], labels: [String: String]) -> WDValue? {
        guard let snak = mainsnak(claim) else { return nil }
        if (snak["snaktype"] as? String) == "novalue" {
            return WDValue(kind: .text, displayText: "No value", target: nil)
        }
        if (snak["snaktype"] as? String) == "somevalue" {
            return WDValue(kind: .text, displayText: "Unknown value", target: nil)
        }
        guard let (value, type) = datavalue(claim) else { return nil }
        let datatype = snak["datatype"] as? String ?? ""

        switch type {
        case "wikibase-entityid":
            guard let dict = value as? [String: Any], let id = dict["id"] as? String else { return nil }
            return WDValue(kind: .entity, displayText: labels[id] ?? id, target: id)
        case "string":
            guard let text = value as? String else { return nil }
            if datatype == "commonsMedia" {
                return WDValue(kind: .commonsMedia, displayText: text, target: text)
            }
            if datatype == "url" {
                return WDValue(kind: .url, displayText: text, target: text)
            }
            return WDValue(kind: .text, displayText: text, target: nil)
        case "monolingualtext":
            guard let dict = value as? [String: Any], let text = dict["text"] as? String else { return nil }
            return WDValue(kind: .text, displayText: text, target: nil)
        case "time":
            guard let dict = value as? [String: Any], let time = dict["time"] as? String else { return nil }
            let precision = (dict["precision"] as? NSNumber)?.intValue ?? 11
            return WDValue(kind: .text, displayText: formatTime(time, precision: precision), target: nil)
        case "quantity":
            guard let dict = value as? [String: Any], let amount = dict["amount"] as? String else { return nil }
            var text = formatAmount(amount)
            if let unitID = unitID(from: claim), let unitLabel = labels[unitID] {
                text += " \(unitLabel)"
            }
            return WDValue(kind: .text, displayText: text, target: nil)
        case "globecoordinate":
            guard let dict = value as? [String: Any],
                  let latitude = (dict["latitude"] as? NSNumber)?.doubleValue,
                  let longitude = (dict["longitude"] as? NSNumber)?.doubleValue else { return nil }
            let text = String(format: "%.5f, %.5f", latitude, longitude)
            return WDValue(kind: .coordinate, displayText: text, target: text)
        default:
            if let text = value as? String {
                return WDValue(kind: .other, displayText: text, target: nil)
            }
            return WDValue(kind: .other, displayText: datatype.isEmpty ? type : datatype, target: nil)
        }
    }

    private static func formatAmount(_ amount: String) -> String {
        var text = amount
        if text.hasPrefix("+") { text = String(text.dropFirst()) }
        if let number = Double(text) {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 6
            return formatter.string(from: NSNumber(value: number)) ?? text
        }
        return text
    }

    private static func formatTime(_ time: String, precision: Int) -> String {
        // Wikidata times look like +2026-12-18T00:00:00Z (negative for BCE).
        var body = time
        var isBCE = false
        if body.hasPrefix("+") {
            body = String(body.dropFirst())
        } else if body.hasPrefix("-") {
            isBCE = true
            body = String(body.dropFirst())
        }
        let parts = body.split(separator: "-")
        guard let yearPart = parts.first, let year = Int(yearPart) else { return time }
        let monthNames = ["January", "February", "March", "April", "May", "June",
                          "July", "August", "September", "October", "November", "December"]
        var result: String
        switch precision {
        case ..<8:
            result = "\(year)"
        case 8, 9:
            result = "\(year)"
        case 10:
            if parts.count > 1, let month = Int(parts[1]), (1...12).contains(month) {
                result = "\(monthNames[month - 1]) \(year)"
            } else {
                result = "\(year)"
            }
        default:
            if parts.count > 2, let month = Int(parts[1]), (1...12).contains(month),
               let day = Int(parts[2].prefix(2)) {
                result = "\(monthNames[month - 1]) \(day), \(year)"
            } else {
                result = "\(year)"
            }
        }
        if isBCE { result += " BCE" }
        return result
    }
}
