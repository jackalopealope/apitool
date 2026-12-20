import SwiftUI
import UIKit

struct SettingsView: View {
    @AppStorage(SettingsKey.textScale) private var textScale: Double = 1.0
    @AppStorage(SettingsKey.theme) private var themeRaw: String = AppTheme.system.rawValue
    @AppStorage(SettingsKey.language) private var language: String = "en"
    @AppStorage(SettingsKey.strictExternalLinks) private var strictExternalLinks: Bool = true
    @AppStorage(SettingsKey.showNowPlayingBar) private var showNowPlayingBar: Bool = true

    @EnvironmentObject private var youTubeAuth: YouTubeAuth
    @EnvironmentObject private var spotifyAuth: SpotifyAuth
    @EnvironmentObject private var spotifyRemote: SpotifyRemote
    @EnvironmentObject private var appLock: AppLock

    @State private var customLanguage = ""
    @State private var expiryInfo = ExpiryManager.current()
    @State private var showRefreshFallback = false
    @State private var showAppLockSetup = false
    @State private var showAppLockChange = false
    @State private var showAppLockDisable = false

    // Media credentials (loaded from Keychain, saved back on demand)
    @State private var youtubeAPIKey = ""
    @State private var youtubeClientID = ""
    @State private var youtubeClientSecret = ""
    @State private var spotifyClientID = ""
    @State private var spotifyClientSecret = ""
    @State private var rule34UserID = ""
    @State private var rule34APIKey = ""
    @AppStorage("rule34.accountBlacklist") private var rule34AccountBlacklist = ""
    @State private var mediaSaveMessage: String?
    @State private var quotaUsed = YouTubeAPI.quotaUsedToday()

