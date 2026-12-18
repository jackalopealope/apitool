import SwiftUI
import SwiftData

struct LibraryView: View {
    @Binding var path: [Route]
    @Binding var ytPath: [YTRoute]

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SavedArticle.savedAt, order: .reverse) private var saved: [SavedArticle]
    @Query(sort: \Bookmark.createdAt, order: .reverse) private var bookmarks: [Bookmark]
    @Query(sort: \HistoryEntry.visitedAt, order: .reverse) private var history: [HistoryEntry]
    @Query(sort: \YTWatchLater.addedAt, order: .reverse) private var watchLater: [YTWatchLater]
    @Query(sort: \YTWatchHistory.watchedAt, order: .reverse) private var ytHistory: [YTWatchHistory]

    @State private var section: LibrarySection = .saved
    @State private var refreshingID: UUID?
    @State private var errorMessage: String?
    @State private var selectedYTVideo: YTVideoSummary?

    enum LibrarySection: String, CaseIterable, Identifiable {
        case saved = "Saved"
        case bookmarks = "Bookmarks"
        case history = "History"
        case watchLater = "Watch Later"
        case ytHistory = "YT History"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Library section", selection: $section) {
                ForEach(LibrarySection.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding()

            Group {
                switch section {
                case .saved:
                    savedList
                case .bookmarks:
                    bookmarkList
                case .history:
                    historyList
                case .watchLater:
                    watchLaterList
                case .ytHistory:
                    ytHistoryList
                }
            }
        }
        .navigationTitle("Library")
        .sheet(item: $selectedYTVideo) { video in
            NavigationStack(path: $ytPath) {
                YouTubeVideoView(summary: video, path: $ytPath)
                    .ytDestinations(path: $ytPath)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Done") {
                                selectedYTVideo = nil
                                ytPath = []
                            }
                        }
                    }
            }
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var savedList: some View {
        Group {
            if saved.isEmpty {
                ContentUnavailableView {
                    Label("No offline articles", systemImage: "arrow.down.circle")
                } description: {
                    Text("Open an article and tap the download button to store a full copy on this iPhone. Saved articles read with zero network.")
                }
            } else {
                List {
                    ForEach(saved) { item in
                        HStack(spacing: 12) {
                            Button {
                                if let parsed = item.parsedArticle {
                                    path.append(.saved(article: parsed, savedID: item.id))
                                } else {
                                    errorMessage = "The saved copy of “\(item.title)” is damaged. Refresh it or delete it and save again."
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text("Saved \(item.savedDateText) · \(item.sizeText) · \(item.imageCount) images")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Button {
                                Task { await refresh(item) }
                            } label: {
                                if refreshingID == item.id {
                                    ProgressView()
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                }
                            }
                            .disabled(refreshingID != nil)
                            .accessibilityLabel("Refresh offline copy of \(item.title)")
                        }
                    }
                    .onDelete(perform: deleteSaved)
                }
            }
        }
    }

    private var bookmarkList: some View {
        Group {
            if bookmarks.isEmpty {
                ContentUnavailableView {
                    Label("No bookmarks", systemImage: "bookmark")
                } description: {
                    Text("Bookmarks are pointers to articles. They load fresh from Wikipedia each time, unlike offline saves.")
                }
            } else {
                List {
                    ForEach(bookmarks) { bookmark in
                        Button {
                            path.append(.article(title: bookmark.title, language: bookmark.language))
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(bookmark.title)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text("Bookmarked \(bookmark.createdAt.formatted(date: .abbreviated, time: .omitted)) · \(WikiLanguage.name(for: bookmark.language))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .onDelete(perform: deleteBookmarks)
                }
            }
        }
    }

    private var historyList: some View {
        Group {
            if history.isEmpty {
                ContentUnavailableView {
                    Label("No history yet", systemImage: "clock")
                } description: {
                    Text("Articles you open will appear here for quick return trips.")
                }
            } else {
                List {
                    ForEach(history) { entry in
                        Button {
                            path.append(.article(title: entry.title, language: entry.language))
                        } label: {
                            HStack {
                                Text(entry.title)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(entry.visitedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete(perform: deleteHistory)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Clear") {
                            for entry in history {
                                modelContext.delete(entry)
                            }
                            try? modelContext.save()
                        }
                        .accessibilityLabel("Clear reading history")
                    }
                }
            }
        }
    }

    private var watchLaterList: some View {
        Group {
            if watchLater.isEmpty {
                ContentUnavailableView {
                    Label("Watch Later is empty", systemImage: "clock.badge")
                } description: {
                    Text("Save videos from the YouTube tab and they will wait here. This list lives only on this iPhone.")
                }
            } else {
                List {
                    ForEach(watchLater) { item in
                        Button {
                            selectedYTVideo = YTVideoSummary(
                                id: item.videoID,
                                title: item.title,
                                channelID: item.channelID,
                                channelTitle: item.channelTitle,
                                thumbnailURL: item.thumbnailURL,
                                publishedAt: nil,
                                durationText: item.durationText,
                                viewCountText: nil
                            )
                        } label: {
                            YTVideoRow(summary: YTVideoSummary(
                                id: item.videoID,
                                title: item.title,
                                channelID: item.channelID,
                                channelTitle: item.channelTitle,
                                thumbnailURL: item.thumbnailURL,
                                publishedAt: nil,
                                durationText: item.durationText,
                                viewCountText: nil
                            ))
                        }
                    }
                    .onDelete(perform: deleteWatchLater)
                }
            }
        }
    }

    private var ytHistoryList: some View {
        Group {
            if ytHistory.isEmpty {
                ContentUnavailableView {
                    Label("No watch history yet", systemImage: "play.rectangle")
                } description: {
                    Text("Videos you open in the YouTube app from Wiki Native will appear here.")
                }
            } else {
                List {
                    ForEach(ytHistory) { entry in
                        Button {
                            selectedYTVideo = entry.summary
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
                    .onDelete(perform: deleteYTHistory)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Clear") {
                            for entry in ytHistory {
                                modelContext.delete(entry)
                            }
                            try? modelContext.save()
                        }
                        .accessibilityLabel("Clear YouTube watch history")
                    }
                }
            }
        }
    }

    private func deleteWatchLater(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(watchLater[index])
        }
        try? modelContext.save()
    }

    private func deleteYTHistory(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(ytHistory[index])
        }
        try? modelContext.save()
    }

    private func refresh(_ item: SavedArticle) async {
        refreshingID = item.id
        defer { refreshingID = nil }
        do {
            let article = try await WikipediaAPI.shared.fetchArticle(title: item.title, language: item.language)
            let snapshot = try JSONEncoder().encode(article)
            await ImageCache.shared.deleteSavedImages(savedID: item.id)
            let imageBytes = await ImageCache.shared.saveImages(for: article, savedID: item.id)
            item.snapshotData = snapshot
            item.byteSize = snapshot.count + imageBytes
            item.imageCount = article.imageURLs.count
            item.savedAt = Date()
            try modelContext.save()
        } catch {
            errorMessage = "Refresh failed: \(error.localizedDescription)"
        }
    }

    private func deleteSaved(at offsets: IndexSet) {
        for index in offsets {
            let item = saved[index]
            Task { await ImageCache.shared.deleteSavedImages(savedID: item.id) }
            modelContext.delete(item)
        }
        try? modelContext.save()
    }

    private func deleteBookmarks(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(bookmarks[index])
        }
        try? modelContext.save()
    }

    private func deleteHistory(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(history[index])
        }
        try? modelContext.save()
    }
}
