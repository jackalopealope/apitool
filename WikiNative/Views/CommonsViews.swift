import SwiftUI
import SwiftData

struct CommonsHomeView: View {
    @Binding var path: [Route]

    @Query(sort: \SavedCommonsFile.savedAt, order: .reverse) private var savedFiles: [SavedCommonsFile]

    @State private var query = ""
    @State private var potd: CommonsFile?
    @State private var files: [CommonsFile] = []
    @State private var isLoading = false
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var showingRandom = false

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let potd {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Picture of the day")
                            .font(.headline)
                        Button {
                            path.append(.commonsFile(file: potd))
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                CachedImageView(urlString: potd.previewURL, caption: potd.displayTitle)
                                Text(potd.displayTitle)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Picture of the day: \(potd.displayTitle)")
                    }
                }

                HStack {
                    Text(showingRandom ? "Random files" : (query.isEmpty ? "Featured pictures" : "Search results"))
                        .font(.headline)
                    Spacer()
                    Button {
                        Task { await loadRandom() }
                    } label: {
                        Label("Random", systemImage: "shuffle")
                            .font(.subheadline)
                    }
                    .accessibilityLabel("Show random Commons files")
                }

                if isLoading || isSearching {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(isSearching ? "Searching Commons…" : "Loading…")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else if let errorMessage {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                        Button("Retry") {
                            Task { await loadHome() }
                        }
                    }
                } else if files.isEmpty {
                    Text(query.isEmpty
                         ? "Wikimedia Commons is the free media library behind Wikipedia: millions of photos, diagrams, and recordings, all natively browsable here."
                         : "No image files match “\(query)”.")
                        .foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(files) { file in
                            Button {
                                path.append(.commonsFile(file: file))
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    CachedImageView(urlString: file.previewURL, caption: file.displayTitle)
                                    Text(file.displayTitle)
                                        .font(.caption)
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(file.displayTitle)
                        }
                    }
                }

                if !savedFiles.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Saved offline")
                            .font(.headline)
                        ForEach(Array(savedFiles.prefix(5))) { item in
                            Button {
                                if let file = item.parsedFile {
                                    path.append(.savedCommons(file: file, savedID: item.id))
                                }
                            } label: {
                                HStack {
                                    Label(item.title, systemImage: "arrow.down.circle.fill")
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(item.sizeText)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding()
        }
        .searchable(text: $query, prompt: "Search Wikimedia Commons")
        .onChange(of: query) { _, newValue in
            Task { await runSearch(newValue) }
        }
        .task {
            await loadHome()
        }
        .refreshable {
            await loadHome()
        }
    }

    private func loadHome() async {
        isLoading = true
        defer { isLoading = false }
        showingRandom = false
        do {
            async let potdTask = CommonsAPI.shared.pictureOfTheDay()
            async let featuredTask = CommonsAPI.shared.featuredPictures()
            potd = try await potdTask
            files = try await featuredTask
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadRandom() async {
        isLoading = true
        defer { isLoading = false }
        do {
            files = try await CommonsAPI.shared.randomFiles()
            showingRandom = true
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runSearch(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showingRandom = false
            await loadHome()
            return
        }
        try? await Task.sleep(nanoseconds: 350_000_000)
        guard trimmed == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        isSearching = true
        defer { isSearching = false }
        do {
            files = try await CommonsAPI.shared.search(query: trimmed)
            showingRandom = false
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct CommonsFileDetailView: View {
    @Binding var path: [Route]

    private let file: CommonsFile
    private let savedID: UUID?

    @Environment(\.modelContext) private var modelContext
    @Query private var savedFiles: [SavedCommonsFile]

    @State private var isSaving = false
    @State private var saveMessage: String?

    init(file: CommonsFile, savedID: UUID? = nil, path: Binding<[Route]>) {
        self._path = path
        self.file = file
        self.savedID = savedID
    }

    private var isOffline: Bool { savedID != nil }

    private var existingSave: SavedCommonsFile? {
        savedFiles.first { $0.title == file.title }
    }

    var body: some View {
        List {
            Section {
                CachedImageView(urlString: file.previewURL, savedID: savedID, caption: file.displayTitle)
                    .listRowSeparator(.hidden)
                VStack(alignment: .leading, spacing: 6) {
                    Text(file.displayTitle)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    if isOffline {
                        Label("Offline", systemImage: "arrow.down.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .listRowSeparator(.hidden)
            }

            if let description = file.fileDescription {
                Section("Description") {
                    Text(description)
                        .textSelection(.enabled)
                }
            }

            Section("Details") {
                if let author = file.author {
                    detailRow("Author", author)
                }
                if let license = file.license {
                    detailRow("License", license)
                }
                if let dimensions = file.dimensionsText {
                    detailRow("Dimensions", dimensions)
                }
                if let size = file.sizeText {
                    detailRow("File size", size)
                }
                if let dateText = file.dateText {
                    detailRow("Date", dateText)
                }
                if let mime = file.mime {
                    detailRow("Type", mime)
                }
            }

            Section {
                Text("Source: Wikimedia Commons. License terms are shown above. Rendered natively by Wiki Native; no web engine is used.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Commons file")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .alert("Offline save", isPresented: Binding(
            get: { saveMessage != nil },
            set: { if !$0 { saveMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveMessage ?? "")
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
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
                .disabled(isSaving)
                .accessibilityLabel(existingSave == nil ? "Save file offline" : "Refresh offline save")
            }
            if let url = URL(string: "https://commons.wikimedia.org/wiki/\(file.title.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file.title)") {
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share Commons link")
            }
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .font(.subheadline)
    }

    private func saveOffline() async {
        isSaving = true
        defer { isSaving = false }
        do {
            let snapshot = try JSONEncoder().encode(file)
            if let existing = existingSave {
                existing.snapshotData = snapshot
                existing.savedAt = Date()
                let imageBytes = await ImageCache.shared.saveImage(urlString: file.previewURL, savedID: existing.id)
                existing.byteSize = snapshot.count + imageBytes
                try modelContext.save()
                saveMessage = "Offline copy of “\(file.displayTitle)” refreshed. It now opens with zero network."
            } else {
                let saved = SavedCommonsFile(file: file, snapshotData: snapshot)
                modelContext.insert(saved)
                try modelContext.save()
                let imageBytes = await ImageCache.shared.saveImage(urlString: file.previewURL, savedID: saved.id)
                saved.byteSize = snapshot.count + imageBytes
                try modelContext.save()
                saveMessage = "“\(file.displayTitle)” saved offline. Find it in Library → Media."
            }
        } catch {
            saveMessage = "Saving failed: \(error.localizedDescription)"
        }
    }
}
