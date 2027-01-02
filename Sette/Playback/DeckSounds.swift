import AVFoundation

/// Clicks and clunks for the recorder. They only answer a hand on the controls,
/// never the lock screen, headphones or the queue moving on.
///
/// Audio calls can stall, so everything runs on a queue of its own and a press never waits.
final class DeckSounds: @unchecked Sendable {
    enum Cue: String, CaseIterable, Sendable {
        case play, pause, rewind, forward, end, change, insert, eject, slide, wheel, reel
        case toggle = "switch"

        var url: URL? { Bundle.main.url(forResource: "deck-" + rawValue, withExtension: "wav") }
        /// Well under the voices in an episode.
        var volume: Float {
            switch self {
            case .reel: 1  // The show is quiet while the tape is wound.
            case .slide: 0.5
            case .wheel: 0.45
            default: 0.34
            }
        }
    }

    static let shared = DeckSounds()
    static let setting = "deckSounds"

    private let queue = DispatchQueue(label: "com.jyvisuals.sette.deck-sounds", qos: .userInteractive)
    // Only touched on the queue.
    private var players: [Cue: AVAudioPlayer] = [:]
    private var winding = false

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

    /// From partway in, when a hand already did the first part of the move.
    func play(_ cue: Cue, from start: Double = 0) {
        queue.async { [self] in
            guard allowed, let player = player(cue) else { return }
            player.volume = cue.volume
            player.currentTime = start
            player.play()
        }
    }

    /// The motor runs for as long as the tape is being wound by hand.
    func wind(_ on: Bool) {
        queue.async { [self] in
            guard on != winding else { return }
            if on {
                guard allowed, let player = player(.reel) else { return }
                winding = true
                player.volume = 0
                player.play()
                player.setVolume(Cue.reel.volume, fadeDuration: 0.06)
            } else {
                winding = false
                players[.reel]?.setVolume(0, fadeDuration: 0.08)
                queue.asyncAfter(deadline: .now() + 0.11) { [self] in
                    if !winding { players[.reel]?.pause() }
                }
            }
        }
    }
}
