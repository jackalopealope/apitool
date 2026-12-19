import SwiftUI
import SwiftData

// MARK: - Video detail

struct YouTubeVideoView: View {
    let summary: YTVideoSummary
    @Binding var path: [YTRoute]

    @Environment(\.modelContext) private var modelContext
    @Query private var watchLater: [YTWatchLater]
    @Query private var history: [YTWatchHistory]

    @State private var detail: YTVideoDetail?
    @State private var moreFromChannel: [YTVideoSummary] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var pendingSeconds: Int?
    @State private var showBrowserWarning = false
    @State private var showFullDescription = false
    @State private var showPlayer = false
    @State private var playerStartSeconds = 0
    @State private var seekRequest: Int?

    private var isInWatchLater: Bool {
        watchLater.contains { $0.videoID == summary.id }
    }

    private var resumeSeconds: Int {
        history.first(where: { $0.videoID == summary.id })?.lastPositionSeconds ?? 0
    }

    var body: some View {
        List {
            Section {
                if showPlayer {
                    YouTubePlayerView(
                        videoID: summary.id,
                        startSeconds: playerStartSeconds,
                        seekRequest: $seekRequest,
                        onPosition: { seconds in
                            recordWatch(positionSeconds: seconds)
                        },
                        onOpenInApp: { seconds in
                            requestPlay(seconds: seconds)
                        }
                    )
                } else {
                    CachedImageView(urlString: summary.thumbnailURL ?? "", caption: summary.title)
                        .frame(maxWidth: .infinity)
                }
                Text(detail?.summary.title ?? summary.title)
                    .font(.headline)
                HStack(spacing: 8) {
                    if let views = detail?.summary.viewCountText ?? summary.viewCountText {
                        Text("\(views) views")
                    }
                    if let likes = detail?.likeCountText {
                        Text("· \(likes) likes")
                    }
                    if let published = summary.publishedText {
                        Text("· \(published)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                Button {
                    path.append(.channel(channelID: summary.channelID))
                } label: {
                    Label(summary.channelTitle, systemImage: "person.crop.circle")
                        .font(.subheadline.weight(.semibold))
                }
                .disabled(summary.channelID.isEmpty)

                HStack(spacing: 12) {
                    Button {
                        playInApp(seconds: resumeSeconds)
                    } label: {
                        Label(resumeSeconds > 0 ? "Resume at \(YTTime.format(seconds: resumeSeconds))" : "Play",
                              systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        requestPlay(seconds: resumeSeconds)
                    } label: {
                        Image(systemName: "arrow.up.forward.app")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Open in YouTube app")

                    Button {
                        toggleWatchLater()
                    } label: {
                        Image(systemName: isInWatchLater ? "clock.badge.checkmark.fill" : "clock.badge.plus")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(isInWatchLater ? "Remove from Watch Later" : "Save to Watch Later")
                }

                if resumeSeconds > 0 {
                    Button("Play from start") {
                        playInApp(seconds: 0)
                    }
                    .font(.subheadline)
                }
            }

            if isLoading {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading video details…")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                        Button("Retry") {
                            Task { await load() }
                        }
                    }
                }
            } else if let detail {
                if !detail.chapters.isEmpty {
                    Section(YTChapter.hasProperChapters(detail.chapters) ? "Chapters" : "Timestamps") {
                        ForEach(detail.chapters) { chapter in
                            Button {
                                playInApp(seconds: chapter.seconds)
                            } label: {
                                HStack(spacing: 12) {
                                    Text(chapter.timestampText)
                                        .font(.subheadline.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(.tint)
                                    Text(chapter.title)
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .accessibilityLabel("\(chapter.title), at \(chapter.timestampText)")
                        }
                    }
                }

                Section("Description") {
                    Text(detail.description.isEmpty ? "No description." : detail.description)
                        .font(.subheadline)
                        .lineLimit(showFullDescription ? nil : 6)
                    if detail.description.count > 280 {
                        Button(showFullDescription ? "Show less" : "Show more") {
                            showFullDescription.toggle()
                        }
                        .font(.subheadline)
                    }
                }

                Section {
                    Button {
                        path.append(.comments(videoID: summary.id))
                    } label: {
                        HStack {
                            Label("Comments", systemImage: "text.bubble")
                            Spacer()
                            if let count = detail.commentCountText {
                                Text(count)
                                    .foregroundStyle(.secondary)
                            }
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }

                if !moreFromChannel.isEmpty {
                    Section("More from \(summary.channelTitle)") {
                        ForEach(moreFromChannel) { video in
                            Button {
                                path.append(.video(summary: video))
                            } label: {
                                YTVideoRow(summary: video)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Video")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await load()
        }
        .alert("YouTube app not installed", isPresented: $showBrowserWarning) {
            Button("Open in browser anyway") {
                if let pendingSeconds {
                    recordWatch(positionSeconds: pendingSeconds)
                    YouTubeHandoff.open(videoID: summary.id, seconds: pendingSeconds)
                }
                pendingSeconds = nil
            }
            Button("Cancel", role: .cancel) {
                pendingSeconds = nil
            }
        } message: {
            Text("This link will open in your browser instead of the YouTube app. Install YouTube for in-app playback handoff.")
        }
    }

    private func load() async {
        guard detail == nil else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let loaded = try await YouTubeAPI.shared.videoDetail(id: summary.id)
            detail = loaded
            errorMessage = nil
            if !summary.channelID.isEmpty,
               let channel = try? await YouTubeAPI.shared.channel(id: summary.channelID),
               let uploads = channel.uploadsPlaylistID,
               let page = try? await YouTubeAPI.shared.channelUploads(uploadsPlaylistID: uploads, maxResults: 10) {
                moreFromChannel = page.videos.filter { $0.id != summary.id }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func playInApp(seconds: Int) {
        recordWatch(positionSeconds: seconds)
        if showPlayer {
            seekRequest = seconds
        } else {
            playerStartSeconds = seconds
            showPlayer = true
        }
    }

    private func requestPlay(seconds: Int) {
        if YouTubeHandoff.isAppInstalled {
            recordWatch(positionSeconds: seconds)
            YouTubeHandoff.open(videoID: summary.id, seconds: seconds)
        } else {
            pendingSeconds = seconds
            showBrowserWarning = true
        }
    }

    private func recordWatch(positionSeconds: Int) {
        if let existing = history.first(where: { $0.videoID == summary.id }) {
            existing.watchedAt = Date()
            existing.lastPositionSeconds = positionSeconds
            existing.title = detail?.summary.title ?? summary.title
        } else {
            modelContext.insert(YTWatchHistory(video: detail?.summary ?? summary, positionSeconds: positionSeconds))
        }
        try? modelContext.save()
    }

    private func toggleWatchLater() {
        if let existing = watchLater.first(where: { $0.videoID == summary.id }) {
            modelContext.delete(existing)
        } else {
            modelContext.insert(YTWatchLater(video: detail?.summary ?? summary))
        }
        try? modelContext.save()
    }
}

// MARK: - Channel

struct YouTubeChannelView: View {
    let channelID: String
    @Binding var path: [YTRoute]

    @State private var channel: YTChannel?
    @State private var videos: [YTVideoSummary] = []
    @State private var playlists: [YTPlaylist] = []
    @State private var nextPageToken: String?
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var section: ChannelSection = .videos

    enum ChannelSection: String, CaseIterable, Identifiable {
        case videos = "Videos"
        case playlists = "Playlists"
        case about = "About"
        var id: String { rawValue }
    }

    var body: some View {
        List {
            if let channel {
                Section {
                    HStack(spacing: 12) {
                        CachedImageView(urlString: channel.thumbnailURL ?? "", caption: channel.title)
                            .frame(width: 64, height: 64)
                            .clipShape(Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text(channel.title)
                                .font(.headline)
                            HStack(spacing: 6) {
                                if let subs = channel.subscriberCountText {
                                    Text("\(subs) subscribers")
                                }
                                if let count = channel.videoCountText {
                                    Text("· \(count) videos")
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                    Picker("Channel section", selection: $section) {
                        ForEach(ChannelSection.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                switch section {
                case .videos:
                    Section("Uploads") {
                        if videos.isEmpty && !isLoading {
                            Text("No uploads loaded.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(videos) { video in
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
                                    Text("Load more videos")
                                    Spacer()
                                    if isLoadingMore { ProgressView() }
                                }
                            }
                            .disabled(isLoadingMore)
                        }
                    }
                case .playlists:
                    Section("Playlists") {
                        if playlists.isEmpty && !isLoading {
                            Text("No public playlists.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(playlists) { playlist in
                            Button {
                                path.append(.playlist(playlist: playlist))
                            } label: {
                                YTPlaylistRow(playlist: playlist)
                            }
                        }
                    }
                case .about:
                    Section("About") {
                        Text(channel.description.isEmpty ? "No channel description." : channel.description)
                            .font(.subheadline)
                    }
                }
            } else if isLoading {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading channel…")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                        Button("Retry") {
                            Task { await load() }
                        }
                    }
                }
            }
        }
        .navigationTitle(channel?.title ?? "Channel")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await load()
        }
    }

    private func load() async {
        guard channel == nil else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let loaded = try await YouTubeAPI.shared.channel(id: channelID)
            channel = loaded
            errorMessage = nil
            if let uploads = loaded.uploadsPlaylistID {
                let page = try await YouTubeAPI.shared.channelUploads(uploadsPlaylistID: uploads)
                videos = page.videos
                nextPageToken = page.nextPageToken
            }
            let playlistPage = try await YouTubeAPI.shared.channelPlaylists(channelID: channelID)
            playlists = playlistPage.playlists
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadMore() async {
        guard let uploads = channel?.uploadsPlaylistID, let token = nextPageToken else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await YouTubeAPI.shared.channelUploads(uploadsPlaylistID: uploads, pageToken: token)
            let existing = Set(videos.map(\.id))
            videos.append(contentsOf: page.videos.filter { !existing.contains($0.id) })
            nextPageToken = page.nextPageToken
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Playlist

struct YouTubePlaylistView: View {
    let playlist: YTPlaylist
    @Binding var path: [YTRoute]

    @State private var videos: [YTVideoSummary] = []
    @State private var nextPageToken: String?
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                CachedImageView(urlString: playlist.thumbnailURL ?? "", caption: playlist.title)
                    .frame(maxWidth: .infinity)
                Text(playlist.title)
                    .font(.headline)
                Text(playlist.channelTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let count = playlist.itemCount {
                    Text("\(count) videos")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !playlist.description.isEmpty {
                    Text(playlist.description)
                        .font(.subheadline)
                        .lineLimit(4)
                }
            }

            if isLoading {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading playlist…")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                        Button("Retry") {
                            Task { await load() }
                        }
                    }
                }
            } else {
                Section("Videos") {
                    ForEach(videos) { video in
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
                                Text("Load more videos")
                                Spacer()
                                if isLoadingMore { ProgressView() }
                            }
                        }
                        .disabled(isLoadingMore)
                    }
                }
            }
        }
        .navigationTitle("Playlist")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await load()
        }
    }

    private func load() async {
        guard videos.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await YouTubeAPI.shared.channelUploads(uploadsPlaylistID: playlist.id)
            videos = page.videos
            nextPageToken = page.nextPageToken
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadMore() async {
        guard let token = nextPageToken else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await YouTubeAPI.shared.channelUploads(uploadsPlaylistID: playlist.id, pageToken: token)
            let existing = Set(videos.map(\.id))
            videos.append(contentsOf: page.videos.filter { !existing.contains($0.id) })
            nextPageToken = page.nextPageToken
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Comments

struct YouTubeCommentsView: View {
    let videoID: String

    @State private var comments: [YTComment] = []
    @State private var nextPageToken: String?
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if isLoading {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading comments…")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                        Button("Retry") {
                            Task { await load() }
                        }
                    }
                }
            } else if comments.isEmpty {
                Section {
                    Text("No comments yet.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section("Top comments") {
                    ForEach(comments) { comment in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                CachedImageView(urlString: comment.authorAvatarURL ?? "", caption: comment.author)
                                    .frame(width: 28, height: 28)
                                    .clipShape(Circle())
                                Text(comment.author)
                                    .font(.subheadline.weight(.semibold))
                                if let published = comment.publishedText {
                                    Text(published)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text(comment.text)
                                .font(.subheadline)
                            HStack(spacing: 12) {
                                if let likes = comment.likeCountText {
                                    Label(likes, systemImage: "hand.thumbsup")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if comment.replyCount > 0 {
                                    Label("\(comment.replyCount) replies", systemImage: "text.bubble")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    if nextPageToken != nil {
                        Button {
                            Task { await loadMore() }
                        } label: {
                            HStack {
                                Text("Load more comments")
                                Spacer()
                                if isLoadingMore { ProgressView() }
                            }
                        }
                        .disabled(isLoadingMore)
                    }
                }
            }
        }
        .navigationTitle("Comments")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await load()
        }
    }

    private func load() async {
        guard comments.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await YouTubeAPI.shared.comments(videoID: videoID)
            comments = page.comments
            nextPageToken = page.nextPageToken
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadMore() async {
        guard let token = nextPageToken else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await YouTubeAPI.shared.comments(videoID: videoID, pageToken: token)
            let existing = Set(comments.map(\.id))
            comments.append(contentsOf: page.comments.filter { !existing.contains($0.id) })
            nextPageToken = page.nextPageToken
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Watch Later / History / Subscriptions / My Playlists

struct YouTubeWatchLaterView: View {
    @Binding var path: [YTRoute]
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \YTWatchLater.addedAt, order: .reverse) private var watchLater: [YTWatchLater]

    var body: some View {
        Group {
            if watchLater.isEmpty {
                ContentUnavailableView {
                    Label("Watch Later is empty", systemImage: "clock.badge")
                } description: {
                    Text("Save videos from any video page and they will wait here.")
                }
            } else {
                List {
                    ForEach(watchLater) { item in
                        Button {
                            path.append(.video(summary: summary(for: item)))
                        } label: {
                            YTVideoRow(summary: summary(for: item))
                        }
                    }
                    .onDelete(perform: delete)
                }
            }
        }
        .navigationTitle("Watch Later")
    }

    private func summary(for item: YTWatchLater) -> YTVideoSummary {
        YTVideoSummary(
            id: item.videoID,
            title: item.title,
            channelID: item.channelID,
            channelTitle: item.channelTitle,
            thumbnailURL: item.thumbnailURL,
            publishedAt: nil,
            durationText: item.durationText,
            viewCountText: nil
        )
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(watchLater[index])
        }
        try? modelContext.save()
    }
}

struct YouTubeHistoryView: View {
    @Binding var path: [YTRoute]
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \YTWatchHistory.watchedAt, order: .reverse) private var history: [YTWatchHistory]

    var body: some View {
        Group {
            if history.isEmpty {
                ContentUnavailableView {
                    Label("No watch history yet", systemImage: "play.rectangle")
                } description: {
                    Text("Videos you play in Wiki Native will appear here, with your place saved.")
                }
            } else {
                List {
                    ForEach(history) { entry in
                        Button {
                            path.append(.video(summary: entry.summary))
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                YTVideoRow(summary: entry.summary)
                                if entry.lastPositionSeconds > 0 {
                                    Text("Left off at \(YTTime.format(seconds: entry.lastPositionSeconds)) · \(entry.watchedAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .onDelete(perform: delete)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Clear") {
                            for entry in history {
                                modelContext.delete(entry)
                            }
                            try? modelContext.save()
                        }
                        .accessibilityLabel("Clear watch history")
                    }
                }
            }
        }
        .navigationTitle("Watch history")
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(history[index])
        }
        try? modelContext.save()
    }
}

struct YouTubeSubscriptionsView: View {
    @Binding var path: [YTRoute]

    @State private var videos: [YTVideoSummary] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if isLoading {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading subscriptions feed…")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                        Button("Retry") {
                            Task { await load() }
                        }
                    }
                }
            } else if videos.isEmpty {
                Section {
                    Text("No recent uploads from your subscriptions.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section("Latest from subscriptions") {
                    ForEach(videos) { video in
                        Button {
                            path.append(.video(summary: video))
                        } label: {
                            YTVideoRow(summary: video)
                        }
                    }
                }
            }
        }
        .navigationTitle("Subscriptions")
        .refreshable {
            await load(force: true)
        }
        .task {
            await load()
        }
    }

    private func load(force: Bool = false) async {
        guard videos.isEmpty || force else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            videos = try await YouTubeAPI.shared.subscriptionsFeed()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct YouTubeMyPlaylistsView: View {
    @Binding var path: [YTRoute]

    @State private var playlists: [YTPlaylist] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if isLoading {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading your playlists…")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                        Button("Retry") {
                            Task { await load() }
                        }
                    }
                }
            } else if playlists.isEmpty {
                Section {
                    Text("No playlists on this account.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section("Your playlists") {
                    ForEach(playlists) { playlist in
                        Button {
                            path.append(.playlist(playlist: playlist))
                        } label: {
                            YTPlaylistRow(playlist: playlist)
                        }
                    }
                }
            }
        }
        .navigationTitle("Your playlists")
        .task {
            await load()
        }
    }

    private func load() async {
        guard playlists.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await YouTubeAPI.shared.myPlaylists()
            playlists = page.playlists
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
