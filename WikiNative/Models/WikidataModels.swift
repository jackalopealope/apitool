import Foundation

struct WDSearchResult: Identifiable, Hashable {
    var id: String
    var label: String
    var entityDescription: String?
}

struct WDValue: Codable, Hashable, Identifiable {
    enum Kind: String, Codable {
        case entity
        case commonsMedia
        case text
        case url
        case coordinate
        case other
    }

    var kind: Kind
    var displayText: String
    /// For `.entity`: the QID. For `.commonsMedia`: the Commons file name.
    var target: String?

    var id: String { "\(kind.rawValue)|\(displayText)|\(target ?? "")" }
}

struct WDClaimGroup: Codable, Hashable, Identifiable {
    var propertyID: String
    var propertyLabel: String
    var values: [WDValue]

    var id: String { propertyID }
}

struct WDSitelink: Codable, Hashable, Identifiable {
    var site: String
    var title: String

    var id: String { site }

    /// Language code for `*wiki` sites (enwiki -> en). Nil for Commons and others.
    var languageCode: String? {
        guard site.hasSuffix("wiki"), site != "commonswiki", site != "wikidatawiki" else { return nil }
        let code = String(site.dropLast(4))
        return code.isEmpty ? nil : code
    }

    var displayName: String {
        if site == "commonswiki" { return "Wikimedia Commons" }
        if let code = languageCode {
            return "\(WikiLanguage.name(for: code)) Wikipedia"
        }
        return site
    }
}

struct WDEntity: Codable, Hashable, Identifiable {
    var id: String
    var label: String
    var entityDescription: String?
    var aliases: [String] = []
    var claimGroups: [WDClaimGroup] = []
    var sitelinks: [WDSitelink] = []
    /// P18 image file name on Commons, when present.
    var imageFileName: String?
    /// P373 Commons category, when present.
    var commonsCategory: String?

    var imageURLString: String? {
        guard let imageFileName else { return nil }
        return CommonsFile.filePathURLString(fileName: imageFileName, width: 900)
    }

    var englishSitelink: WDSitelink? {
        sitelinks.first { $0.site == "enwiki" }
    }
}