    var body: some View {
        Form {
            Section("Reading") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Text size")
                        Spacer()
                        Text("\(Int(textScale * 100))%")
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $textScale, in: 0.8...1.6, step: 0.05)
                        .accessibilityLabel("Text size")
                        .accessibilityValue("\(Int(textScale * 100)) percent")
                    Text("The quick brown fox jumps over the lazy dog.")
                        .font(.system(size: 17 * textScale))
                        .foregroundStyle(.secondary)
                }
                Picker("Theme", selection: $themeRaw) {
                    ForEach(AppTheme.allCases) { theme in
                        Text(theme.label).tag(theme.rawValue)
                    }
                }
                Toggle("Show Now Playing bar", isOn: $showNowPlayingBar)
            }

            Section("Wikipedia edition") {
                Picker("Language", selection: $language) {
                    ForEach(Array(WikiLanguage.presets.enumerated()), id: \.offset) { _, preset in
                        Text(preset.name).tag(preset.code)
                    }
                    if !WikiLanguage.presets.contains(where: { $0.code == language }) {
                        Text(language).tag(language)
                    }
                }
                HStack {
                    TextField("Custom code (e.g. eo)", text: $customLanguage)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Use") {
                        let code = customLanguage.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if !code.isEmpty {
                            language = code
                            customLanguage = ""
                        }
                    }
                    .disabled(customLanguage.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("Switching edition changes the API host to that language's Wikipedia. Bookmarks, history, and saves remember the edition they came from.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Links") {
                Toggle("Warn before external links", isOn: $strictExternalLinks)
                Text("Strict mode asks before any non-Wikipedia link leaves the app, and offers Copy Link instead. Wiki Native never displays web pages inside the app either way.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("YouTube") {
                KeyFieldRow(title: "YouTube Data API key", text: $youtubeAPIKey)
                KeyFieldRow(title: "Google OAuth client ID (TV / limited-input)", text: $youtubeClientID)
                KeyFieldRow(title: "Google OAuth client secret", text: $youtubeClientSecret)
                Button("Save YouTube keys") {
                    KeychainStore.set(youtubeAPIKey.trimmingCharacters(in: .whitespacesAndNewlines), for: .youtubeAPIKey)
                    KeychainStore.set(youtubeClientID.trimmingCharacters(in: .whitespacesAndNewlines), for: .youtubeOAuthClientID)
                    KeychainStore.set(youtubeClientSecret.trimmingCharacters(in: .whitespacesAndNewlines), for: .youtubeOAuthClientSecret)
                    mediaSaveMessage = "YouTube keys saved to Keychain."
                }
                LabeledContent("API quota used today", value: "\(quotaUsed) / 10,000 units")
                Button("Clear YouTube cache", role: .destructive) {
                    YouTubeAPI.clearCache()
                    mediaSaveMessage = "YouTube cache cleared. The next views will refetch (and spend quota)."
                }

                if youTubeAuth.isSignedIn {
                    LabeledContent("Google account", value: youTubeAuth.channelTitle ?? "Signed in")
                    Button("Sign out of YouTube", role: .destructive) {
                        youTubeAuth.signOut()
                    }
                } else {
                    switch youTubeAuth.flowState {
                    case .waiting(let userCode, let verificationURL, let expiresAt):
                        VStack(alignment: .leading, spacing: 8) {
                            Text("On any device, open \(verificationURL) and enter this code:")
                                .font(.subheadline)
                            Text(userCode)
                                .font(.title2.bold().monospaced())
                                .textSelection(.enabled)
                            Text("Code expires \(expiresAt.formatted(date: .omitted, time: .shortened)). Wiki Native is waiting for approval — no browser opens in this app.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 12) {
                                ProgressView()
                                Button("Cancel", role: .cancel) {
                                    youTubeAuth.cancelDeviceFlow()
                                }
                            }
                        }
                    case .failed(let message):
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.red)
                        Button("Try sign-in again") {
                            youTubeAuth.startDeviceFlow()
                        }
                    case .idle:
                        Button("Sign in with device code") {
                            youTubeAuth.startDeviceFlow()
                        }
                        .disabled(!youTubeAuth.hasClientID)
                        if !youTubeAuth.hasClientID {
                            Text("Save a Google OAuth client ID (TVs and Limited Input devices type) to enable sign-in. Subscriptions and your playlists need it; search works with the API key alone.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Text("Setup: Google Cloud Console → create project → enable YouTube Data API v3 → Credentials → API key. For sign-in, also create an OAuth client of type “TVs and Limited Input devices” and paste its ID and secret here. Full steps are in the project README.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Rule34.xxx") {
                TextField("Rule34 user ID", text: $rule34UserID)
                    .keyboardType(.numberPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Rule34 API key", text: $rule34APIKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Save Rule34 credentials") {
                    KeychainStore.set(rule34UserID.trimmingCharacters(in: .whitespacesAndNewlines), for: .rule34UserID)
                    KeychainStore.set(rule34APIKey.trimmingCharacters(in: .whitespacesAndNewlines), for: .rule34APIKey)
                    mediaSaveMessage = "Rule34.xxx credentials saved to Keychain."
                }
                Text("Credentials are stored on this device in the iOS Keychain. Rule34.xxx searches use its public DAPI endpoint.")
                    .font(.footnote).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Account tag blacklist")
                        .font(.subheadline.weight(.semibold))
                    TextEditor(text: $rule34AccountBlacklist)
                        .frame(minHeight: 110)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text("Paste the tags from Rule34.xxx → Account → Options → Tag Blacklist. Separate tags with spaces, commas, or new lines. Wiki Native applies these exclusions to every search and always excludes ai_generated. This is a local copy; it does not sync changes back to Rule34.xxx.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Spotify") {
                KeyFieldRow(title: "Spotify client ID", text: $spotifyClientID)
                KeyFieldRow(title: "Spotify client secret (browse mode only)", text: $spotifyClientSecret)
                Button("Save Spotify keys") {
                    KeychainStore.set(spotifyClientID.trimmingCharacters(in: .whitespacesAndNewlines), for: .spotifyClientID)
                    KeychainStore.set(spotifyClientSecret.trimmingCharacters(in: .whitespacesAndNewlines), for: .spotifyClientSecret)
                    mediaSaveMessage = "Spotify keys saved to Keychain."
                    Task {
                        if spotifyAuth.isSignedIn {
                            await spotifyRemote.connect(userInitiated: true)
                        }
                    }
                }

                if spotifyAuth.isSignedIn {
                    LabeledContent("Account", value: spotifyAuth.currentUser?.displayName ?? "Signed in")
                    LabeledContent("Plan", value: spotifyRemote.isPremium == true ? "Premium" : (spotifyRemote.isPremium == false ? "Free" : "Checking…"))
                    LabeledContent("Spotify app", value: connectionText)
                    Button("Reconnect to Spotify app") {
                        Task { await spotifyRemote.connect(userInitiated: true) }
                    }
                    if !spotifyAuth.hasCurrentScopes {
                        Button("Re-authorize Spotify (new permissions)") {
                            spotifyAuth.signIn()
                        }
                    }
                    Button("Sign out of Spotify", role: .destructive) {
                        spotifyAuth.signOut()
                    }
                } else {
                    Button {
                        spotifyAuth.signIn()
                    } label: {
                        if spotifyAuth.isSigningIn {
                            ProgressView()
                        } else {
                            Text("Sign in with Spotify")
                        }
                    }
                    .disabled(!spotifyAuth.hasClientID || spotifyAuth.isSigningIn)
                    if spotifyAuth.hasBrowseCredentials {
                        Text("Browse mode is on: public search and 30-second previews work without sign-in.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                if let error = spotifyAuth.lastError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Text("Setup: developer.spotify.com → Create app → add redirect URI wikinative://spotify-callback → paste the client ID here. The secret is only for browse mode (search + previews while signed out). Sign-in uses Apple's system auth sheet — the one browser surface in Wiki Native, for login only. Playback always happens in the Spotify app, so its Screen Time status keeps counting there.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if let mediaSaveMessage {
                Section {
                    Text(mediaSaveMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("App Lock") {
                if appLock.config.enabled {
                    HStack {
                        Text("App Lock")
                        Spacer()
                        Text("On — \(appLock.config.mode.label)\(appLock.config.requireBiometrics ? " + \(appLock.biometryName)" : "")")
                            .foregroundStyle(.secondary)
                    }
                    Toggle("Require \(appLock.biometryName)", isOn: Binding(
                        get: { appLock.config.requireBiometrics },
                        set: { appLock.setRequireBiometrics($0) }
                    ))
                    .disabled(!appLock.biometryAvailable)
                    if !appLock.biometryAvailable {
                        Text("\(appLock.biometryName) is not available on this device, so only the \(appLock.config.mode.label.lowercased()) is required.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Picker("Re-lock after", selection: Binding(
                        get: { appLock.config.timeoutSeconds },
                        set: { appLock.setTimeout($0) }
                    )) {
                        Text("Immediately").tag(0)
                        Text("1 minute").tag(60)
                        Text("5 minutes").tag(300)
                        Text("Cold launch only").tag(-1)
                    }
                    Button("Change \(appLock.config.mode.label)") { showAppLockChange = true }
                    Button("Turn Off App Lock", role: .destructive) { showAppLockDisable = true }
                } else {
                    Button("Set Up App Lock") { showAppLockSetup = true }
                    Text("Locks Wiki Native behind both \(appLock.biometryName) and a PIN or password you choose. Both are required to unlock.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Sideload signing") {
                Text(expiryInfo.summaryText)
                    .font(.subheadline)
                Button("Refresh in AltStore") {
                    if !ExpiryManager.openAltStore() {
                        showRefreshFallback = true
                    }
                }
                Button("How refresh works") {
                    showRefreshFallback = true
                }
                if showRefreshFallback {
                    Text(ExpiryManager.refreshFallbackText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Text("Wiki Native schedules local notifications 48 hours and 12 hours before signing expires. Allow notifications when asked so the warnings reach you.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("About") {
                LabeledContent("App", value: "Wiki Native 1.1")
                LabeledContent("Bundle ID", value: "com.wikinative.browser")
                Text("Articles are fetched from Wikipedia's APIs and rendered with native SwiftUI views. This app contains no web view and no browser engine; the single exception is Apple's system auth sheet, used only for Spotify sign-in. YouTube playback opens in the YouTube app and Spotify playback happens in the Spotify app. Article text is available under CC BY-SA; images keep their own licenses.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Settings")
        .sheet(isPresented: $showAppLockSetup) {
            AppLockSetupView()
                .environmentObject(appLock)
        }
        .sheet(isPresented: $showAppLockChange) {
            AppLockSetupView(changing: true)
                .environmentObject(appLock)
        }
        .sheet(isPresented: $showAppLockDisable) {
            AppLockDisableView()
                .environmentObject(appLock)
        }
        .onAppear {
            expiryInfo = ExpiryManager.current()
            loadMediaFields()
            quotaUsed = YouTubeAPI.quotaUsedToday()
            youTubeAuth.refreshSignedInState()
            spotifyAuth.refreshSignedInState()
            if spotifyAuth.isSignedIn {
                Task {
                    await spotifyRemote.refreshUser()
                    if let channel = try? await YouTubeAPI.shared.myChannel() {
                        youTubeAuth.setChannelTitle(channel.title)
                    }
                }
            } else if youTubeAuth.isSignedIn {
                Task {
                    if let channel = try? await YouTubeAPI.shared.myChannel() {
                        youTubeAuth.setChannelTitle(channel.title)
                    }
                }
            }
        }
    }

    private var connectionText: String {
        switch spotifyRemote.connectionState {
        case .connected: return "Connected"
        case .connecting: return "Connecting…"
        case .notConnected: return "Not connected"
        case .failed(let message): return message
        }
    }

    private func loadMediaFields() {
        youtubeAPIKey = KeychainStore.get(.youtubeAPIKey) ?? ""
        youtubeClientID = KeychainStore.get(.youtubeOAuthClientID) ?? ""
        youtubeClientSecret = KeychainStore.get(.youtubeOAuthClientSecret) ?? ""
        spotifyClientID = KeychainStore.get(.spotifyClientID) ?? ""
        spotifyClientSecret = KeychainStore.get(.spotifyClientSecret) ?? ""
        rule34UserID = KeychainStore.get(.rule34UserID) ?? ""
        rule34APIKey = KeychainStore.get(.rule34APIKey) ?? ""
    }
}

/// Credential field with reveal and copy affordances, so keys can move
/// between installs by paste instead of retyping. Copy is user-initiated
/// and copies only this field's current value.
private struct KeyFieldRow: View {
    let title: String
    @Binding var text: String

    @State private var revealed = false
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if revealed {
                    TextField(title, text: $text)
                } else {
                    SecureField(title, text: $text)
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

            Button {
                revealed.toggle()
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(revealed ? "Hide \(title)" : "Show \(title)")

            Button {
                UIPasteboard.general.string = text.trimmingCharacters(in: .whitespacesAndNewlines)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("Copy \(title)")
        }
    }
}
