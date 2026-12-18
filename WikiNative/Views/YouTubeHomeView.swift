import SwiftUI
import SwiftData

enum YTRoute: Hashable {
    case video(summary: YTVideoSummary)
    case channel(channelID: String)
    case playlist(playlist: YTPlaylist)
    case comments(videoID: String)
    case watchLater
    case history
    case subscriptions
    case myPlaylists
}

struct YouTubeHomeView: View {
    @Binding var path: [YTRoute]

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var youTubeAuth: YouTubeAuth
    @Query(sort: \YTWatchLater.addedAt, order: .reverse) private var watchLater: [YTWatchLater]
    @Query(sort: \YTWatchHistory.watchedAt, order: .reverse) private var history: [YTWatchHistory]

    @State private var query = ""
    @State private var results: [YTVideoSummary] = []
    @State private var nextPageToken: String?
    @State private var isSearching = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var hasSearched = false
    @State private var quotaUsed = YouTubeAPI.quotaUsedToday()
    @State private var hasAPIKey = KeychainStore.hasValue(for: .youtubeAPIKey)

    var body: some View {
        Group {
            if !hasAPIKey && !youTubeAuth.isSignedIn {
                setupState
            } else {
                content
            }
        }
        .navigationTitle("YouTube")
        .onAppear {
            hasAPIKey = KeychainStore.hasValue(for: .youtubeAPIKey)
            quotaUsed = YouTubeAPI.quotaUsedToday()
            youTubeAuth.refreshSignedInState()
        }
    }

    private var setupState: some View {
        ContentUnavailableView {
            Label("YouTube needs a free API key", systemImage: "key")
        } description: {
            Text("Wiki Native talks to YouTube through the official Data API. Create a free Google Cloud project, enable YouTube Data API v3, make an API key, and paste it in Settings. Playback always opens in the YouTube app — Wiki Native never plays streams itself, so YouTube's Screen Time limit keeps counting in its own app.")
        } actions: {
            Button("Open Settings") {
                router.openSettings()
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var content: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    TextField("Search YouTube", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { Task { await runSearch() } }
                    Button {
                        Task { await runSearch() }
                    } label: {
                        if isSearching {
                            ProgressView()
                        } else {
                            Image(systemName: "magnifyingglass")
                        }
                    }
                    .disabled(isSearching || query.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityLabel("Search YouTube")
                }
                Text("Search runs when you tap search — each search costs 100 of the 10,000 daily API units. Used today: \(quotaUsed).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Browse") {
                if youTubeAuth.isSignedIn {
                    Button {
                        path.append(.subscriptions)
                    } label: {
                        Label("Subscriptions feed", systemImage: "rectangle.stack.badge.play")
                    }
                    Button {
                        path.append(.myPlaylists)
                    } label: {
                        Label("Your playlists", systemImage: "list.bullet.rectangle")
                    }
                } else {
                    Button {
                        router.openSettings()
                    } label: {
                        Label("Sign in for subscriptions (device code)", systemImage: "person.crop.circle.badge.plus")
                    }
                }
                Button {
                    path.append(.watchLater)
                } label: {
                    HStack {
                        Label("Watch Later", systemImage: "clock.badge")
                        Spacer()
                        Text("\(watchLater.count)")
                            .foregroundStyle(.secondary)
                    }
                }
                Button {
                    path.append(.history)
                } label: {
                    HStack {
                        Label("Watch history", systemImage: "clock.arrow.circlepath")
                        Spacer()
                        Text("\(history.count)")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                        Button("Retry") {
                            Task { await runSearch() }
                        }
                    }
                }
            } else if hasSearched {
                Section("Results") {
                    if results.isEmpty && !isSearching {
                        Text("No videos found for “\(query)”.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(results) { video in
                        Button {
                            path.append(.video(summary: video))
                        } label: {
                            YTVideoRow(summary: video)
                        }
                    }
                    if nextPageToken != nil {
                        Button {
                            Task { await loadMore() }
                        } label: {
                            HStack {
                                Text("Load more results")
                                Spacer()
                                if isLoadingMore { ProgressView() }
                            }
                        }
                        .disabled(isLoadingMore)
                    }
                }
            } else if !history.isEmpty {
                Section("Continue watching") {
                    ForEach(Array(history.prefix(5))) { entry in
                        Button {
                            path.append(.video(summary: entry.summary))
                        } label: {
                            YTVideoRow(summary: entry.summary)
                        }
                    }
                }
            }
        }
    }

    private func runSearch() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        hasSearched = true
        defer {
            isSearching = false
            quotaUsed = YouTubeAPI.quotaUsedToday()
        }
        do {
            let page = try await YouTubeAPI.shared.search(query: trimmed)
            results = page.videos
            nextPageToken = page.nextPageToken
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadMore() async {
        guard let token = nextPageToken else { return }
        isLoadingMore = true
        defer {
            isLoadingMore = false
            quotaUsed = YouTubeAPI.quotaUsedToday()
        }
        do {
            let page = try await YouTubeAPI.shared.search(
                query: query.trimmingCharacters(in: .whitespacesAndNewlines),
                pageToken: token
            )
            let existing = Set(results.map(\.id))
            results.append(contentsOf: page.videos.filter { !existing.contains($0.id) })
            nextPageToken = page.nextPageToken
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct YTVideoRow: View {
    let summary: YTVideoSummary

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                CachedImageView(urlString: summary.thumbnailURL ?? "", caption: summary.title)
                    .frame(width: 120, height: 68)
                if let duration = summary.durationText {
                    Text(duration)
                        .font(.caption2.bold())
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.75))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .padding(4)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(summary.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                Text(summary.channelTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    if let views = summary.viewCountText {
                        Text("\(views) views")
                    }
                    if let published = summary.publishedText {
                        Text(published)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel("\(summary.title), by \(summary.channelTitle)")
    }
}

struct YTPlaylistRow: View {
    let playlist: YTPlaylist

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CachedImageView(urlString: playlist.thumbnailURL ?? "", caption: playlist.title)
                .frame(width: 120, height: 68)
            VStack(alignment: .leading, spacing: 4) {
                Text(playlist.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Text(playlist.channelTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let count = playlist.itemCount {
                    Text("\(count) videos")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel("Playlist \(playlist.title)")
    }
}
