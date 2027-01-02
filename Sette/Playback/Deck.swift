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
    /// Ads in the loaded episode, in order, at their times in the file that’s playing.
    private(set) var breaks: [AdBreak] = []
    /// The break just jumped over, for as long as there’s a way back to it.
    private(set) var skipped: AdBreak?
    private(set) var rush: Rush?
    /// Where the tape was before it was wound a long way, for as long as there’s a way back.
    private(set) var leftAt: Double?
    /// In the deck from last time. Nothing is fetched for it until it plays.
    private(set) var parked = false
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
    /// Play was pressed on a parked tape.
    var onWake: (() -> Void)?

    @ObservationIgnored private let route = AudioRoute()
    @ObservationIgnored private var activation: Task<Void, Never>?
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var latch: ContinuousClock.Instant?
    @ObservationIgnored private var leadIn: Task<Void, Never>?
    @ObservationIgnored private var voiceFade: Task<Void, Never>?
    @ObservationIgnored private var positionObserver: Any?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var listeners: [NSObjectProtocol] = []
    /// Notices about the address that is in the player.
    @ObservationIgnored private var itemListeners: [NSObjectProtocol] = []
    @ObservationIgnored private var commands: [(MPRemoteCommand, Any)] = []
    @ObservationIgnored private var interruptionPaused = false
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var held = false
    @ObservationIgnored private var lastWind: Double?
    @ObservationIgnored private var partial: URL?
    @ObservationIgnored private var runAfterSeek = false
    @ObservationIgnored private var lastSaved = -1.0
    @ObservationIgnored private var lastNowPlaying = -1.0
    @ObservationIgnored private var source: URL?
    /// The address is still being looked up.
    @ObservationIgnored private var expecting = false
    /// A copy on the phone, to change over to when it won’t be heard.
    @ObservationIgnored private var copy: URL?
    /// The copy came from the address that’s playing, so everything in it is in the same place.
    @ObservationIgnored private var copyMatches = true
    /// The player stopped by itself, and the tape still has a way to go.
    @ObservationIgnored private var starving = false
    /// Runs until the sound is back.
    @ObservationIgnored private var rescue: Task<Void, Never>?
    /// Where a stream said it was done, well before the end.
    @ObservationIgnored private var endedShort: Double?
    /// Play was pressed before there was a tape in the deck.
    @ObservationIgnored private var eager = Date.distantPast
    /// Worth one try if the address stops working.
    @ObservationIgnored private var spare: URL?
    /// Breaks the listener went back to hear.
    @ObservationIgnored private var kept: Set<AdBreak> = []
    /// Ads that were put into the file.
    @ObservationIgnored private var added: [AdBreak] = []
    /// Ads the host reads out, at times that count from the top of the show.
    @ObservationIgnored private var reads: [AdBreak] = []
    /// How long the show says it is.
    @ObservationIgnored private var stated = 0.0
    /// How far into the file the times in the notes hold. Nil until someone has looked.
    @ObservationIgnored private var trusted: Double?
    /// How long the file is that the ads were found in. Nil while it is still arriving.
    @ObservationIgnored private var adsLength: Double?
    @ObservationIgnored private var adObserver: Any?
    @ObservationIgnored private var wayBack: Task<Void, Never>?
    @ObservationIgnored private var forgetSpot: Task<Void, Never>?
    /// Playback began at the top, after the show’s own intro skip.
    @ObservationIgnored private var fromTheTop = false
    @ObservationIgnored private var seekVersion = 0
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var cover: MPMediaItemArtwork?
    /// The tape itself as a picture. Better than its cover alone.
    @ObservationIgnored private var poster: (made: Poster, square: MPMediaItemArtwork)?

    /// With `expected`, the address follows later through `supply`.
    func load(
        _ incoming: Episode, show: Podcast, source: URL?, spare: URL? = nil, autoplay: Bool = true,
        expected: Bool = false, latchAfter: Double? = nil
    ) {
        activation?.cancel()
        cancelLeadIn()
        if let latchAfter, DeckSounds.enabled { latch = .now + .seconds(latchAfter) }
        if episode != nil { save(force: true) }
        player.pause()
        stopListening()
        endRescue()
        endedShort = nil
        parked = false
        dropLeftAt()
        observations.removeAll()
        player.replaceCurrentItem(with: nil)
        seekVersion += 1
        isSeeking = false
        forgetAds()
        reads = []
        stated = 0
        stopWinding()
        partial = nil
        copy = nil
        self.spare = spare
        expecting = expected && source == nil
        held = false
        runAfterSeek = false
        if self.show?.id != show.id { cover = nil }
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

    /// Put back the tape from last time, paused where it was. Play wakes it.
    func park(_ incoming: Episode, show: Podcast) {
        guard episode == nil else { return }
        self.show = show
        episode = incoming
        currentID = incoming.id
        parked = true
        updateSystem()
        // Headphones can start Sette and press Play before it has found the tape.
        if eager.timeIntervalSinceNow > -12 { play() }
    }

    /// The address of an episode that was loaded without one, and another to fall back on.
    /// False when it came too late.
    @discardableResult
    func supply(_ address: URL, spare: URL?, for id: String, partial: URL? = nil) -> Bool {
        guard expecting, currentID == id else { return false }
        expecting = false
        source = address
        self.spare = spare
        self.partial = partial
        attach(address)
        if playing { play() }
        return true
    }

    /// The whole episode is on the phone now. Change over at the next quiet moment, or at once if it’s quiet already.
    /// A copy that doesn’t match was put together with other ads, so it’s only for when the stream lets go.
    func rest(on file: URL, for id: String, matches: Bool = true) {
        guard currentID == id, source != file else { return }
        partial = nil
        copy = file
        copyMatches = matches
        if expecting { return }
        if !playing { useCopy() } else if waiting { starve() }
    }

    /// False when there was nothing to change over to.
    @discardableResult
    private func useCopy(whatever: Bool = false) -> Bool {
        guard let file = copy, copyMatches || whatever, FileManager.default.fileExists(atPath: file.path) else {
            return false
        }
        copy = nil
        // If the copy turns out to be no good, the stream is still there.
        if let source, !source.isFileURL { spare = source }
        endRescue()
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
        stopListening()
        observations.removeAll()
        player.pause()
        connect()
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
                    let status = self.player.timeControlStatus
                    if status == .playing {
                        self.endRescue()
                        self.bringUpVoice()
                    }
                    self.waiting =
                        self.playing
                        && (self.expecting || self.starving || self.leadIn != nil || self.latch != nil
                            || status == .waitingToPlayAtSpecifiedRate
                            || (self.isSeeking && self.runAfterSeek))
                    if self.waiting && self.latch == nil && self.leadIn == nil { self.starve() }
                    self.updateSystem()
                }
            })
        listen(for: AVPlayerItem.didPlayToEndTimeNotification, from: avItem) { $0.reachedEnd() }
        listen(for: AVPlayerItem.failedToPlayToEndTimeNotification, from: avItem) { $0.starve(stopped: true) }
        listen(for: AVPlayerItem.playbackStalledNotification, from: avItem) { $0.starve() }
        if position > 0 { move(to: position) }
    }

    private func listen(
        for name: Notification.Name, from item: AVPlayerItem, _ action: @escaping @MainActor @Sendable (Deck) -> Void
    ) {
        itemListeners.append(
            NotificationCenter.default.addObserver(forName: name, object: item, queue: .main) {
                [weak self, weak item] _ in
                Task { @MainActor [weak self, weak item] in
                    guard let self, item === self.player.currentItem else { return }
                    action(self)
                }
            })
    }

    private func stopListening() {
        for token in itemListeners { NotificationCenter.default.removeObserver(token) }
        itemListeners.removeAll()
    }

    // MARK: Dead zones

    /// The sound ran dry, or the stream let go. The copy carries on if it’s here. If it isn’t, keep asking
    /// until the signal is back, for five minutes. After that, a voice out of nowhere is no longer welcome.
    private func starve(stopped: Bool = false) {
        guard playing, !expecting, !held else { return }
        if copy != nil {
            catchSpot()
            if useCopy(whatever: true) { return }
        }
        guard source?.isFileURL == false else { return }
        if stopped {
            catchSpot()
            starving = true
            waiting = true
            updateSystem()
        }
        guard rescue == nil else { return }
        // Silence doesn’t keep an app awake. This buys it half a minute.
        let awake = Awake("Waiting for a signal")
        rescue = Task { [weak self] in
            defer { awake.end() }
            var patience = stopped ? 1.0 : 8.0
            var waited = 0.0
            var arrived = self?.arrived ?? 0
            while true {
                do { try await Task.sleep(for: .seconds(patience)) } catch { return }
                guard let self else { return }
                guard self.playing, !self.expecting else {
                    self.rescue = nil
                    return
                }
                waited += patience
                if waited > 300 { return self.giveUp() }
                guard Signal.shared.connected else {
                    patience = 2
                    continue
                }
                // A slow connection is still a connection.
                if !self.starving, self.arrived > arrived {
                    arrived = self.arrived
                    patience = 8
                    continue
                }
                if let source = self.source { self.attach(source) }
                self.resume()
                arrived = 0
                patience = min(30, max(8, patience * 1.5))
            }
        }
    }

    /// Seconds of the stream that are in the player.
    private var arrived: Double {
        player.currentItem?.loadedTimeRanges.map { $0.timeRangeValue.end.seconds }.max() ?? 0
    }

    private func endRescue() {
        rescue?.cancel()
        rescue = nil
        starving = false
    }

    private func giveUp() {
        cancelLeadIn()
        stopWinding()
        endRescue()
        player.pause()
        playing = false
        waiting = false
        save(force: true)
        failure = "The connection is gone. Press Play to carry on from here."
        updateSystem()
    }

    /// The last report can be half a second old. The player knows where the sound stopped.
    private func catchSpot() {
        let now = player.currentTime().seconds
        guard !isSeeking, now.isFinite, now > position, now - position < 3 else { return }
        episode?.position = now
    }

    /// A stream that gets cut off can say that it’s done. Believe it near the end, or when it stops in the
    /// same place twice. Otherwise hold on to the spot and fetch the rest.
    private func reachedEnd() {
        let now = player.currentTime().seconds
        guard source?.isFileURL == false, now.isFinite, duration - now > max(15, duration * 0.05),
            endedShort.map({ abs($0 - now) > 5 }) ?? true
        else { return finish() }
        endedShort = now
        episode?.position = now
        save(force: true)
        starve(stopped: true)
    }

    func play() {
        guard let episode, show != nil else {
            eager = .now
            return
        }
        if parked {
            onWake?()
            return
        }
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
            go(to: 0)
        }
        activation?.cancel()
        // Play wins, even if the end of a drag got lost.
        stopWinding()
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
        cancelLeadIn()
        stopWinding()
        activation?.cancel()
        endRescue()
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
        cancelLeadIn()
        player.pause()
    }

    /// A backup with different ads has a different timeline. It can only be heard
    /// once the player itself has switched to that file.
    var windingFile: URL? {
        if let source, source.isFileURL { return source }
        if let copy, copyMatches { return copy }
        return partial
    }

    func wind(to spot: Double) {
        guard held, duration > 0, spot.isFinite else { return }
        let delta = spot - (lastWind ?? position)
        guard abs(delta) >= duration * 0.0001 else { return }
        lastWind = spot
        let pass = SlowReel.Pass(file: windingFile, at: spot, backwards: delta < 0, duration: duration, skipping: ads)
        DeckSounds.shared.wind(pass, movement: abs(delta) / duration)
    }

    private func stopWinding() {
        guard lastWind != nil else { return }
        lastWind = nil
        DeckSounds.shared.wind(nil)
    }

    func letGo() {
        guard held else { return }
        stopWinding()
        held = false
        // Start from the new spot, never with a scrap of the old one.
        resume()
    }

    /// One lead-in per hand-loaded tape. Work done opening a stream or moving
    /// to a saved position counts toward the time the door takes to close.
    private func run() {
        guard playing, !held, leadIn == nil else { return }
        if let latch, DeckSounds.enabled {
            self.latch = nil
            leadIn = Task { [weak self] in
                do {
                    try await Task.sleep(until: latch, clock: .continuous)
                    try Task.checkCancellation()
                    // A slow stream shouldn't leave the entire fade in an empty gap.
                    // Bound the wait so a missing readiness callback can't block Play.
                    let limit = ContinuousClock.now + .seconds(2)
                    while self?.player.currentItem?.status == .unknown && .now < limit {
                        try await Task.sleep(for: .milliseconds(40))
                    }
                    guard let self, !Task.isCancelled else { return }
                    if player.currentItem?.status == .readyToPlay, await DeckSounds.shared.startHiss() {
                        try await Task.sleep(for: .milliseconds(818))
                        try Task.checkCancellation()
                        // Keep the first syllable audible even on a cold open.
                        player.volume = 0.5
                    }
                    guard !Task.isCancelled else { return }
                    leadIn = nil
                    resume()
                } catch { return }
            }
            return
        }
        latch = nil
        player.defaultRate = Float(speed)
        player.playImmediately(atRate: Float(speed))
        updateSystem()
    }

    /// Follow actual playback, not a buffering player's wall clock.
    private func bringUpVoice() {
        guard player.volume < 1, voiceFade == nil else { return }
        voiceFade = Task { [weak self] in
            let start = ContinuousClock.now
            for step in 1...26 {
                let t = Double(step) / 26
                do { try await Task.sleep(until: start + .seconds(t * 0.437), clock: .continuous) }
                catch { return }
                guard let self, !Task.isCancelled else { return }
                self.player.volume = Float(0.5 + 0.5 * sin(t * .pi / 2))
            }
            self?.voiceFade = nil
        }
    }

    /// Switching off deck sounds should also skip any remaining lead-in.
    func bypassLeadIn() {
        let starting = leadIn != nil
        cancelLeadIn()
        if starting { resume() }
    }

    private func cancelLeadIn() {
        latch = nil
        leadIn?.cancel()
        leadIn = nil
        voiceFade?.cancel()
        voiceFade = nil
        player.volume = 1
        DeckSounds.shared.stopHiss()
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
        go(to: spot)
    }

    /// Wind to a spot. After a long way there’s a way back, in case it was a slip of the thumb.
    func seek(to second: Double) {
        let start = position
        go(to: second)
        guard episode != nil, abs(position - start) > 60 else { return }
        skipped = nil
        leftAt = start
        forgetSpot?.cancel()
        forgetSpot = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            self?.leftAt = nil
        }
    }

    /// Back to where the tape was, to the second. Even in the middle of an ad, if that’s where it was.
    func goBack() {
        guard let spot = leftAt else { return }
        dropLeftAt()
        fromTheTop = false
        place(at: spot, save: true)
    }

    private func dropLeftAt() {
        forgetSpot?.cancel()
        leftAt = nil
    }

    private func go(to second: Double) {
        guard episode != nil, second.isFinite else { return }
        let starting = leadIn != nil
        cancelLeadIn()
        fromTheTop = false
        if let skipped, abs(second - skipped.end) > 60 { self.skipped = nil }
        var spot = duration > 0 ? min(max(0, second), duration) : max(0, second)
        // Land in the show, on the side the listener was heading for.
        if let ad = ads.first(where: { $0.start <= spot && spot < $0.end }) {
            spot = spot >= position ? ad.end : max(0, ad.start - 5)
        }
        place(at: spot, save: true)
        if starting { resume() }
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

    /// The breaks to jump over.
    private var ads: [AdBreak] { skipsAds ? breaks.filter { !kept.contains($0) } : [] }

    /// The ads that were put in were looked for already.
    var looked: Bool { adsLength != nil || !added.isEmpty }

    /// The length of what’s in the player, once it knows.
    private var itemLength: Double? {
        let length = player.currentItem?.duration.seconds ?? .nan
        return length.isFinite && length > 0 ? length : nil
    }

    private var timesMatch: Bool {
        guard let adsLength else { return true }
        return itemLength.map { abs($0 - adsLength) < 2 } ?? (source?.isFileURL == true)
    }

    /// The host’s own reads, moved along by the ads that were put in before them. That takes knowing what was
    /// put in. Until someone has looked, a file that’s exactly as long as the show will do.
    private var readsHere: [AdBreak] {
        guard !reads.isEmpty, timesMatch else { return [] }
        let sure = trusted ?? itemLength.flatMap { stated > 0 && abs($0 - stated) < 4 ? $0 : nil } ?? 0
        return reads.compactMap {
            let here = AdBreak(start: spot(atShowTime: $0.start), end: spot(atShowTime: $0.end))
            return here.end < sure ? here : nil
        }
    }

    /// Ads found in the loaded episode. `length` is that of the whole file, or nil while it is still
    /// arriving from the address that is playing.
    func setAds(_ found: [AdBreak], length: Double?, for id: String) {
        setAds(Findings(ads: found, length: length), for: id)
    }

    func setAds(_ findings: Findings, for id: String) {
        guard currentID == id else { return }
        let found = findings.ads
        added = found
        adsLength = findings.length
        trusted = findings.trusted
        markAds()
        // When the bitrate changes along the way, a player can only guess at times in a stream.
        // The copy has them right, so don’t wait for a quiet moment.
        if playing, skipsAds, !found.isEmpty || !reads.isEmpty, copy != nil, copyMatches, !timesMatch {
            markSpot()
            useCopy()
        }
        passAds()
    }

    /// Ads the notes give a time for. `stated` is the length of the show they count in.
    func setReads(_ found: [AdBreak], stated: Double, for id: String) {
        guard currentID == id, found != reads || stated != self.stated else { return }
        reads = found
        self.stated = stated
        markAds()
        passAds()
    }

    /// Put both kinds together, and listen for where they start.
    private func markAds() {
        var all: [AdBreak] = []
        for ad in ((timesMatch ? added : []) + readsHere).sorted(by: { $0.start < $1.start }) {
            if let last = all.last, ad.start - last.end < 1 {
                all[all.count - 1].end = max(last.end, ad.end)
            } else {
                all.append(ad)
            }
        }
        guard all != breaks else { return }
        breaks = all
        if let adObserver { player.removeTimeObserver(adObserver) }
        adObserver = nil
        guard !all.isEmpty else { return }
        let starts = all.map { NSValue(time: CMTime(seconds: $0.start, preferredTimescale: 600)) }
        adObserver = player.addBoundaryTimeObserver(forTimes: starts, queue: .main) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isSeeking else { return }
                self.tick(self.player.currentTime().seconds)
            }
        }
    }

    private func forgetAds() {
        if let adObserver { player.removeTimeObserver(adObserver) }
        adObserver = nil
        wayBack?.cancel()
        breaks = []
        added = []
        kept = []
        skipped = nil
        adsLength = nil
        trusted = nil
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
        dropLeftAt()
        let from = fraction
        skipped = jump.over
        wayBack?.cancel()
        wayBack = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            self?.skipped = nil
        }
        player.pause()
        runAfterSeek = true
        place(at: jump.to, save: true)
        if duration > 0 { race(from: from, to: fraction) }
        onSkip?()
    }

    func race(from: Double, to: Double) {
        let burst = Rush(from: from, to: to)
        rush = burst
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Rush.duration))
            if self?.rush == burst { self?.rush = nil }
        }
    }

    /// The reels race while the tape is wound past ads.
    struct Rush: Equatable {
        static let duration = 0.6
        let from: Double
        let to: Double
        let began = Date.now

        private func time(at date: Date) -> Double {
            min(1, max(0, date.timeIntervalSince(began) / Self.duration))
        }
        func way(at date: Date) -> Double { TapeMotion.ramp(time(at: date), 0, 1) }
        func smear(at date: Date) -> Double { 0.85 * sin(.pi * TapeMotion.ramp(time(at: date), 0.05, 1)) }
    }

    /// Hear the break that was just skipped after all.
    func playSkipped() {
        guard let ad = skipped else { return }
        wayBack?.cancel()
        skipped = nil
        kept.insert(ad)
        go(to: ad.start)
    }

    /// Time left to listen from here on, without the ads that will be skipped.
    func listening(after spot: Double) -> Double {
        let skipping = ads.reduce(0) { $0 + max(0, $1.end - max($1.start, spot)) }
        return max(0, duration - spot - skipping) / max(0.5, speed)
    }

    /// Times in the notes count from the top of the show, as it was before ads went in.
    func spot(atShowTime seconds: Double) -> Double {
        var spot = seconds
        for ad in added where ad.start <= spot { spot += ad.length }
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
            markAds()
        }
        updateSystem()
    }

    private func fail() {
        cancelLeadIn()
        stopWinding()
        // An address can run out during a long pause. See what else there is before giving up.
        if useCopy(whatever: true) { return }
        if let spare {
            self.spare = nil
            if let source { EpisodeCopy.discard(source) }
            partial = nil
            source = spare
            if adsLength == nil { forgetAds() }
            attach(spare)
            resume()
            return
        }
        if playing, source?.isFileURL == false, !Signal.shared.connected || Signal.lost(player.currentItem?.error) {
            starve(stopped: true)
            return
        }
        endRescue()
        playing = false
        waiting = false
        failure = "Couldn’t play this episode. Check your connection, then press Play."
        updateSystem()
    }

    /// The listener’s own Finish. Moves on exactly as reaching the end would.
    func complete() {
        player.pause()
        finish()
    }

    private func finish() {
        guard var item = episode, !item.completed else { return }
        stopWinding()
        cancelLeadIn()
        let wasPlaying = playing
        item.completed = true
        item.played = Date.now.timeIntervalSince1970
        item.position = item.duration > 0 ? item.duration : item.position
        episode = item
        endRescue()
        playing = false
        waiting = false
        skipped = nil
        dropLeftAt()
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
        if let poster, poster.made.episode == episode.id {
            info[MPMediaItemPropertyArtwork] = poster.square
            if #available(iOS 26, *) {
                info[MPNowPlayingInfoProperty3x4AnimatedArtwork] = poster.made.artwork(turning: playing)
            }
        } else if let cover {
            info[MPMediaItemPropertyArtwork] = cover
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func hang(_ made: Poster) {
        guard made.episode == currentID else { return }
        let square = made.square
        poster = (made, MPMediaItemArtwork(boundsSize: square.size) { _ in square })
        updateSystem()
    }

    func setArtwork(_ image: UIImage, for id: String) {
        guard show?.id == id else { return }
        cover = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        updateSystem()
    }

    /// Hear the buttons on the lock screen, headphones and car. Works with nothing in the deck yet.
    func connect() {
        guard positionObserver == nil else { return }
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        positionObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in self?.tick(time.seconds) }
        }
        let center = MPRemoteCommandCenter.shared()
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipForwardCommand.preferredIntervals = [30]
        bind(center.playCommand) { deck, _ in deck.play() }
        bind(center.pauseCommand) { deck, _ in deck.pause() }
        bind(center.togglePlayPauseCommand) { deck, _ in deck.toggle() }
        bind(center.skipBackwardCommand) { deck, amount in deck.skip(-(amount ?? 15)) }
        bind(center.skipForwardCommand) { deck, amount in deck.skip(amount ?? 30) }
        // Two presses on headphones, or the arrows on a steering wheel.
        bind(center.previousTrackCommand) { deck, amount in deck.skip(-(amount ?? 15)) }
        bind(center.nextTrackCommand) { deck, amount in deck.skip(amount ?? 30) }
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

    private func bind(_ command: MPRemoteCommand, _ action: @escaping @MainActor @Sendable (Deck, Double?) -> Void) {
        command.isEnabled = true
        let target = command.addTarget { [weak self] event in
            // “Skip ahead two minutes” comes with its own amount.
            let amount = (event as? MPSkipIntervalCommandEvent)?.interval ?? 0
            Task { @MainActor [weak self] in
                if let self { action(self, amount > 0 ? amount : nil) }
            }
            return .success
        }
        commands.append((command, target))
    }

    func disconnect() {
        pause()
        forgetAds()
        dropLeftAt()
        if let positionObserver { player.removeTimeObserver(positionObserver) }
        positionObserver = nil
        observations.removeAll()
        stopListening()
        for token in listeners { NotificationCenter.default.removeObserver(token) }
        listeners.removeAll()
        for (command, target) in commands { command.removeTarget(target) }
        commands.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}
