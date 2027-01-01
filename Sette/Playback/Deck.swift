import AVFoundation
import MediaPlayer
import Observation

private actor AudioRoute {
    func activate() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
    }
}

/// Owns playback independently of the presented screen. Eject is a navigation action.
@MainActor @Observable
final class Deck {
    private(set) var episode: Episode?
    /// Changes only when a different episode loads, so lists don’t redraw on every tick.
    private(set) var currentID: String?
    private(set) var show: Podcast?
    private(set) var playing = false
    private(set) var waiting = false
    private(set) var failure: String?
    private(set) var sleepUntil: Date?
    var speed: Double { show?.speed ?? 1 }
    var position: Double { episode?.position ?? 0 }
    var fraction: Double { episode?.fraction ?? 0 }
    var duration: Double { episode?.duration ?? 0 }
    var remaining: Double { episode?.remaining(speed: speed) ?? 0 }
    var onSave: ((Episode, Bool) -> Void)?
    var onEnd: ((Episode, Bool) -> Void)?

    @ObservationIgnored private let route = AudioRoute()
    @ObservationIgnored private var activation: Task<Void, Never>?
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var positionObserver: Any?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var listeners: [NSObjectProtocol] = []
    @ObservationIgnored private var endListener: NSObjectProtocol?
    @ObservationIgnored private var commands: [(MPRemoteCommand, Any)] = []
    @ObservationIgnored private var interruptionPaused = false
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var held = false
    @ObservationIgnored private var runAfterSeek = false
    @ObservationIgnored private var lastSaved = -1.0
    @ObservationIgnored private var lastNowPlaying = -1.0
    @ObservationIgnored private var source: URL?
    @ObservationIgnored private var seekVersion = 0
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var cover: MPMediaItemArtwork?

