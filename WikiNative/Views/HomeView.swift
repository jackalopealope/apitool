import SwiftUI
import SwiftData

struct HomeView: View {
    @Binding var path: [Route]

    @AppStorage(SettingsKey.language) private var language: String = "en"
    @Query(sort: \HistoryEntry.visitedAt, order: .reverse) private var history: [HistoryEntry]
    @Query(sort: \SavedArticle.savedAt, order: .reverse) private var saved: [SavedArticle]

    @State private var feed: FeaturedFeed?
    @State private var feedError: String?
    @State private var isLoadingFeed = false
    @State private var isLoadingRandom = false
    @State private var actionError: String?
    @State private var source: WikiSource = .wikipedia

    enum WikiSource: String, CaseIterable, Identifiable {
        case wikipedia = "Wikipedia"
        case wikidata = "Wikidata"
        case commons = "Commons"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Source", selection: $source) {
                ForEach(WikiSource.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding([.horizontal, .top])
            .padding(.bottom, 8)

            switch source {
            case .wikipedia:
                wikipediaHome
            case .wikidata:
                WikidataHomeView(path: $path)
            case .commons:
                CommonsHomeView(path: $path)
            }
        }
        .navigationTitle(source == .wikipedia ? "Wiki Native" : source.rawValue)
        .toolbar {
            if source == .wikipedia {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        path.append(.search)
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel("Search Wikipedia")
                }
            }
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
    }

    private var wikipediaHome: some View {
        List {
            Section {
                Button {
                    Task { await openRandom() }
                } label: {
                    HStack {
                        Label("Random article", systemImage: "shuffle")
                        Spacer()
                        if isLoadingRandom { ProgressView() }
                    }
                }
                .accessibilityLabel("Open a random Wikipedia article")
            }

            if let featured = feed?.tfa {
                Section("Featured article") {
                    Button {
                        path.append(.article(title: featured.displayTitle, language: language))
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            if let thumb = featured.thumbnail?.source {
                                CachedImageView(urlString: thumb, caption: featured.displayTitle)
                            }
                            Text(featured.displayTitle)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            if let extract = featured.extract {
                                Text(extract)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(5)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityLabel("Featured article: \(featured.displayTitle)")
                }
            } else if isLoadingFeed {
                Section("Featured article") {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading today's featured article…")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let feedError {
                Section("Featured article") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(feedError)
                            .foregroundStyle(.secondary)
                        Button("Retry") {
                            Task { await loadFeed() }
                        }
                    }
                }
            }

            if let onThisDay = feed?.onthisday, !onThisDay.isEmpty {
                Section("On this day") {
                    ForEach(Array(onThisDay.prefix(6))) { item in
                        Button {
                            if let title = item.pages?.first?.displayTitle {
                                path.append(.article(title: title, language: language))
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                if let year = item.year {
                                    Text(String(year))
                                        .font(.caption.bold())
                                        .foregroundStyle(.secondary)
                                }
                                Text(item.text ?? "")
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .disabled(item.pages?.first == nil)
                    }
                }
            }

            if !history.isEmpty {
                Section("Continue reading") {
                    ForEach(Array(history.prefix(5))) { entry in
                        Button {
                            path.append(.article(title: entry.title, language: entry.language))
                        } label: {
                            HStack {
                                Text(entry.title)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(entry.visitedAt.formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            if !saved.isEmpty {
                Section("Saved offline") {
                    ForEach(Array(saved.prefix(3))) { item in
                        Button {
                            if let parsed = item.parsedArticle {
                                path.append(.saved(article: parsed, savedID: item.id))
                            }
                        } label: {
                            HStack {
                                Label(item.title, systemImage: "arrow.down.circle.fill")
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(item.sizeText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .refreshable {
            await loadFeed()
        }
        .task(id: language) {
            await loadFeed()
        }
    }

    private func loadFeed() async {
        isLoadingFeed = true
        defer { isLoadingFeed = false }
        do {
            feed = try await WikipediaAPI.shared.featured(language: language)
            feedError = nil
        } catch {
            feedError = error.localizedDescription
        }
    }

    private func openRandom() async {
        isLoadingRandom = true
        defer { isLoadingRandom = false }
        do {
            let title = try await WikipediaAPI.shared.randomTitle(language: language)
            path.append(.article(title: title, language: language))
        } catch {
            actionError = error.localizedDescription
        }
    }
}
