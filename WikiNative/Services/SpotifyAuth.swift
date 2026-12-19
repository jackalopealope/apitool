import Foundation
import AuthenticationServices
import CryptoKit
import Security
import UIKit

/// Spotify sign-in via OAuth Authorization Code with PKCE, presented in
/// Apple's system auth sheet (ASWebAuthenticationSession). This is the
/// one browser surface in Wiki Native and it exists for login only —
/// Spotify requires a web-based authorization page. Tokens live in the
/// Keychain and refresh automatically.
@MainActor
final class SpotifyAuth: NSObject, ObservableObject {
    @Published private(set) var isSignedIn: Bool = false
    @Published private(set) var currentUser: SPUser?
    @Published private(set) var isSigningIn = false
    @Published var lastError: String?

    static let redirectURI = "wikinative://spotify-callback"
    static let callbackScheme = "wikinative"

    static let scopes = [
        "app-remote-control",
        "user-read-playback-state",
        "user-modify-playback-state",
        "user-read-currently-playing",
        "user-read-recently-played",
        "playlist-read-private",
        "playlist-read-collaborative",
        "user-library-read",
        "user-library-modify",
        "user-follow-read",
        "user-read-private"
    ]

    /// True when the stored grant covers every scope this build needs.
    /// Tokens granted before user-follow-read was added report false so
    /// the UI can offer a one-tap re-authorize instead of a raw 403.
    var hasCurrentScopes: Bool {
        guard let granted = KeychainStore.get(.spotifyGrantedScopes) else { return false }
        let grantedSet = Set(granted.split(separator: " ").map(String.init))
        return Set(Self.scopes).isSubset(of: grantedSet)
    }

    private var authSession: ASWebAuthenticationSession?

    override init() {
        super.init()
        isSignedIn = KeychainStore.hasValue(for: .spotifyRefreshToken)
            || KeychainStore.isTokenValid(accessKey: .spotifyAccessToken, expiryKey: .spotifyTokenExpiry)
    }

    var hasClientID: Bool { KeychainStore.hasValue(for: .spotifyClientID) }
    var hasBrowseCredentials: Bool {
        hasClientID && KeychainStore.hasValue(for: .spotifyClientSecret)
    }

    func refreshSignedInState() {
        isSignedIn = KeychainStore.hasValue(for: .spotifyRefreshToken)
            || KeychainStore.isTokenValid(accessKey: .spotifyAccessToken, expiryKey: .spotifyTokenExpiry)
        if !isSignedIn { currentUser = nil }
    }

    func setCurrentUser(_ user: SPUser?) {
        currentUser = user
    }

    // MARK: - PKCE sign-in

