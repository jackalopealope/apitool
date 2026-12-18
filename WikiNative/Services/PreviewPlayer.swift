import Foundation
import AVFoundation

/// Plays Spotify's 30-second preview clips (browse mode / free accounts).
/// Full playback always happens in the Spotify app via App Remote or
/// the Web API; previews are the only audio Wiki Native plays itself.
@MainActor
final class PreviewPlayer: ObservableObject {
    @Published private(set) var playingTrackID: String?
    @Published private(set) var isPlaying = false

    private var player: AVPlayer?
    private var endObserver: NSObjectProtocol?

    func toggle(track: SPTrack) {
        if playingTrackID == track.id {
            if isPlaying {
                player?.pause()
                isPlaying = false
            } else {
                player?.play()
                isPlaying = true
            }
            return
        }
        guard let preview = track.previewURL, let url = URL(string: preview) else { return }
        stop()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            // Preview still attempts to play with the default session.
        }
        let item = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: item)
        playingTrackID = track.id
        isPlaying = true
        player?.play()
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stop()
            }
        }
    }

    func stop() {
        player?.pause()
        player = nil
        playingTrackID = nil
        isPlaying = false
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
    }

    func isPlayingTrack(_ track: SPTrack) -> Bool {
        playingTrackID == track.id && isPlaying
    }

    func isLoadedTrack(_ track: SPTrack) -> Bool {
        playingTrackID == track.id
    }
}
