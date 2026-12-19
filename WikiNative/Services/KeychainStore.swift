import Foundation
import Security

/// Minimal Keychain wrapper for API keys and OAuth tokens.
/// All secrets (YouTube API key, OAuth client IDs/secrets, access and
/// refresh tokens) live here — never in UserDefaults or source code.
enum KeychainStore {
    private static let service = "com.wikinative.browser"

    enum Key: String {
        case youtubeAPIKey = "youtube.apiKey"
        case youtubeOAuthClientID = "youtube.oauthClientID"
        case youtubeOAuthClientSecret = "youtube.oauthClientSecret"
        case youtubeAccessToken = "youtube.accessToken"
        case youtubeRefreshToken = "youtube.refreshToken"
        case youtubeTokenExpiry = "youtube.tokenExpiry"

        case spotifyClientID = "spotify.clientID"
        case spotifyClientSecret = "spotify.clientSecret"
        case spotifyAccessToken = "spotify.accessToken"
        case spotifyRefreshToken = "spotify.refreshToken"
        case spotifyTokenExpiry = "spotify.tokenExpiry"
        case spotifyBrowseToken = "spotify.browseToken"
        case spotifyBrowseTokenExpiry = "spotify.browseTokenExpiry"
        case spotifyGrantedScopes = "spotify.grantedScopes"

        case rule34UserID = "rule34.userID"
        case rule34APIKey = "rule34.apiKey"
    }

    static func set(_ value: String?, for key: Key) {
        guard let value, !value.isEmpty else {
            delete(key)
            return
        }
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    static func get(_ key: Key) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ key: Key) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func hasValue(for key: Key) -> Bool {
        guard let value = get(key) else { return false }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Token expiry helpers (epoch seconds stored as text)

    static func setExpiry(_ date: Date, for key: Key) {
        set(String(date.timeIntervalSince1970), for: key)
    }

    static func expiry(for key: Key) -> Date? {
        guard let raw = get(key), let seconds = Double(raw) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    static func isTokenValid(accessKey: Key, expiryKey: Key, leeway: TimeInterval = 60) -> Bool {
        guard hasValue(for: accessKey), let expiry = expiry(for: expiryKey) else { return false }
        return expiry.timeIntervalSinceNow > leeway
    }
}
