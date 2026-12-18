import Foundation

/// Google OAuth 2.0 device-code flow (TVs and Limited Input devices).
/// The app shows a short code; Jack enters it at google.com/device on
/// any device. No browser surface ever appears inside Wiki Native.
/// The device flow supports the youtube.readonly scope.
@MainActor
final class YouTubeAuth: ObservableObject {
    enum FlowState: Equatable {
        case idle
        case waiting(userCode: String, verificationURL: String, expiresAt: Date)
        case failed(String)
    }

    @Published private(set) var isSignedIn: Bool = false
    @Published private(set) var flowState: FlowState = .idle
    @Published private(set) var channelTitle: String?

    private var pollingTask: Task<Void, Never>?

    static let scope = "https://www.googleapis.com/auth/youtube.readonly"

    init() {
        isSignedIn = KeychainStore.hasValue(for: .youtubeRefreshToken)
            || KeychainStore.isTokenValid(accessKey: .youtubeAccessToken, expiryKey: .youtubeTokenExpiry)
    }

    var hasClientID: Bool { KeychainStore.hasValue(for: .youtubeOAuthClientID) }
    var hasClientSecret: Bool { KeychainStore.hasValue(for: .youtubeOAuthClientSecret) }

    func refreshSignedInState() {
        isSignedIn = KeychainStore.hasValue(for: .youtubeRefreshToken)
            || KeychainStore.isTokenValid(accessKey: .youtubeAccessToken, expiryKey: .youtubeTokenExpiry)
    }

    // MARK: - Device flow

    func startDeviceFlow() {
        pollingTask?.cancel()
        flowState = .idle
        pollingTask = Task { await runDeviceFlow() }
    }

    func cancelDeviceFlow() {
        pollingTask?.cancel()
        pollingTask = nil
        if case .waiting = flowState { flowState = .idle }
    }

    private func runDeviceFlow() async {
        guard let clientID = KeychainStore.get(.youtubeOAuthClientID), !clientID.isEmpty else {
            flowState = .failed("Add your Google OAuth client ID in Settings first.")
            return
        }
        do {
            let code = try await requestDeviceCode(clientID: clientID)
            flowState = .waiting(
                userCode: code.userCode,
                verificationURL: code.verificationURL,
                expiresAt: Date().addingTimeInterval(TimeInterval(code.expiresIn))
            )
            try await pollForToken(
                clientID: clientID,
                deviceCode: code.deviceCode,
                interval: max(code.interval, 5),
                expiresIn: code.expiresIn
            )
            flowState = .idle
            refreshSignedInState()
        } catch is CancellationError {
            flowState = .idle
        } catch {
            flowState = .failed(error.localizedDescription)
        }
    }

    private struct DeviceCodeResponse: Decodable {
        var deviceCode: String
        var userCode: String
        var verificationUrl: String
        var expiresIn: Int
        var interval: Int

        enum CodingKeys: String, CodingKey {
            case deviceCode = "device_code"
            case userCode = "user_code"
            case verificationUrl = "verification_url"
            case expiresIn = "expires_in"
            case interval
        }

        var verificationURL: String { verificationUrl }
    }

