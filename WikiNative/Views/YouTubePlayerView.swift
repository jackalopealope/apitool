import SwiftUI
import AVKit
import AVFoundation

/// In-app YouTube playback with AVPlayer over direct stream URLs.
/// No web view and no embedded player page — the stream resolver
/// fetches media URLs and AVFoundation does the rest.
struct YouTubePlayerView: View {
    let videoID: String
    let startSeconds: Int
    @Binding var seekRequest: Int?
    var onPosition: (Int) -> Void
    var onOpenInApp: (Int) -> Void

    @State private var player: AVPlayer?
    @State private var qualityLabel: String?
    @State private var errorMessage: String?
    @State private var isLoading = true
    @State private var loadToken = 0
    @State private var timeObserver: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                Color.black
                if let player {
                    VideoPlayer(player: player)
                } else if let errorMessage {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.white.opacity(0.7))
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.85))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                        HStack(spacing: 12) {
                            Button("Retry") {
                                self.errorMessage = nil
                                loadToken += 1
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Open in YouTube app") {
                                onOpenInApp(currentSeconds())
                            }
                            .buttonStyle(.bordered)
                            .tint(.white)
                        }
                    }
                    .padding()
                } else {
                    VStack(spacing: 10) {
                        ProgressView()
                            .tint(.white)
                        Text("Resolving stream…")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            HStack(spacing: 12) {
                if let qualityLabel {
                    Label(qualityLabel, systemImage: "play.rectangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    onOpenInApp(currentSeconds())
                } label: {
                    Label("YouTube app", systemImage: "arrow.up.forward.app")
                        .font(.subheadline)
                }
                .accessibilityLabel("Continue in the YouTube app at the current position")
            }
        }
        .task(id: loadToken) {
            await load()
        }
        .onChange(of: seekRequest) { _, seconds in
            guard let seconds, let player else { return }
            player.seek(to: CMTime(seconds: Double(seconds), preferredTimescale: 600))
            player.play()
            seekRequest = nil
        }
        .onDisappear {
            savePosition()
            player?.pause()
            if let timeObserver, let player {
                player.removeTimeObserver(timeObserver)
            }
            timeObserver = nil
        }
    }

    private func currentSeconds() -> Int {
        guard let player else { return startSeconds }
        let seconds = CMTimeGetSeconds(player.currentTime())
        return seconds.isFinite ? Int(seconds) : startSeconds
    }

    private func savePosition() {
        let seconds = currentSeconds()
        if seconds > 0 {
            onPosition(seconds)
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            // Playback still works with the default session; ignore.
        }
        do {
            let stream = try await YouTubeStreamResolver.shared.resolve(videoID: videoID)
            let item = try await makePlayerItem(for: stream)
            let newPlayer = AVPlayer(playerItem: item)
            newPlayer.allowsExternalPlayback = true
            player = newPlayer
            qualityLabel = stream.qualityLabel
            errorMessage = nil
            if startSeconds > 0 {
                await newPlayer.seek(to: CMTime(seconds: Double(startSeconds), preferredTimescale: 600))
            }
            newPlayer.play()
            installTimeObserver(on: newPlayer)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func installTimeObserver(on player: AVPlayer) {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 5, preferredTimescale: 600),
            queue: .main
        ) { time in
            let seconds = CMTimeGetSeconds(time)
            if seconds.isFinite, seconds > 0 {
                onPosition(Int(seconds))
            }
        }
    }

    private func makePlayerItem(for stream: YTStream) async throws -> AVPlayerItem {
        switch stream {
        case .hls(let url), .progressive(let url, _):
            return AVPlayerItem(url: url)
        case .adaptive(let videoURL, let audioURL, _):
            let videoAsset = AVURLAsset(url: videoURL)
            let audioAsset = AVURLAsset(url: audioURL)
            let composition = AVMutableComposition()
            let duration = try await videoAsset.load(.duration)
            let range = CMTimeRange(start: .zero, duration: duration)
            if let videoTrack = try await videoAsset.loadTracks(withMediaType: .video).first,
               let compositionVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try compositionVideo.insertTimeRange(range, of: videoTrack, at: .zero)
            }
            if let audioTrack = try await audioAsset.loadTracks(withMediaType: .audio).first,
               let compositionAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try compositionAudio.insertTimeRange(range, of: audioTrack, at: .zero)
            }
            return AVPlayerItem(asset: composition)
        }
    }
}
