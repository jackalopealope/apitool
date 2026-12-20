import Foundation
import LocalAuthentication
import CommonCrypto
import Security

/// Two-factor app lock: Secure Enclave biometrics (Face ID / Touch ID)
/// PLUS a software PIN or password. Both factors must pass.
///
/// The knowledge factor is verified against a salted PBKDF2 hash stored
/// in a file in the app container — deliberately not the Keychain, so
/// the PIN/password stays independent of device authentication. The
/// biometric factor uses `.deviceOwnerAuthenticationWithBiometrics`
/// (biometrics only, no device-passcode fallback): the PIN/password is
/// the second factor, not the phone passcode.
@MainActor
final class AppLock: ObservableObject {
    enum CredentialMode: String, Codable, CaseIterable, Identifiable {
        case pin
        case password

        var id: String { rawValue }
        var label: String { self == .pin ? "PIN" : "Password" }
        var minLength: Int { self == .pin ? 4 : 6 }
    }

    struct Config: Codable {
        var enabled: Bool = false
        var mode: CredentialMode = .pin
        var requireBiometrics: Bool = true
        /// Seconds in background before re-locking. 0 = immediately,
        /// -1 = only on cold launch.
        var timeoutSeconds: Int = 60
        var saltB64: String = ""
        var hashB64: String = ""
        var iterations: Int = 210_000
    }

    @Published private(set) var config: Config
    @Published private(set) var isLocked: Bool
    @Published private(set) var biometricsPassed = false
    @Published private(set) var credentialPassed = false
    @Published private(set) var failedAttempts = 0
    @Published private(set) var backoffUntil: Date?

    private var backgroundedAt: Date?

    private static var configURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("applock.json")
    }

    init() {
        let loaded = Self.load()
        config = loaded
        isLocked = loaded.enabled && !loaded.hashB64.isEmpty
    }

    // MARK: - Biometrics

    var biometryAvailable: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    var biometryName: String {
        let context = LAContext()
        var error: NSError?
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        return context.biometryType == .faceID ? "Face ID" : "Touch ID"
    }

    var needsBiometrics: Bool { config.requireBiometrics && biometryAvailable }

    var isUnlocked: Bool {
        !config.enabled || (credentialPassed && (!needsBiometrics || biometricsPassed))
    }

    func authenticateBiometrics() async {
        guard needsBiometrics, !biometricsPassed else { return }
        let context = LAContext()
        // No device-passcode fallback button: the PIN/password is the
        // second factor.
        context.localizedFallbackTitle = ""
        do {
            biometricsPassed = try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: "Unlock Wiki Native"
            )
        } catch {
            biometricsPassed = false
        }
        refreshLockState()
    }

    // MARK: - Credential factor

    var isBackedOff: Bool {
        if let until = backoffUntil { return Date() < until }
        return false
    }

    func verifyCredential(_ candidate: String) -> Bool {
        guard !isBackedOff else { return false }
        let ok = Self.verify(candidate: candidate, config: config)
        if ok {
            credentialPassed = true
            failedAttempts = 0
            backoffUntil = nil
        } else {
            failedAttempts += 1
            let delay = min(pow(2.0, Double(failedAttempts - 1)), 30.0)
            backoffUntil = Date().addingTimeInterval(delay)
        }
        refreshLockState()
        return ok
    }

    // MARK: - Lock lifecycle

    func lock() {
        credentialPassed = false
        biometricsPassed = false
        refreshLockState()
    }

    func noteBackground() {
        backgroundedAt = Date()
    }

    func noteForeground() {
        guard config.enabled else { return }
        if config.timeoutSeconds == 0 {
            lock()
            return
        }
        if config.timeoutSeconds > 0,
           let bg = backgroundedAt,
           Date().timeIntervalSince(bg) >= Double(config.timeoutSeconds) {
            lock()
        }
    }

    private func refreshLockState() {
        isLocked = config.enabled && !config.hashB64.isEmpty && !isUnlocked
    }

    // MARK: - Management

    func setCredential(_ credential: String, mode: CredentialMode) {
        var salt = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, salt.count, &salt)
        let hash = Self.derive(password: credential, salt: Data(salt), iterations: config.iterations)
        config.saltB64 = Data(salt).base64EncodedString()
        config.hashB64 = hash.base64EncodedString()
        config.mode = mode
        config.enabled = true
        save()
        credentialPassed = true
        refreshLockState()
    }

    func setRequireBiometrics(_ value: Bool) {
        config.requireBiometrics = value
        save()
        refreshLockState()
    }

    func setTimeout(_ value: Int) {
        config.timeoutSeconds = value
        save()
    }

    func disable() {
        config.enabled = false
        config.saltB64 = ""
        config.hashB64 = ""
        save()
        credentialPassed = false
        biometricsPassed = false
        refreshLockState()
    }

    // MARK: - Storage & hashing

    private func save() {
        if let data = try? JSONEncoder().encode(config) {
            try? data.write(to: Self.configURL, options: .atomic)
        }
    }

    private static func load() -> Config {
        guard let data = try? Data(contentsOf: configURL),
              let cfg = try? JSONDecoder().decode(Config.self, from: data) else {
            return Config()
        }
        return cfg
    }

    static func derive(password: String, salt: Data, iterations: Int) -> Data {
        var derived = [UInt8](repeating: 0, count: 32)
        let pwData = Data(password.utf8)
        pwData.withUnsafeBytes { pwBuf in
            salt.withUnsafeBytes { saltBuf in
                _ = CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    pwBuf.bindMemory(to: Int8.self).baseAddress, pwData.count,
                    saltBuf.bindMemory(to: UInt8.self).baseAddress, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    UInt32(iterations),
                    &derived, derived.count
                )
            }
        }
        return Data(derived)
    }

    static func verify(candidate: String, config: Config) -> Bool {
        guard let salt = Data(base64Encoded: config.saltB64),
              let expected = Data(base64Encoded: config.hashB64) else { return false }
        let actual = derive(password: candidate, salt: salt, iterations: config.iterations)
        guard actual.count == expected.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<actual.count { diff |= actual[i] ^ expected[i] }
        return diff == 0
    }
}