    private struct TokenResponse: Decodable {
        var accessToken: String
        var expiresIn: Int
        var refreshToken: String?
        var tokenType: String?
        var scope: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case expiresIn = "expires_in"
            case refreshToken = "refresh_token"
            case tokenType = "token_type"
            case scope
        }
    }

    private struct TokenErrorResponse: Decodable {
        var error: String?
        var errorDescription: String?

        enum CodingKeys: String, CodingKey {
            case error
            case errorDescription = "error_description"
        }
    }

    private func requestDeviceCode(clientID: String) async throws -> DeviceCodeResponse {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/device/code")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formBody([
            "client_id": clientID,
            "scope": Self.scope
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        try checkHTTP(response, data: data)
        return try JSONDecoder().decode(DeviceCodeResponse.self, from: data)
    }

    private func pollForToken(clientID: String, deviceCode: String, interval: Int, expiresIn: Int) async throws {
        let deadline = Date().addingTimeInterval(TimeInterval(expiresIn))
        var waitSeconds = interval
        while Date() < deadline {
            try await Task.sleep(nanoseconds: UInt64(waitSeconds) * 1_000_000_000)
            var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var fields = [
                "client_id": clientID,
                "device_code": deviceCode,
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code"
            ]
            if let secret = KeychainStore.get(.youtubeOAuthClientSecret), !secret.isEmpty {
                fields["client_secret"] = secret
            }
            request.httpBody = formBody(fields)
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                let token = try JSONDecoder().decode(TokenResponse.self, from: data)
                store(token)
                return
            }
            let tokenError = try? JSONDecoder().decode(TokenErrorResponse.self, from: data)
            switch tokenError?.error {
            case "authorization_pending":
                continue
            case "slow_down":
                waitSeconds += 5
                continue
            case "expired_token":
                throw YouTubeAuthError.codeExpired
            case "access_denied":
                throw YouTubeAuthError.denied
            default:
                throw YouTubeAuthError.tokenFailed(tokenError?.errorDescription ?? tokenError?.error ?? "Unknown error")
            }
        }
        throw YouTubeAuthError.codeExpired
    }

    // MARK: - Tokens

    private func store(_ token: TokenResponse) {
        KeychainStore.set(token.accessToken, for: .youtubeAccessToken)
        KeychainStore.setExpiry(Date().addingTimeInterval(TimeInterval(token.expiresIn)), for: .youtubeTokenExpiry)
        if let refresh = token.refreshToken {
            KeychainStore.set(refresh, for: .youtubeRefreshToken)
        }
    }

    /// Returns a valid access token, refreshing first when needed.
    func validAccessToken() async -> String? {
        if KeychainStore.isTokenValid(accessKey: .youtubeAccessToken, expiryKey: .youtubeTokenExpiry) {
            return KeychainStore.get(.youtubeAccessToken)
        }
        guard let refresh = KeychainStore.get(.youtubeRefreshToken),
              let clientID = KeychainStore.get(.youtubeOAuthClientID) else {
            return nil
        }
        do {
            var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var fields = [
                "client_id": clientID,
                "refresh_token": refresh,
                "grant_type": "refresh_token"
            ]
            if let secret = KeychainStore.get(.youtubeOAuthClientSecret), !secret.isEmpty {
                fields["client_secret"] = secret
            }
            request.httpBody = formBody(fields)
            let (data, response) = try await URLSession.shared.data(for: request)
            try checkHTTP(response, data: data)
            let token = try JSONDecoder().decode(TokenResponse.self, from: data)
            store(token)
            refreshSignedInState()
            return token.accessToken
        } catch {
            return nil
        }
    }

    func signOut() {
        pollingTask?.cancel()
        pollingTask = nil
        KeychainStore.delete(.youtubeAccessToken)
        KeychainStore.delete(.youtubeRefreshToken)
        KeychainStore.delete(.youtubeTokenExpiry)
        channelTitle = nil
        flowState = .idle
        refreshSignedInState()
    }

    func setChannelTitle(_ title: String?) {
        channelTitle = title
    }

    // MARK: - Helpers

    private func formBody(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = fields
            .sorted { $0.key < $1.key }
            .map { key, value in
                let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
                return "\(key)=\(encoded)"
            }
            .joined(separator: "&")
        return Data(body.utf8)
    }

    private func checkHTTP(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200...299).contains(http.statusCode) else {
            let tokenError = try? JSONDecoder().decode(TokenErrorResponse.self, from: data)
            throw YouTubeAuthError.tokenFailed(
                tokenError?.errorDescription ?? tokenError?.error ?? "HTTP \(http.statusCode)"
            )
        }
    }
}

enum YouTubeAuthError: LocalizedError {
    case codeExpired
    case denied
    case tokenFailed(String)

    var errorDescription: String? {
        switch self {
        case .codeExpired:
            return "The sign-in code expired. Start again to get a fresh code."
        case .denied:
            return "Sign-in was denied on the Google page."
        case .tokenFailed(let message):
            return "Google sign-in failed: \(message)"
        }
    }
}
