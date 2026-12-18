import SwiftUI
import UIKit

/// Loads an image from the offline saved folder first, then the disk cache,
/// then the network. Used instead of a plain AsyncImage so saved articles
/// render with zero network.
struct CachedImageView: View {
    let urlString: String
    var savedID: UUID?
    var caption: String = ""

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else if failed {
                ZStack {
                    Color.secondary.opacity(0.12)
                    VStack(spacing: 6) {
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                        Text("Image unavailable offline")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                }
                .frame(minHeight: 120)
            } else {
                ZStack {
                    Color.secondary.opacity(0.12)
                    ProgressView()
                }
                .frame(minHeight: 120)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityLabel(caption.isEmpty ? "Article image" : caption)
        .task(id: urlString) {
            await load()
        }
    }

    private func load() async {
        failed = false
        if let savedID, let data = await ImageCache.shared.savedData(for: urlString, savedID: savedID),
           let loaded = UIImage(data: data) {
            image = loaded
            return
        }
        do {
            let data = try await ImageCache.shared.data(for: urlString)
            if let loaded = UIImage(data: data) {
                image = loaded
            } else {
                failed = true
            }
        } catch {
            failed = true
        }
    }
}
