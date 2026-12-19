import SwiftUI
import SwiftData

struct WikidataHomeView: View {
    @Binding var path: [Route]

    @Query(sort: \SavedEntity.savedAt, order: .reverse) private var savedEntities: [SavedEntity]

    @State private var query = ""
    @State private var results: [WDSearchResult] = []
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var isLoadingRandom = false

    var body: some View {
        List {
            Section {
                Button {
                    Task { await openRandom() }
                } label: {
                    HStack {
                        Label("Random entity", systemImage: "shuffle")
                        Spacer()
                        if isLoadingRandom { ProgressView() }
                    }
                }
                .accessibilityLabel("Open a random Wikidata entity")
            }

            if isSearching {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Searching Wikidata…")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(.secondary)
                }
            } else if !results.isEmpty {
                Section("Results") {
                    ForEach(results) { result in
                        Button {
                            path.append(.entity(id: result.id))
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(result.label)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(result.id)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                if let description = result.entityDescription {
                                    Text(description)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            } else if query.trimmingCharacters(in: .whitespaces).isEmpty {
                Section {
                    Text("Wikidata is the structured database behind Wikipedia: people, places, works, and the facts that connect them. Search for anything, or open a random entity.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Text("No entities match “\(query)”.")
                        .foregroundStyle(.secondary)
                }
            }

            if !savedEntities.isEmpty {
                Section("Saved offline") {
                    ForEach(Array(savedEntities.prefix(5))) { item in
                        Button {
                            if let entity = item.parsedEntity {
                                path.append(.savedEntity(entity: entity, savedID: item.id))
                            }
                        } label: {
                            HStack {
                                Label(item.label, systemImage: "arrow.down.circle.fill")
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(item.entityID)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Search Wikidata")
        .onChange(of: query) { _, newValue in
            Task { await runSearch(newValue) }
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { errorMessage != nil && results.isEmpty && !isSearching },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func runSearch(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            errorMessage = nil
            return
        }
        try? await Task.sleep(nanoseconds: 350_000_000)
        guard trimmed == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        isSearching = true
        defer { isSearching = false }
        do {
            results = try await WikidataAPI.shared.search(query: trimmed)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openRandom() async {
        isLoadingRandom = true
        defer { isLoadingRandom = false }
        do {
            let id = try await WikidataAPI.shared.randomEntityID()
            path.append(.entity(id: id))
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct EntityDetailView: View {
    @Binding var path: [Route]

    private let entityID: String
    private let offlineEntity: WDEntity?
    private let savedID: UUID?

    @Environment(\.modelContext) private var modelContext
    @Query private var savedEntities: [SavedEntity]

    @State private var entity: WDEntity?
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var loadToken = 0
    @State private var isSaving = false
    @State private var saveMessage: String?
    @State private var loadingFileTitle: String?
    @State private var showAllSitelinks = false

    init(entityID: String, path: Binding<[Route]>) {
        self._path = path
        self.entityID = entityID
        self.offlineEntity = nil
        self.savedID = nil
    }

    init(entity: WDEntity, savedID: UUID, path: Binding<[Route]>) {
        self._path = path
        self.entityID = entity.id
        self.offlineEntity = entity
        self.savedID = savedID
        self._entity = State(initialValue: entity)
    }

    private var isOffline: Bool { offlineEntity != nil }

    private var existingSave: SavedEntity? {
        savedEntities.first { $0.entityID == entityID }
    }

    var body: some View {
        Group {
            if let entity {
                detail(entity)
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("Could not load entity", systemImage: "exclamationmark.triangle")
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
                    Text("Loading \(entityID)…")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(entity?.label ?? entityID)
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
        .task(id: loadToken) {
            await load()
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
                .disabled(entity == nil || isSaving)
                .accessibilityLabel(existingSave == nil ? "Save entity offline" : "Refresh offline save")
            }
            if let entity, let url = URL(string: "https://www.wikidata.org/wiki/\(entity.id)") {
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share Wikidata link")
            }
        }
    }

    private func detail(_ entity: WDEntity) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(entity.label)
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    if let description = entity.entityDescription {
                        Text(description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Text(entity.id)
                            .font(.caption.monospaced())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                        if isOffline {
                            Label("Offline", systemImage: "arrow.down.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !entity.aliases.isEmpty {
                        Text("Also known as: \(entity.aliases.joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .listRowSeparator(.hidden)

                if let imageURL = entity.imageURLString {
                    Button {
                        if let fileName = entity.imageFileName {
                            Task { await openCommonsFile(fileName: fileName) }
                        }
                    } label: {
                        CachedImageView(urlString: imageURL, savedID: savedID, caption: entity.label)
                    }
                    .buttonStyle(.plain)
                    .listRowSeparator(.hidden)
                    .accessibilityLabel("Open image on Wikimedia Commons")
                }
            }

            if let category = entity.commonsCategory {
                Section {
                    Button {
                        Task { await openCommonsCategory(category) }
                    } label: {
                        Label("Commons category: \(category)", systemImage: "photo.on.rectangle.angled")
                    }
                }
            }

            ForEach(entity.claimGroups) { group in
                Section(group.propertyLabel) {
                    ForEach(group.values) { value in
                        valueRow(value)
                    }
                }
            }

            if !entity.sitelinks.isEmpty {
                Section("Wikipedia articles") {
                    let visible = showAllSitelinks ? entity.sitelinks : Array(entity.sitelinks.prefix(8))
                    ForEach(visible) { link in
                        Button {
                            openSitelink(link)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(link.title)
                                        .foregroundStyle(.primary)
                                    Text(link.displayName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    if entity.sitelinks.count > 8 {
                        Button(showAllSitelinks ? "Show fewer" : "Show all \(entity.sitelinks.count) articles") {
                            showAllSitelinks.toggle()
                        }
                    }
                }
            }

            Section {
                Text("Source: Wikidata (\(entity.id)). Data is available under CC0. Rendered natively by Wiki Native; no web engine is used.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func valueRow(_ value: WDValue) -> some View {
        switch value.kind {
        case .entity:
            Button {
                if let target = value.target {
                    path.append(.entity(id: target))
                }
            } label: {
                HStack {
                    Text(value.displayText)
                        .foregroundStyle(.primary)
                    Spacer()
                    if let target = value.target {
                        Text(target)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        case .commonsMedia:
            Button {
                if let target = value.target {
                    Task { await openCommonsFile(fileName: target) }
                }
            } label: {
                HStack {
                    Label(value.displayText, systemImage: "photo")
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Spacer()
                    if loadingFileTitle == value.target {
                        ProgressView()
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        case .url:
            Text(value.displayText)
                .font(.subheadline)
                .textSelection(.enabled)
        case .coordinate, .text, .other:
            Text(value.displayText)
                .textSelection(.enabled)
        }
    }

    private func openSitelink(_ link: WDSitelink) {
        if link.site == "commonswiki" {
            Task { await openCommonsCategory(link.title) }
            return
        }
        guard let language = link.languageCode else { return }
        path.append(.article(title: link.title, language: language))
    }

    private func openCommonsFile(fileName: String) async {
        loadingFileTitle = fileName
        defer { loadingFileTitle = nil }
        do {
            let file = try await CommonsAPI.shared.file(title: fileName)
            path.append(.commonsFile(file: file))
        } catch {
            saveMessage = "Could not load that Commons file: \(error.localizedDescription)"
        }
    }

    private func openCommonsCategory(_ category: String) async {
        do {
            let files = try await CommonsAPI.shared.categoryFiles(category: category)
            if let first = files.first {
                path.append(.commonsFile(file: first))
            } else {
                saveMessage = "No image files found in that Commons category."
            }
        } catch {
            saveMessage = "Could not load that Commons category: \(error.localizedDescription)"
        }
    }

    private func load() async {
        if let offlineEntity {
            entity = offlineEntity
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            entity = try await WikidataAPI.shared.fetchEntity(id: entityID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveOffline() async {
        guard let entity else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            let snapshot = try JSONEncoder().encode(entity)
            if let existing = existingSave {
                existing.snapshotData = snapshot
                existing.label = entity.label
                existing.entityDescription = entity.entityDescription
                existing.savedAt = Date()
                var bytes = snapshot.count
                if let imageURL = entity.imageURLString {
                    bytes += await ImageCache.shared.saveImage(urlString: imageURL, savedID: existing.id)
                }
                existing.byteSize = bytes
                try modelContext.save()
                saveMessage = "Offline copy of “\(entity.label)” refreshed. It now reads with zero network."
            } else {
                let saved = SavedEntity(entity: entity, snapshotData: snapshot)
                modelContext.insert(saved)
                try modelContext.save()
                var bytes = snapshot.count
                if let imageURL = entity.imageURLString {
                    bytes += await ImageCache.shared.saveImage(urlString: imageURL, savedID: saved.id)
                }
                saved.byteSize = bytes
                try modelContext.save()
                saveMessage = "“\(entity.label)” saved offline. Find it in Library → Entities."
            }
        } catch {
            saveMessage = "Saving failed: \(error.localizedDescription)"
        }
    }
}
