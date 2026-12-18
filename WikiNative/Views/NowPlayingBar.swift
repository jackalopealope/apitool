import SwiftUI

/// Spotify mini-bar shown above the tab bar while something is playing
/// (or paused) in the Spotify app. Tap opens the full Now Playing view.
struct NowPlayingBar: View {
    var onTap: () -> Void

    @EnvironmentObject private var remote: SpotifyRemote

    var body: some View {
        if let nowPlaying = remote.nowPlaying, let track = nowPlaying.track {
            HStack(spacing: 12) {
                Button {
                    onTap()
                } label: {
                    HStack(spacing: 12) {
                        CachedImageView(urlString: track.artworkURL ?? "", caption: track.name)
                            .frame(width: 40, height: 40)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.displayTitle)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(track.artistsText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    Task { await remote.togglePlayPause() }
                } label: {
                    Image(systemName: nowPlaying.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                }
                .buttonStyle(.borderless)
                .disabled(remote.isPremium == false)
                .accessibilityLabel(nowPlaying.isPlaying ? "Pause" : "Play")

                Button {
                    Task { await remote.next() }
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.title3)
                }
                .buttonStyle(.borderless)
                .disabled(remote.isPremium == false)
                .accessibilityLabel("Next track")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Now playing \(track.name) by \(track.artistsText). Tap for controls.")
        }
    }
}
