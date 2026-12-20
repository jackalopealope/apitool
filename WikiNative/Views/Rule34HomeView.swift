import SwiftUI

struct Rule34HomeView: View {
    @EnvironmentObject private var router: AppRouter
    @AppStorage("rule34.accountBlacklist") private var accountBlacklist = ""
    @State private var query = ""
    @State private var tagSuggestions: [R34TagSuggestion] = []
    @State private var posts: [R34Post] = []
    @State private var page = 0
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var errorMessage: String?
    @State private var selectedPost: R34Post?
    @State private var hasCredentials = false

    var body: some View {
        Group {
            if !hasCredentials {
                ContentUnavailableView {
                    Label("Rule34.xxx setup required", systemImage: "key")
                } description: {
                    Text("Add your Rule34.xxx user ID and API key in Settings. Credentials are stored in the iOS Keychain.")
                } actions: {
                    Button("Open Settings") { router.openSettings() }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                content
            }
        }
        .navigationTitle("Rule34.xxx")
        .onAppear { refreshCredentialState() }
        .sheet(item: $selectedPost) { post in
            NavigationStack {
                Rule34PostDetailView(post: post)
            }
        }
    }

    private var content: some View {
        List {
            Section {
                HStack {
                    TextField("Search tags (space-separated)", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { Task { await search(reset: true) } }
                        .task(id: currentTag) {
                            tagSuggestions = []
                            guard currentTag.count >= 2 else { return }
                            do {
                                try await Task.sleep(nanoseconds: 300_000_000)
                                let matches = try await Rule34API.shared.autocomplete(query: currentTag)
                                guard !Task.isCancelled else { return }
                                tagSuggestions = Array(matches.prefix(8))
                            } catch {
                                if !Task.isCancelled { tagSuggestions = [] }
                            }
                        }
                    Button {
                        Task { await search(reset: true) }
                    } label: {
                        if isSearching { ProgressView() } else { Image(systemName: "magnifyingglass") }
                    }
                    .disabled(isSearching)
                    .accessibilityLabel("Search Rule34.xxx")
                }
                Text("Use Rule34.xxx tag syntax. Search is sent only when you submit.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !tagSuggestions.isEmpty {
                Section("Tag suggestions") {
                    ForEach(tagSuggestions) { suggestion in
                        Button {
                            applySuggestion(suggestion)
                        } label: {
                            HStack {
                                Text(suggestion.label)
                                Spacer()
                                Image(systemName: "arrow.up.left")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.secondary)
                    Button("Retry") { Task { await search(reset: true) } }
                }
            }

            if hasSearched {
                Section("Posts · page \(page + 1)") {
                    if posts.isEmpty && !isSearching {
                        ContentUnavailableView("No posts found", systemImage: "photo", description: Text("Try different tags."))
                    }
                    ForEach(posts) { post in
                        Button { selectedPost = post } label: {
                            HStack(spacing: 12) {
                                AsyncImage(url: post.imageURL) { phase in
                                    if let image = phase.image {
                                        image.resizable().scaledToFill()
                                    } else if phase.error != nil {
                                        Image(systemName: "photo").foregroundStyle(.secondary)
                                    } else {
                                        ProgressView()
                                    }
                                }
                                .frame(width: 112, height: 84)
                                .clipped()
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("Post #\(post.id)").font(.headline)
                                    Text("Rating: \(post.rating ?? "unknown")")
                                        .font(.caption).foregroundStyle(.secondary)
                                    Text("Score: \(post.score ?? 0) · \(post.dimensions)")
                                        .font(.caption2).foregroundStyle(.secondary)
                                    Text(post.tagList.prefix(8).joined(separator: " "))
                                        .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if !posts.isEmpty {
                        Button {
                            Task { await search(reset: false) }
                        } label: {
                            HStack {
                                Text("Load next page")
                                Spacer()
                                if isSearching { ProgressView() }
                            }
                        }
                        .disabled(isSearching)
                    }
                }
            } else {
                Section {
                    Text("Enter tags to search Rule34.xxx.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .refreshable { await search(reset: true) }
    }

    private var currentTag: String {
        query.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
    }

    private func applySuggestion(_ suggestion: R34TagSuggestion) {
        if let boundary = query.lastIndex(where: { $0.isWhitespace }) {
            query = String(query[...boundary]) + suggestion.value + " "
        } else {
            query = suggestion.value + " "
        }
        tagSuggestions = []
    }

    private func refreshCredentialState() {
        hasCredentials = KeychainStore.hasValue(for: .rule34APIKey)
            && KeychainStore.hasValue(for: .rule34UserID)
    }

    private func search(reset: Bool) async {
        if reset {
            page = 0
            posts = []
            hasSearched = true
        } else {
            page += 1
        }
        isSearching = true
        defer { isSearching = false }
        do {
            let found = try await Rule34API.shared.search(tags: query, blacklist: accountBlacklist, page: page)
            if reset {
                posts = found
            } else {
                let existing = Set(posts.map(\.id))
                posts.append(contentsOf: found.filter { !existing.contains($0.id) })
            }
            errorMessage = nil
        } catch {
            if !reset { page = max(0, page - 1) }
            errorMessage = error.localizedDescription
        }
    }
}

struct Rule34PostDetailView: View {
    let post: R34Post
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                AsyncImage(url: post.imageURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit()
                    } else if phase.error != nil {
                        ContentUnavailableView("Image unavailable", systemImage: "photo")
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 220)
                    }
                }
                Text("Post #\(post.id)").font(.headline)
                Text("Rating: \(post.rating ?? "unknown") · Score: \(post.score ?? 0)")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(post.tagList.joined(separator: " "))
                    .font(.footnote)
            }
            .padding()
        }
        .navigationTitle("Rule34 Post")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
            }
        }
    }
}
