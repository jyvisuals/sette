import AVFoundation

/// Clicks and clunks for the recorder. They only answer a hand on the controls,
/// never the lock screen, headphones or the queue moving on. Winding past ads is the exception:
/// it’s there to be heard with the phone in a pocket.
///
/// Audio calls can stall, so everything runs on a queue of its own and a press never waits.
final class DeckSounds: @unchecked Sendable {
    enum Cue: String, CaseIterable, Sendable {
        case play, pause, rewind, forward, end, change, insert, eject, slide, wheel
        /// A short burst of winding, past the ads.
        case zip
        case toggle = "switch"
        case hiss

        var url: URL? { Bundle.main.url(forResource: "deck-" + rawValue, withExtension: "wav") }
        /// Well under the voices in an episode.
        var volume: Float {
            // The mechanical controls are up 1.5 dB together. The hiss is already mixed.
            let trim: Float = 1.1885
            switch self {
            case .hiss: return 1
            case .zip: return 0.5
            case .slide: return 0.5 * trim
            case .wheel: return 0.45 * trim
            default: return 0.34 * trim
            }
        }
    }

    static let shared = DeckSounds()
    static let setting = "deckSounds"

    private let queue = DispatchQueue(label: "com.jyvisuals.sette.deck-sounds", qos: .userInteractive)
    // Only touched on the queue.
    private var players: [Cue: AVAudioPlayer] = [:]
    private let decoder = DispatchQueue(label: "com.jyvisuals.sette.reel", qos: .userInitiated)
    private var winding: SlowReel.Pass?
    private var pending: DispatchWorkItem?
    private var reel: AVAudioPlayer?
    private var started = 0.0
    private var lastMove = 0.0
    private var level: Float = 1

    static var enabled: Bool { UserDefaults.standard.object(forKey: setting) as? Bool ?? true }

    private var allowed: Bool {
        guard Self.enabled else { return false }
        // A click here would stop music that is playing in another app.
        return !AVAudioSession.sharedInstance().isOtherAudioPlaying
    }

    private func player(_ cue: Cue) -> AVAudioPlayer? {
        if let ready = players[cue] { return ready }
        guard let url = cue.url, let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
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

    /// The hiss is just the steady part of the recording, with its own 2.5 s fade.
    /// Don't hold the episode back if the sound is unavailable.
    func startHiss() async -> Bool {
        await withCheckedContinuation { result in
            queue.async { [self] in
                guard allowed, let sound = player(.hiss) else { return result.resume(returning: false) }
                sound.currentTime = 0
                sound.volume = Cue.hiss.volume
                result.resume(returning: sound.play())
            }
        }
    }

    func stopHiss() {
        queue.async { [self] in
            guard let sound = players.removeValue(forKey: .hiss), sound.isPlaying else { return }
            sound.setVolume(0, fadeDuration: 0.035)
            queue.asyncAfter(deadline: .now() + 0.045) { sound.stop() }
        }
    }

    /// A drag produces many more position changes than the ear can follow. Keep one
    /// continuous sweep, picking up fresh speech as the hand travels across the episode.
    func wind(_ pass: SlowReel.Pass?, movement: Double = 0) {
        let now = ProcessInfo.processInfo.systemUptime
        queue.async { [self] in
            guard let pass else { return silence() }
            let speed = movement / max(1.0 / 120, now - lastMove)
            level = Float(0.7 + 0.3 * min(1, speed / 0.28))
            lastMove = now
            // A stationary finger can remain on the screen indefinitely.
            queue.asyncAfter(deadline: .now() + 0.11) { [self] in
                if lastMove == now { silence() }
            }

            if let current = winding, current.file == pass.file, current.backwards == pass.backwards {
                let drift = abs(pass.start - current.start)
                let interval = min(drift > 18 ? 0.82 : 1.58, current.length / 1.9)
                if pending != nil || now - started < (reel == nil ? 0.18 : interval) {
                    reel?.setVolume(level, fadeDuration: 0.04)
                    return
                }
            } else {
                silence()
            }
            guard allowed else { return silence() }
            winding = pass
            started = now
            // Decode away from both the UI and the queue that stops the sound on release.
            let work = DispatchWorkItem { [self] in
                let data = pass.render()
                queue.async { [self] in
                    guard started == now, winding != nil else { return }
                    pending = nil
                    // Keep the previous pass audible until the new one is ready.
                    fadeReel()
                    guard let data, allowed, let player = try? AVAudioPlayer(data: data) else { return }
                    reel = player
                    player.volume = level
                    player.play()
                }
            }
            pending = work
            decoder.async(execute: work)
        }
    }

    private func silence() {
        winding = nil
        pending?.cancel()
        pending = nil
        fadeReel()
    }

    private func fadeReel() {
        guard let fading = reel else { return }
        reel = nil
        fading.setVolume(0, fadeDuration: 0.035)
        queue.asyncAfter(deadline: .now() + 0.045) { fading.stop() }
    }
}
