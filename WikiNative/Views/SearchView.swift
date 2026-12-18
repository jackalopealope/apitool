import SwiftUI

struct SearchView: View {
    @Binding var path: [Route]

    @AppStorage(SettingsKey.language) private var language: String = "en"

    @State private var query = ""
    @State private var suggestions: [String] = []
    @State private var results: [SearchResultItem] = []
    @State private var isSearching = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                ContentUnavailableView {
                    Label("Search Wikipedia", systemImage: "magnifyingglass")
                } description: {
                    Text("Search the \(WikiLanguage.name(for: language)) Wikipedia. Results open natively in Wiki Native.")
                }
            } else {
                if !suggestions.isEmpty {
                    Section("Suggestions") {
                        ForEach(suggestions, id: \.self) { suggestion in
                            Button {
                                path.append(.article(title: suggestion, language: language))
                            } label: {
                                Label(suggestion, systemImage: "text.magnifyingglass")
                                    .foregroundStyle(.primary)
                            }
                        }
                    }
                }
                Section("Results") {
                    if isSearching {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Searching…")
                                .foregroundStyle(.secondary)
                        }
                    } else if let errorMessage {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(errorMessage)
                                .foregroundStyle(.secondary)
                            Button("Retry") {
                                Task { await runSearch() }
                            }
                        }
                    } else if results.isEmpty {
                        Text("No results for “\(query)”.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(results) { result in
                            Button {
                                path.append(.article(title: result.title, language: language))
                            } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    ThumbnailView(urlString: result.thumbnailURL)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(result.title)
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                        if let extract = result.extract, !extract.isEmpty {
                                            Text(extract)
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(3)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .accessibilityLabel("\(result.title). \(result.extract ?? "")")
                        }
                    }
                }
            }
        }
        .navigationTitle("Search")
        .searchable(text: $query, prompt: "Search Wikipedia")
        .onSubmit(of: .search) {
            Task { await runSearch() }
        }
        .task(id: query) {
            await debouncedSearch()
        }
    }

    private func debouncedSearch() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            suggestions = []
            results = []
            errorMessage = nil
            return
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        guard !Task.isCancelled else { return }
        await runSearch()
    }

    private func runSearch() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        defer { isSearching = false }
        do {
            async let fetchedSuggestions = WikipediaAPI.shared.suggestions(query: trimmed, language: language)
            async let fetchedResults = WikipediaAPI.shared.search(query: trimmed, language: language)
            suggestions = try await fetchedSuggestions
            results = try await fetchedResults
            errorMessage = nil
        } catch {
            if !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct ThumbnailView: View {
    let urlString: String?

    var body: some View {
        Group {
            if let urlString, let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        placeholder
                    default:
                        placeholder.overlay { ProgressView() }
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        Color.secondary.opacity(0.12)
            .overlay {
                Image(systemName: "doc.text")
                    .foregroundStyle(.secondary)
            }
    }
}
