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
    /// Ads in the loaded episode, in order.
    private(set) var breaks: [AdBreak] = []
    /// The break just jumped over, for as long as there’s a way back to it.
    private(set) var skipped: AdBreak?
    var skipsAds = UserDefaults.standard.object(forKey: Deck.skipSetting) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(skipsAds, forKey: Deck.skipSetting)
            if skipsAds { passAds() } else { skipped = nil }
        }
    }
    static let skipSetting = "skipAds"
    var speed: Double { show?.speed ?? 1 }
    var position: Double { episode?.position ?? 0 }
    var fraction: Double { episode?.fraction ?? 0 }
    var duration: Double { episode?.duration ?? 0 }
    var remaining: Double { listening(after: position) }
    var onSave: ((Episode, Bool) -> Void)?
    var onEnd: ((Episode, Bool) -> Void)?
    var onSkip: (() -> Void)?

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
    /// The address is still being looked up.
    @ObservationIgnored private var expecting = false
    /// A copy on the phone, to change over to when it won’t be heard.
    @ObservationIgnored private var copy: URL?
    /// Worth one try if the address stops working.
    @ObservationIgnored private var spare: URL?
    /// Breaks the listener went back to hear.
    @ObservationIgnored private var kept: Set<AdBreak> = []
    /// How long the file is that the ads were found in. Nil while it is still arriving.
    @ObservationIgnored private var adsLength: Double?
    @ObservationIgnored private var adObserver: Any?
    @ObservationIgnored private var wayBack: Task<Void, Never>?
    /// Playback began at the top, after the show’s own intro skip.
    @ObservationIgnored private var fromTheTop = false
    @ObservationIgnored private var seekVersion = 0
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var cover: MPMediaItemArtwork?

    /// With `expected`, the address follows later through `supply`.
    func load(
        _ incoming: Episode, show: Podcast, source: URL?, autoplay: Bool = true, expected: Bool = false
    ) {
        activation?.cancel()
        if episode != nil { save(force: true) }
        player.pause()
        if let endListener { NotificationCenter.default.removeObserver(endListener) }
        observations.removeAll()
        player.replaceCurrentItem(with: nil)
        seekVersion += 1
        isSeeking = false
        forgetAds()
        copy = nil
        spare = nil
        expecting = expected && source == nil
        held = false
        runAfterSeek = false
        cover = nil
        var item = incoming
        if item.completed {
            item.completed = false
            item.position = 0
        }
        fromTheTop = item.position == 0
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
        if expecting {
            playing = autoplay
            waiting = autoplay
            updateSystem()
            return
        }
        guard let source else {
            failure = LibraryError.missingURL.localizedDescription
            updateSystem()
            return
        }
        attach(source)
        if autoplay { play() } else { updateSystem() }
    }

    /// The address of an episode that was loaded without one, and another to fall back on.
    /// False when it came too late.
    @discardableResult
    func supply(_ address: URL, spare: URL?, for id: String) -> Bool {
        guard expecting, currentID == id else { return false }
        expecting = false
        source = address
        self.spare = spare
        attach(address)
        if playing { play() }
        return true
    }

    /// The whole episode is on the phone now. Change over at the next quiet moment.
    func rest(on file: URL, for id: String) {
        guard currentID == id, source != file else { return }
        copy = file
        if !playing && !expecting { useCopy() }
    }

    /// False when there was nothing to change over to.
    @discardableResult
    private func useCopy() -> Bool {
        guard let file = copy, FileManager.default.fileExists(atPath: file.path) else { return false }
        copy = nil
        spare = nil
        expecting = false
        failure = nil
        source = file
        attach(file)
        resume()
        return true
    }

    /// Carry on after the player was given something new.
    private func resume() {
        guard playing, !held else { return }
        waiting = true
        if isSeeking { runAfterSeek = true } else { run() }
    }

    /// Put an address in the player, at the spot the episode has reached.
    private func attach(_ source: URL) {
        if let endListener { NotificationCenter.default.removeObserver(endListener) }
        observations.removeAll()
        player.pause()
        if positionObserver == nil { connectSystem() }
        // Only a file can be read through for exact times without a long wait.
        let asset = AVURLAsset(url: source, options: [AVURLAssetPreferPreciseDurationAndTimingKey: source.isFileURL])
        let avItem = AVPlayerItem(asset: asset)
        avItem.audioTimePitchAlgorithm = .timeDomain
        player.replaceCurrentItem(with: avItem)
        player.defaultRate = Float(speed)
        observations.append(
            avItem.observe(\.status, options: [.initial, .new]) { [weak self] value, _ in
                let status = value.status
                Task { @MainActor [weak self, weak value] in
                    guard let self, value === self.player.currentItem else { return }
                    switch status {
                    case .readyToPlay:
                        self.readDuration()
                        self.passAds()
                    case .failed: self.fail()
                    default: break
                    }
                }
            })
        observations.append(
            player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.waiting =
                        self.playing
                        && (self.expecting || self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate)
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
        if position > 0 { move(to: position) }
    }

    func play() {
        guard let episode, show != nil else { return }
        if expecting {
            playing = true
            waiting = true
            updateSystem()
            return
        }
        if failure != nil || player.currentItem?.status == .failed {
            failure = nil
            if !useCopy() {
                guard let source else { return fail() }
                attach(source)
            }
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
            self.passAds()
            self.resume()
        }
    }

    func pause() {
        activation?.cancel()
        markSpot()
        playing = false
        waiting = false
        runAfterSeek = false
        player.pause()
        save(force: true)
        useCopy()
        updateSystem()
    }

    /// Ticks are half a second apart. Keep the exact spot. Work it out first:
    /// reading the episode halfway through changing it is a crash.
    private func markSpot() {
        let now = player.currentTime().seconds
        guard playing, !isSeeking, player.timeControlStatus == .playing, now.isFinite, now >= 0 else { return }
        let spot = duration > 0 ? min(now, duration) : now
        episode?.position = spot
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
        // Start from the new spot, never with a scrap of the old one.
        resume()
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

    /// Counts only the show. Fifteen seconds back from just after a break is just before it.
    func skip(_ seconds: Double) {
        let start = position
        var spot = start + seconds
        for ad in seconds > 0 ? ads : ads.reversed() {
            if seconds > 0, ad.end > start, ad.start <= spot {
                spot += ad.end - max(ad.start, start)
            } else if seconds < 0, ad.start < start, ad.end >= spot {
                spot -= min(ad.end, start) - ad.start
            }
        }
        seek(to: spot)
    }

    func seek(to second: Double, save shouldSave: Bool = true) {
        guard episode != nil, second.isFinite else { return }
        fromTheTop = false
        if let skipped, abs(second - skipped.end) > 60 { self.skipped = nil }
        var spot = duration > 0 ? min(max(0, second), duration) : max(0, second)
        // Land in the show, on the side the listener was heading for.
        if let ad = ads.first(where: { $0.start <= spot && spot < $0.end }) {
            spot = spot >= position ? ad.end : max(0, ad.start - 5)
        }
        place(at: spot, save: shouldSave)
    }

    private func place(at spot: Double, save shouldSave: Bool) {
        episode?.position = spot
        episode?.completed = false
        if shouldSave {
            episode?.played = Date.now.timeIntervalSince1970
            save(force: true)
        }
        updateSystem()
        if !useCopy() { move(to: spot) }
    }

    private func move(to spot: Double) {
        guard let item = player.currentItem else { return }
        isSeeking = true
        seekVersion += 1
        let version = seekVersion
        let time = CMTime(seconds: spot, preferredTimescale: 600)
        item.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.seekVersion == version else { return }
                self.isSeeking = false
                let start = self.runAfterSeek
                self.runAfterSeek = false
                self.passAds()
                if start { self.resume() }
            }
        }
    }

    // MARK: Ads

    /// The breaks to jump over. Empty when they were found in a file that doesn’t match this one.
    private var ads: [AdBreak] {
        guard skipsAds, !breaks.isEmpty, timesMatch else { return [] }
        return breaks.filter { !kept.contains($0) }
    }

    private var timesMatch: Bool {
        guard let adsLength else { return true }
        let length = player.currentItem?.duration.seconds ?? .nan
        return length.isFinite && length > 0 ? abs(length - adsLength) < 2 : source?.isFileURL == true
    }

    /// Ads found in the loaded episode. `length` is that of the whole file, or nil while it is still
    /// arriving from the address that is playing.
    func setAds(_ found: [AdBreak], length: Double?, for id: String) {
        guard currentID == id else { return }
        breaks = found
        adsLength = length
        if let adObserver { player.removeTimeObserver(adObserver) }
        adObserver = nil
        if !found.isEmpty {
            let starts = found.map { NSValue(time: CMTime(seconds: $0.start, preferredTimescale: 600)) }
            adObserver = player.addBoundaryTimeObserver(forTimes: starts, queue: .main) { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, !self.isSeeking else { return }
                    self.tick(self.player.currentTime().seconds)
                }
            }
        }
        // When the bitrate changes along the way, a player can only guess at times in a stream.
        // The copy has them right, so don’t wait for a quiet moment.
        if playing, skipsAds, !found.isEmpty, copy != nil, !timesMatch {
            markSpot()
            useCopy()
        }
        passAds()
    }

    private func forgetAds() {
        if let adObserver { player.removeTimeObserver(adObserver) }
        adObserver = nil
        wayBack?.cancel()
        breaks = []
        kept = []
        skipped = nil
        adsLength = nil
    }

    /// Jump over the ads that are playing, if any are.
    private func passAds() {
        guard playing, !held, !isSeeking, episode?.completed == false else { return }
        let ads = ads
        var jump: (over: AdBreak, to: Double)?
        let intro = Double(show?.intro ?? 0)
        if fromTheTop, let first = ads.first, first.start < 1, position < first.end + intro {
            // Skip intro counts from the top of the show, not from the ads in front of it.
            jump = (first, first.end + intro)
        } else if let ad = ads.first(where: { $0.start - 0.1 <= position && position < $0.end - 0.3 }) {
            jump = (ad, ad.end)
        }
        guard let jump else { return }
        fromTheTop = false
        // Nothing but ads is left.
        if duration > 0, jump.to > duration - 1 {
            complete()
            return
        }
        skipped = jump.over
        wayBack?.cancel()
        wayBack = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            self?.skipped = nil
        }
        player.pause()
        runAfterSeek = true
        place(at: jump.to, save: true)
        onSkip?()
    }

    /// Hear the break that was just skipped after all.
    func playSkipped() {
        guard let ad = skipped else { return }
        wayBack?.cancel()
        skipped = nil
        kept.insert(ad)
        seek(to: ad.start)
    }

    /// Time left to listen from here on, without the ads that will be skipped.
    func listening(after spot: Double) -> Double {
        let skipping = ads.reduce(0) { $0 + max(0, $1.end - max($1.start, spot)) }
        return max(0, duration - spot - skipping) / max(0.5, speed)
    }

    /// Times in the notes count from the top of the show, as it was before ads went in.
    func spot(atShowTime seconds: Double) -> Double {
        var spot = seconds
        for ad in breaks where ad.start <= spot { spot += ad.length }
        return spot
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
        passAds()
    }

    private func readDuration() {
        if let value = player.currentItem?.duration.seconds, value.isFinite, value > 0 {
            episode?.duration = value
        }
        updateSystem()
    }

    private func fail() {
        // An address can run out during a long pause. See what else there is before giving up.
        if useCopy() { return }
        if let spare {
            self.spare = nil
            source = spare
            if adsLength == nil { forgetAds() }
            attach(spare)
            resume()
            return
        }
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
        skipped = nil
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
        forgetAds()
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