    func signIn() {
        guard let clientID = KeychainStore.get(.spotifyClientID), !clientID.isEmpty else {
            lastError = "Add your Spotify client ID in Settings first."
            return
        }
        let verifier = Self.makeCodeVerifier()
        let challenge = Self.codeChallenge(for: verifier)
        let state = UUID().uuidString

        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "scope", value: Self.scopes.joined(separator: " ")),
            URLQueryItem(name: "show_dialog", value: "true"),
            URLQueryItem(name: "state", value: state)
        ]
        guard let url = components.url else { return }

        isSigningIn = true
        lastError = nil
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: Self.callbackScheme) { [weak self] callbackURL, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSigningIn = false
                if let error {
                    if let authError = error as? ASWebAuthenticationSessionError, authError.code == .canceledLogin {
                        return
                    }
                    self.lastError = error.localizedDescription
                    return
                }
                guard let callbackURL,
                      let items = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems else {
                    self.lastError = "Spotify sign-in returned no code."
                    return
                }
                let returnedState = items.first(where: { $0.name == "state" })?.value
                guard returnedState == state else {
                    self.lastError = "Spotify sign-in state mismatch. Try again."
                    return
                }
                if let errorValue = items.first(where: { $0.name == "error" })?.value {
                    self.lastError = "Spotify sign-in was denied (\(errorValue))."
                    return
                }
                guard let code = items.first(where: { $0.name == "code" })?.value else {
                    self.lastError = "Spotify sign-in returned no code."
                    return
                }
                await self.exchangeCode(code, verifier: verifier, clientID: clientID)
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        authSession = session
        session.start()
    }

    private func exchangeCode(_ code: String, verifier: String, clientID: String) async {
        do {
            let token = try await tokenRequest(fields: [
                "grant_type": "authorization_code",
                "code": code,
                "redirect_uri": Self.redirectURI,
                "client_id": clientID,
                "code_verifier": verifier
            ])
            store(token)
            refreshSignedInState()
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Tokens

    private func store(_ token: SPTokenResponse) {
        KeychainStore.set(token.accessToken, for: .spotifyAccessToken)
        KeychainStore.setExpiry(Date().addingTimeInterval(TimeInterval(token.expiresIn)), for: .spotifyTokenExpiry)
        if let refresh = token.refreshToken {
            KeychainStore.set(refresh, for: .spotifyRefreshToken)
        }
        if let scope = token.scope {
            KeychainStore.set(scope, for: .spotifyGrantedScopes)
        }
    }

    /// User access token for Web API + App Remote. Refreshes when needed.
    func validAccessToken() async -> String? {
        if KeychainStore.isTokenValid(accessKey: .spotifyAccessToken, expiryKey: .spotifyTokenExpiry) {
            return KeychainStore.get(.spotifyAccessToken)
        }
        guard let refresh = KeychainStore.get(.spotifyRefreshToken),
              let clientID = KeychainStore.get(.spotifyClientID) else {
            return nil
        }
        do {
            let token = try await tokenRequest(fields: [
                "grant_type": "refresh_token",
                "refresh_token": refresh,
                "client_id": clientID
            ])
            store(token)
            refreshSignedInState()
            return token.accessToken
        } catch {
            return nil
        }
    }

    /// App-only token for browse mode (client credentials). Used for
    /// public search and 30-second previews when not signed in.
    func browseAccessToken() async -> String? {
        if KeychainStore.isTokenValid(accessKey: .spotifyBrowseToken, expiryKey: .spotifyBrowseTokenExpiry) {
            return KeychainStore.get(.spotifyBrowseToken)
        }
        guard let clientID = KeychainStore.get(.spotifyClientID),
              let secret = KeychainStore.get(.spotifyClientSecret) else {
            return nil
        }
        do {
            let basic = Data("\(clientID):\(secret)".utf8).base64EncodedString()
            let token = try await tokenRequest(
                fields: ["grant_type": "client_credentials"],
                authorization: "Basic \(basic)"
            )
            KeychainStore.set(token.accessToken, for: .spotifyBrowseToken)
            KeychainStore.setExpiry(
                Date().addingTimeInterval(TimeInterval(token.expiresIn)),
                for: .spotifyBrowseTokenExpiry
            )
            return token.accessToken
        } catch {
            return nil
        }
    }

    /// Best available token: user token when signed in, browse token otherwise.
    func anyAccessToken() async -> String? {
        if let user = await validAccessToken() { return user }
        return await browseAccessToken()
    }

    func signOut() {
        KeychainStore.delete(.spotifyAccessToken)
        KeychainStore.delete(.spotifyRefreshToken)
        KeychainStore.delete(.spotifyTokenExpiry)
        KeychainStore.delete(.spotifyGrantedScopes)
        currentUser = nil
        refreshSignedInState()
    }

    // MARK: - Helpers

    private func tokenRequest(fields: [String: String], authorization: String? = nil) async throws -> SPTokenResponse {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        if let authorization {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        request.httpBody = Self.formBody(fields)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw SpotifyAuthError.tokenFailed(code)
        }
        return try JSONDecoder().decode(SPTokenResponse.self, from: data)
    }

    static func formBody(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = fields
            .sorted { $0.key < $1.key }
            .map { key, value in
                "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
            }
            .joined(separator: "&")
        return Data(body.utf8)
    }

    static func makeCodeVerifier() -> String {
        let characters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var bytes = [UInt8](repeating: 0, count: 64)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return String(bytes.map { characters[Int($0) % characters.count] })
    }

    static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

extension SpotifyAuth: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        // ASWebAuthenticationSession invokes this on the main thread.
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
            return window ?? ASPresentationAnchor()
        }
    }
}

enum SpotifyAuthError: LocalizedError {
    case tokenFailed(Int)

    var errorDescription: String? {
        switch self {
        case .tokenFailed(let code):
            return "Spotify token request failed (HTTP \(code)). Check the client ID (and secret for browse mode) in Settings."
        }
    }
}