    func load(_ incoming: Episode, show: Podcast, source: URL?, autoplay: Bool = true) {
        activation?.cancel()
        if episode != nil { save(force: true) }
        player.pause()
        if let endListener { NotificationCenter.default.removeObserver(endListener) }
        observations.removeAll()
        player.replaceCurrentItem(with: nil)
        seekVersion += 1
        isSeeking = false
        held = false
        runAfterSeek = false
        cover = nil
        var item = incoming
        if item.completed {
            item.completed = false
            item.position = 0
        }
        if item.position == 0 && (Double(show.intro) < item.duration || item.duration == 0) {
            item.position = Double(show.intro)
        }
        self.show = show
        self.source = source
        episode = item
        if currentID != item.id { currentID = item.id }
        playing = false
        waiting = false
        failure = nil
        lastSaved = -1
        lastNowPlaying = -1
        guard let source else {
            failure = LibraryError.missingURL.localizedDescription
            updateSystem()
            return
        }
        if positionObserver == nil { connectSystem() }
        let avItem = AVPlayerItem(url: source)
        avItem.audioTimePitchAlgorithm = .timeDomain
        player.replaceCurrentItem(with: avItem)
        player.defaultRate = Float(show.speed)
        observations.append(
            avItem.observe(\.status, options: [.initial, .new]) { [weak self] value, _ in
                let status = value.status
                Task { @MainActor [weak self, weak value] in
                    guard let self, value === self.player.currentItem else { return }
                    switch status {
                    case .readyToPlay: self.readDuration()
                    case .failed: self.fail()
                    default: break
                    }
                }
            })
        observations.append(
            player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.waiting = self.playing && self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                    self.updateSystem()
                }
            })
        endListener = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: avItem, queue: .main
        ) { [weak self, weak avItem] _ in
            Task { @MainActor [weak self, weak avItem] in
                guard let self, avItem === self.player.currentItem else { return }
                self.finish()
            }
        }
        if item.position > 0 { seek(to: item.position, save: false) }
        if autoplay { play() } else { updateSystem() }
    }

    func play() {
        guard let episode, let show else { return }
        if failure != nil || player.currentItem?.status == .failed {
            load(episode, show: show, source: source)
            return
        }
        if episode.completed || (episode.duration > 0 && episode.position >= episode.duration) {
            seek(to: 0)
        }
        activation?.cancel()
        // Play wins, even if the end of a drag got lost.
        held = false
        runAfterSeek = false
        playing = true
        waiting = true
        activation = Task { [weak self, route] in
            do { try await route.activate() } catch {
                guard !Task.isCancelled else { return }
                self?.fail()
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.run()
        }
    }

    func pause() {
        activation?.cancel()
        // Ticks are half a second apart. Keep the exact spot. Work it out first:
        // reading the episode halfway through changing it is a crash.
        let now = player.currentTime().seconds
        if playing, !isSeeking, player.timeControlStatus == .playing, now.isFinite, now >= 0 {
            let spot = duration > 0 ? min(now, duration) : now
            episode?.position = spot
        }
        playing = false
        waiting = false
        runAfterSeek = false
        player.pause()
        save(force: true)
        updateSystem()
    }

    func toggle() { playing ? pause() : play() }

    /// A hand is on the tape. The show goes quiet until it lets go.
    func hold() {
        guard !held else { return }
        held = true
        player.pause()
    }

    func letGo() {
        guard held else { return }
        held = false
        guard playing else { return }
        // Start from the new spot, never with a scrap of the old one.
        if isSeeking {
            waiting = true
            runAfterSeek = true
        } else {
            run()
        }
    }

    private func run() {
        guard playing, !held else { return }
        player.defaultRate = Float(speed)
        player.playImmediately(atRate: Float(speed))
        updateSystem()
    }

    func changeSpeed(_ rate: Double) {
        let value = min(3.0, max(0.5, (rate * 10).rounded() / 10))
        show?.speed = value
        player.defaultRate = Float(value)
        if playing && player.rate > 0 { player.rate = Float(value) }
        updateSystem()
    }

    func skip(_ seconds: Double) { seek(to: position + seconds) }

    func seek(to second: Double, save shouldSave: Bool = true) {
        guard episode != nil, second.isFinite else { return }
        let destination = duration > 0 ? min(max(0, second), duration) : max(0, second)
        episode?.position = destination
        episode?.completed = false
        if shouldSave {
            episode?.played = Date.now.timeIntervalSince1970
            save(force: true)
        }
        updateSystem()
        guard let item = player.currentItem else { return }
        isSeeking = true
        seekVersion += 1
        let version = seekVersion
        let time = CMTime(seconds: destination, preferredTimescale: 600)
        item.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.seekVersion == version else { return }
                self.isSeeking = false
                if self.runAfterSeek {
                    self.runAfterSeek = false
                    self.run()
                }
            }
        }
    }

    func setSleepTimer(minutes: Int?) {
        timer?.cancel()
        sleepUntil = nil
        guard let minutes else { return }
        sleepUntil = Date.now.addingTimeInterval(Double(minutes * 60))
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(minutes * 60)) } catch { return }
            self?.pause()
            self?.sleepUntil = nil
        }
    }

    func updateNotes(_ updated: Episode) {
        guard episode?.id == updated.id else { return }
        episode?.notes = updated.notes
        episode?.link = updated.link
        episode?.guest = updated.guest
    }

    func save(force: Bool) {
        guard let item = episode, item.played > 0 else { return }
        let threshold = item.duration - 180 * speed
        let crossed = lastSaved <= threshold && item.position > threshold
        if force || lastSaved < 0 || abs(item.position - lastSaved) >= 10 || crossed {
            lastSaved = item.position
            onSave?(item, force || crossed)
        }
    }

    private func tick(_ seconds: Double) {
        guard !isSeeking, seconds.isFinite, seconds >= 0, episode?.completed == false,
            playing, player.timeControlStatus == .playing
        else { return }
        if duration == 0 { readDuration() }
        episode?.position = seconds
        episode?.played = Date.now.timeIntervalSince1970
        save(force: false)
        if lastNowPlaying < 0 || abs(seconds - lastNowPlaying) >= 10 { updateSystem() }
    }

    private func readDuration() {
        if let value = player.currentItem?.duration.seconds, value.isFinite, value > 0 {
            episode?.duration = value
        }
        updateSystem()
    }

    private func fail() {
        playing = false
        waiting = false
        failure = "Couldn’t play this episode. Check your connection or refresh the show, then try again."
        updateSystem()
    }

    /// The listener’s own Finish. Moves on exactly as reaching the end would.
    func complete() {
        player.pause()
        finish()
    }

    private func finish() {
        guard var item = episode, !item.completed else { return }
        let wasPlaying = playing
        item.completed = true
        item.played = Date.now.timeIntervalSince1970
        item.position = item.duration > 0 ? item.duration : item.position
        episode = item
        playing = false
        waiting = false
        updateSystem()
        onEnd?(item, wasPlaying)
    }

    private func updateSystem() {
        guard let episode, let show else { return }
        lastNowPlaying = position
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: episode.displayTitle,
            MPMediaItemPropertyArtist: show.title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: episode.position,
            MPNowPlayingInfoPropertyPlaybackRate: playing && !waiting ? speed : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: speed,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false,
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let cover { info[MPMediaItemPropertyArtwork] = cover }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func setArtwork(_ image: UIImage, for id: String) {
        guard show?.id == id else { return }
        cover = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        updateSystem()
    }

    private func connectSystem() {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        positionObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in self?.tick(time.seconds) }
        }
        let center = MPRemoteCommandCenter.shared()
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipForwardCommand.preferredIntervals = [30]
        bind(center.playCommand) { $0.play() }
        bind(center.pauseCommand) { $0.pause() }
        bind(center.togglePlayPauseCommand) { $0.toggle() }
        bind(center.skipBackwardCommand) { $0.skip(-15) }
        bind(center.skipForwardCommand) { $0.skip(30) }
        let seek = center.changePlaybackPositionCommand
        seek.isEnabled = true
        commands.append(
            (
                seek,
                seek.addTarget { [weak self] event in
                    guard let seconds = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
                        return .commandFailed
                    }
                    Task { @MainActor [weak self] in self?.seek(to: seconds) }
                    return .success
                }
            ))
        let nc = NotificationCenter.default
        listeners.append(
            nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) {
                [weak self] note in
                let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if type == AVAudioSession.InterruptionType.began.rawValue {
                        self.interruptionPaused = self.playing
                        self.pause()
                    } else {
                        if self.interruptionPaused
                            && AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
                        {
                            self.play()
                        }
                        self.interruptionPaused = false
                    }
                }
            })
        listeners.append(
            nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) {
                [weak self] note in
                if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                    == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
                {
                    Task { @MainActor [weak self] in self?.pause() }
                }
            })
    }

    private func bind(_ command: MPRemoteCommand, _ action: @escaping @MainActor @Sendable (Deck) -> Void) {
        command.isEnabled = true
        let target = command.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                if let self { action(self) }
            }
            return .success
        }
        commands.append((command, target))
    }

    func disconnect() {
        pause()
        if let positionObserver { player.removeTimeObserver(positionObserver) }
        positionObserver = nil
        observations.removeAll()
        if let endListener { NotificationCenter.default.removeObserver(endListener) }
        for token in listeners { NotificationCenter.default.removeObserver(token) }
        listeners.removeAll()
        for (command, target) in commands { command.removeTarget(target) }
        commands.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}
