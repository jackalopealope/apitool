import SwiftUI
import SwiftData
import UIKit

struct ArticleView: View {
    @Binding var path: [Route]

    private let initialTitle: String
    private let language: String
    private let offlineArticle: ParsedArticle?
    private let savedID: UUID?

    @Environment(\.modelContext) private var modelContext
    @Query private var bookmarks: [Bookmark]
    @Query private var savedArticles: [SavedArticle]
    @AppStorage(SettingsKey.strictExternalLinks) private var strictExternalLinks: Bool = true

    @State private var article: ParsedArticle?
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var loadToken = 0
    @State private var showTOC = false
    @State private var pendingExternalURL: URL?
    @State private var showExternalConfirm = false
    @State private var saveMessage: String?
    @State private var isSaving = false
    @State private var scrollProxy: ScrollViewProxy?

    init(title: String, language: String, path: Binding<[Route]>) {
        self._path = path
        self.initialTitle = title
        self.language = language
        self.offlineArticle = nil
        self.savedID = nil
    }

    init(article: ParsedArticle, savedID: UUID, path: Binding<[Route]>) {
        self._path = path
        self.initialTitle = article.title
        self.language = article.language
        self.offlineArticle = article
        self.savedID = savedID
        self._article = State(initialValue: article)
    }

    private var isOffline: Bool { offlineArticle != nil }

    private var existingBookmark: Bookmark? {
        bookmarks.first { $0.title == (article?.title ?? initialTitle) && $0.language == language }
    }

    private var existingSave: SavedArticle? {
        savedArticles.first { $0.title == (article?.title ?? initialTitle) && $0.language == language }
    }

