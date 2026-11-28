import AVFoundation

/// Playback. At the end of the file AVAudioPlayer stops by itself and returns to 0.
final class Player {
    private var player: AVAudioPlayer?

    init(url: URL) throws {
        let player = try AVAudioPlayer(contentsOf: url)
        player.prepareToPlay()
        self.player = player
    }

    var isPlaying: Bool {
        return player?.isPlaying ?? false
    }

    var currentTime: Double {
        return player?.currentTime ?? 0
    }

    var volume: Float {
        get { return player?.volume ?? 0 }
        set { player?.volume = newValue }
    }

    @discardableResult
    func play() -> Bool {
        return player?.play() ?? false
    }

    func toggle() {
        if isPlaying {
            player?.pause()
        } else {
            play()
        }
    }

    func seek(to time: Double) {
        guard let player = player else { return }
        player.currentTime = max(0, min(time, player.duration - 0.01))
    }

    func stop() {
        player?.stop()
        player = nil
    }
}
