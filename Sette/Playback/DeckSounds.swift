import AVFoundation

/// Clicks and clunks for the recorder. They only answer a hand on the controls,
/// never the lock screen, headphones or the queue moving on.
@MainActor
final class DeckSounds {
    enum Cue: String, CaseIterable {
        case play, pause, rewind, forward, end, change, eject, slide, wheel, reel
        case toggle = "switch"

        var url: URL? { Bundle.main.url(forResource: "deck-" + rawValue, withExtension: "wav") }
        /// Well under the voices in an episode.
        var volume: Float {
            switch self {
            case .reel, .slide: 0.5
            case .wheel: 0.45
            default: 0.34
            }
        }
    }

    static let shared = DeckSounds()
    nonisolated static let setting = "deckSounds"

    private var players: [Cue: AVAudioPlayer] = [:]
    private var spinning = false

    private var allowed: Bool {
        guard UserDefaults.standard.object(forKey: Self.setting) as? Bool ?? true else { return false }
        // A click here would stop music that is playing in another app.
        return !AVAudioSession.sharedInstance().isOtherAudioPlaying
    }

    private func player(_ cue: Cue) -> AVAudioPlayer? {
        if let ready = players[cue] { return ready }
        guard let url = cue.url, let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        if cue == .reel { player.numberOfLoops = -1 }
        players[cue] = player
        return player
    }

    func play(_ cue: Cue) {
        guard allowed, let player = player(cue) else { return }
        player.volume = cue.volume
        player.currentTime = 0
        player.play()
    }

    /// The motor runs for as long as the tape is being wound by hand.
    func wind(_ on: Bool) {
        guard on != spinning else { return }
        if on {
            guard allowed, let player = player(.reel) else { return }
            spinning = true
            player.volume = 0
            player.play()
            player.setVolume(Cue.reel.volume, fadeDuration: 0.06)
        } else {
            spinning = false
            guard let player = players[.reel] else { return }
            player.setVolume(0, fadeDuration: 0.08)
            Task {
                try? await Task.sleep(for: .milliseconds(110))
                if !self.spinning { player.pause() }
            }
        }
    }
}