    var body: some View {
        Group {
            if let article {
                reader(article)
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("Could not load article", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("Retry") {
                        self.errorMessage = nil
                        loadToken += 1
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Loading \(initialTitle)…")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(article?.title ?? initialTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .sheet(isPresented: $showTOC) { tocSheet }
        .confirmationDialog("External link", isPresented: $showExternalConfirm, titleVisibility: .visible) {
            Button("Open in Browser") {
                if let url = pendingExternalURL {
                    UIApplication.shared.open(url)
                }
            }
            Button("Copy Link") {
                if let url = pendingExternalURL {
                    UIPasteboard.general.string = url.absoluteString
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This link leaves Wiki Native and opens in your default browser. Wiki Native never shows web pages inside the app.")
        }
        .alert("Offline save", isPresented: Binding(
            get: { saveMessage != nil },
            set: { if !$0 { saveMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveMessage ?? "")
        }
        .task(id: loadToken) {
            await load()
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if let article, !article.sections.isEmpty {
                Button {
                    showTOC = true
                } label: {
                    Image(systemName: "list.bullet")
                }
                .accessibilityLabel("Table of contents")
            }
            Button {
                toggleBookmark()
            } label: {
                Image(systemName: existingBookmark == nil ? "bookmark" : "bookmark.fill")
            }
            .accessibilityLabel(existingBookmark == nil ? "Add bookmark" : "Remove bookmark")
            if !isOffline {
                Button {
                    Task { await saveOffline() }
                } label: {
                    if isSaving {
                        ProgressView()
                    } else {
                        Image(systemName: existingSave == nil ? "arrow.down.circle" : "checkmark.circle.fill")
                    }
                }
                .disabled(article == nil || isSaving)
                .accessibilityLabel(existingSave == nil ? "Save article offline" : "Refresh offline save")
            }
            if let article, let wikidataID = article.wikidataID {
                Button {
                    path.append(.entity(id: wikidataID))
                } label: {
                    Image(systemName: "atom")
                }
                .accessibilityLabel("Open Wikidata entity \(wikidataID)")
            }
            if let article, let url = URL(string: article.sourceURL) {
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share article link")
            }
        }
    }

    private func reader(_ article: ParsedArticle) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header(article)
                    ForEach(article.blocks) { block in
                        BlockView(block: block, savedID: savedID)
                    }
                    footer(article)
                }
                .padding()
            }
            .environment(\.openURL, OpenURLAction { url in
                handleOpen(url, proxy: proxy)
                return .handled
            })
            .onAppear { scrollProxy = proxy }
        }
    }

    private func header(_ article: ParsedArticle) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(article.displayTitle)
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                Label(WikiLanguage.name(for: article.language), systemImage: "globe")
                if isOffline {
                    Label("Offline", systemImage: "arrow.down.circle.fill")
                }
                if article.isDisambiguation {
                    Label("Disambiguation", systemImage: "arrow.triangle.branch")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if article.isDisambiguation {
                Text("This title can mean several things. Tap the one you meant.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func footer(_ article: ParsedArticle) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text("Source: Wikipedia (\(article.language)). Text is available under CC BY-SA. Rendered natively by Wiki Native; no web engine is used.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 8)
    }

    private var tocSheet: some View {
        NavigationStack {
            List(article?.sections ?? []) { section in
                Button {
                    showTOC = false
                    Task {
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        withAnimation {
                            scrollProxy?.scrollTo(section.anchor, anchor: .top)
                        }
                    }
                } label: {
                    Text(section.title)
                        .padding(.leading, CGFloat(max(0, section.level - 2)) * 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityLabel("Go to section \(section.title)")
            }
            .navigationTitle("Contents")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { showTOC = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Link handling

    private func handleOpen(_ url: URL, proxy: ScrollViewProxy) {
        guard url.scheme == "wikinative" else {
            presentExternal(url)
            return
        }
        let value = WikiLinkURL.decodePath(url)
        switch url.host {
        case "article":
            path.append(.article(title: value, language: article?.language ?? language))
        case "anchor":
            withAnimation {
                proxy.scrollTo(value, anchor: .top)
            }
        case "external":
            if let external = URL(string: value) {
                presentExternal(external)
            }
        default:
            break
        }
    }

    private func presentExternal(_ url: URL) {
        if strictExternalLinks {
            pendingExternalURL = url
            showExternalConfirm = true
        } else {
            UIApplication.shared.open(url)
        }
    }

    // MARK: - Loading and library actions

    private func load() async {
        if let offlineArticle {
            article = offlineArticle
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let fetched = try await WikipediaAPI.shared.fetchArticle(title: initialTitle, language: language)
            article = fetched
            recordHistory(for: fetched)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func recordHistory(for article: ParsedArticle) {
        let descriptor = FetchDescriptor<HistoryEntry>()
        if let all = try? modelContext.fetch(descriptor) {
            for entry in all where entry.title == article.title && entry.language == article.language {
                modelContext.delete(entry)
            }
        }
        modelContext.insert(HistoryEntry(title: article.title, language: article.language))
        try? modelContext.save()
    }

    private func toggleBookmark() {
        let title = article?.title ?? initialTitle
        if let existing = existingBookmark {
            modelContext.delete(existing)
        } else {
            modelContext.insert(Bookmark(title: title, language: language))
        }
        try? modelContext.save()
    }

    private func saveOffline() async {
        guard let article else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            let snapshot = try JSONEncoder().encode(article)
            if let existing = existingSave {
                await ImageCache.shared.deleteSavedImages(savedID: existing.id)
                let imageBytes = await ImageCache.shared.saveImages(for: article, savedID: existing.id)
                existing.snapshotData = snapshot
                existing.byteSize = snapshot.count + imageBytes
                existing.imageCount = article.imageURLs.count
                existing.savedAt = Date()
                try modelContext.save()
                saveMessage = "Offline copy of “\(article.title)” refreshed (\(existing.sizeText)). It now reads with zero network."
            } else {
                let saved = SavedArticle(article: article, snapshotData: snapshot, byteSize: snapshot.count, imageCount: 0)
                modelContext.insert(saved)
                try modelContext.save()
                let imageBytes = await ImageCache.shared.saveImages(for: article, savedID: saved.id)
                saved.byteSize = snapshot.count + imageBytes
                saved.imageCount = article.imageURLs.count
                try modelContext.save()
                saveMessage = "“\(article.title)” saved offline (\(saved.sizeText), \(saved.imageCount) images). Find it in Library → Saved."
            }
        } catch {
            saveMessage = "Saving failed: \(error.localizedDescription)"
        }
    }
}
