import SwiftUI

enum Page: Int, CaseIterable, Identifiable {
    case feed, filter, discover
    var id: Self { self }
    var name: String { ["Feed", "Filter", "Discover"][rawValue] }
}

enum Destination: Hashable {
    case show(String)
    case guest(String)
    case preview(String)
    case downloads
}

enum Move { case first, last, remove, restore }

struct Feedback: Identifiable {
    let id = UUID()
    let message: String
    let undo: (() -> Void)?
    let created = Date.now
}

@MainActor @Observable
final class Session {
    let library: Library
    let deck = Deck()
    let downloads = Downloads()
    private(set) var shelf = Shelf()
    private(set) var feed: [EpisodeGroup] = []
    private(set) var revision = 0
    @ObservationIgnored private var guestIndex: Task<Void, Never>?
    private(set) var ready = false
    private(set) var importing = false
    private(set) var loadingPicks = false
    private(set) var picks: [Pick] = []
    private(set) var triedDiscovery = false
    private(set) var refreshing = false
    private(set) var refreshStatus = ""
    private(set) var quietRefresh = false
    private(set) var linking = false
    private(set) var linkStatus = ""
    private(set) var linkTried = Set(UserDefaults.standard.stringArray(forKey: "linkTried") ?? [])
    var page: Page = .feed
    var showsMode = false
    var path: [Destination] = []
    var playerPath: [Destination] = []
    var playerVisible = false
    let lift = RecorderLift()
    var showImporter = false
    var addingShow = false
    var linkingShow: Podcast?
    var importError: String?
    var feedback: Feedback?
    @ObservationIgnored private var hideFeedback: Task<Void, Never>?
    @ObservationIgnored private var currentReload = 0
    @ObservationIgnored private var discoveryDay: Int?
    @ObservationIgnored private var writes: Task<Void, Never>?
    @ObservationIgnored private var learnedColors: Set<String> = []
    @ObservationIgnored private var colorReload: Task<Void, Never>?
    @ObservationIgnored var localAudio: URL?
    @ObservationIgnored private var adSearch: Task<Void, Never>?
    /// How each adjusted cover sits on its tape. See `CassettePrint.fill`.
    private var coverFills = UserDefaults.standard.dictionary(forKey: "coverFills") as? [String: Double] ?? [:]
    @ObservationIgnored var offlineFixture = false

    init(library: Library = Library()) {
        #if targetEnvironment(simulator)
            if SimulatorFixtures.enabled {
                let testPath = SimulatorFixtures.folder.appendingPathComponent(UUID().uuidString)
                self.library = Library(at: testPath)
            } else {
                self.library = library
            }
        #else
            self.library = library
        #endif
        deck.onSave = { [weak self] episode, force in
            guard let self else { return }
            let before = self.shelf.episodes[episode.id]
            let speed = self.deck.speed
            let crossed = before?.qualifiesForResume(speed: speed) != episode.qualifiesForResume(speed: speed)
            self.enqueue({ try await $0.saveProgress(episode) }, reload: force || crossed || before?.played == 0)
        }
        deck.onEnd = { [weak self] item, autoplay in self?.finished(item, autoplay: autoplay) }
        deck.onSkip = { [weak self] in
            guard let self, playerVisible, UIApplication.shared.applicationState == .active else { return }
            DeckSounds.shared.play(.forward)
        }
        deck.onWake = { [weak self] in
            guard let self, let episode = deck.episode, let show = deck.show else { return }
            play(episode, show: show, autoplay: true)
        }
    }

    /// Put the last tape back in the deck, paused. iOS may be starting Sette only because someone pressed
    /// Play on their headphones, so this can’t wait for a window.
    func wake() {
        #if targetEnvironment(simulator)
            guard !SimulatorFixtures.enabled else { return }
        #endif
        deck.connect()
        Task {
            guard let (episode, show) = try? await library.lastTape(), deck.episode == nil else { return }
            deck.park(episode, show: show)
            showCover(show)
        }
    }

    /// For the lock screen and the car, also when the player is closed.
    private func showCover(_ show: Podcast) {
        guard let url = URL.podcast(show.artwork) else { return }
        Task { [deck] in
            if let image = await Artwork.shared.thumbnail(url, pixels: 1024) { deck.setArtwork(image, for: show.id) }
        }
    }

    func start() async {
        guard !ready else { return }
        #if targetEnvironment(simulator)
            if SimulatorFixtures.enabled {
                offlineFixture = true
                localAudio = try? await SimulatorFixtures.load(library)
                picks = SimulatorFixtures.picks()
                triedDiscovery = true
            }
            if let backup = SimulatorInput.backup { await importLibrary(backup) }
        #endif
        await reload()
        ready = true
        #if targetEnvironment(simulator)
            if offlineFixture {
                let args = ProcessInfo.processInfo.arguments
                if args.contains("-show-player"), let item = feed.first?.visible.first {
                    choose(item.episode, show: item.show, byHand: false)
                }
                if let place = args.dropFirst(1 + (args.firstIndex(of: "-recorder") ?? args.count)).first.flatMap(Double.init),
                    let item = feed.first?.visible.first
                {
                    choose(item.episode, show: item.show, open: false, byHand: false)
                    lift.pose(place)
                }
                if args.contains("-show-filter") { page = .filter }
                if args.contains("-show-shows") { showsMode = true }
                if args.contains("-show-discover") { page = .discover }
            }
        #endif
    }

    func reload() async {
        currentReload += 1
        let generation = currentReload
        do {
            let (data, ranked) = try await library.home()
            guard generation == currentReload else { return }
            shelf = data
            feed = ranked
            revision += 1
            if !offlineFixture && !data.isEmpty {
                guestIndex?.cancel()
                let cards = Array(ranked.flatMap(\.visible).prefix(32))
                guestIndex = Task { [weak self, library] in
                    do {
                        try await Task.sleep(for: .milliseconds(450))
                        if try await library.indexPeople(cards), !Task.isCancelled { await self?.reload() }
                    } catch {}
                }
            }
        } catch { importError = error.localizedDescription }
    }

    /// Keep quick successive taps, saves and undos in the same order across actor hops.
    func enqueue(_ operation: @escaping @Sendable (Library) async throws -> Void, reload shouldReload: Bool = true) {
        let prior = writes
        writes = Task { [weak self] in
            await prior?.value
            guard let self else { return }
            do {
                try await operation(library)
                if shouldReload { await reload() }
            } catch {
                notify(error.localizedDescription)
                await reload()
            }
        }
    }

    func waitForWrites() async { await writes?.value }

    func importLibrary(_ url: URL) async {
        guard !importing, url.isFileURL else { return }
        importing = true
        defer { importing = false }
        do {
            await waitForWrites()
            let counts = try await library.importBackup(from: url)
            await reload()
            picks = []
            triedDiscovery = false
            discoveryDay = nil
            eject()
            notify("\(counts.subscriptions) shows · \(counts.episodes.formatted()) episodes")
        } catch {
            importError = (error as? LibraryError)?.errorDescription ?? LibraryError.badImport.localizedDescription
        }
    }

    func notify(_ text: String, undo: (() -> Void)? = nil) {
        hideFeedback?.cancel()
        feedback = Feedback(message: text, undo: undo)
        hideFeedback = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(undo == nil ? 3 : 6)) } catch { return }
            self?.feedback = nil
        }
    }

    func undo() {
        hideFeedback?.cancel()
        let action = feedback?.undo
        feedback = nil
        action?()
    }

    func navigate(_ destination: Destination) {
        var target = destination
        if case .show(let id) = destination, shelf.shows[id] == nil,
            let pick = picks.first(where: { $0.show.id == id })
        {
            target = .preview(pick.id)
        }
        if playerVisible { playerPath.append(target) } else { path.append(target) }
    }

    func setPage(_ tab: Page) {
        path = []
        if page == tab && tab == .feed { showsMode = false }
        page = tab
    }

    /// The player holds its own copy of a show, from before its cover color was learned.
    func colored(_ show: Podcast) -> Podcast {
        guard let color = shelf.shows[show.id]?.coverColor, color != show.coverColor else { return show }
        var show = show
        show.coverColor = color
        return show
    }

    /// Nil when the cover decides for itself.
    func coverFill(_ show: Podcast) -> Double? { coverFills[show.id] }

    func setCoverFill(_ value: Double?, for show: Podcast) {
        coverFills[show.id] = value
        UserDefaults.standard.set(coverFills, forKey: "coverFills")
    }

    var returning: LoadedTape?

    func eject(returning tape: LoadedTape? = nil) {
        returning = tape
        playerPath = []
        path = []
        page = .feed
        showsMode = false
        playerVisible = false
        tapeOut = true
    }

    /// Put the player away and look at the Feed. The tape stays in the deck, and keeps playing.
    func showFeed() {
        path = []
        page = .feed
        showsMode = false
        playerVisible = false
    }

    /// A finger let go of the open recorder. Far or fast enough, and it goes; otherwise it falls back into place.
    func letGo(_ move: CGSize, flung: CGSize) {
        if TapeStroke.leaves(move, flung: flung) {
            lift.upward = move.height < 0
            showFeed()
        } else {
            lift.fallBack()
        }
    }

    @ObservationIgnored var pickup: CasePickup?

    /// A tap on an episode is the only event that can lift a jacket off a list.
    /// Returning from the mini player and automatic advances never replay it.
    func playFromShelf(_ item: Episode, show: Podcast, source: TapeSource) {
        let openCase = UserDefaults.standard.object(forKey: CaseTransfer.setting) as? Bool ?? true
        if !playerVisible,
            !UIAccessibility.isReduceMotionEnabled, openCase,
            let selection = source.pickup(show: show, fill: coverFill(show))
        {
            pickup = selection
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { choose(item, show: show) }
        } else {
            choose(item, show: show)
        }
    }

    /// Consume the old shell once, even when a new episode is selected from a show page.
    @ObservationIgnored var outgoingTape: (Episode, Podcast)?
    /// Nothing is in the deck, so the next tape goes straight in.
    @ObservationIgnored var tapeOut = false
    /// Someone picked this tape. The queue moving on by itself doesn’t count.
    @ObservationIgnored var pickedByHand = false

    func choose(
        _ item: Episode, show: Podcast, open: Bool = true, autoplay: Bool = true, byHand: Bool = true
    ) {
        let current = shelf.episodes[item.id] ?? item
        if deck.episode?.id != item.id {
            if let old = deck.episode, let previous = deck.show {
                outgoingTape = (old, colored(previous))
            } else if byHand {
                tapeOut = true
            }
            pickedByHand = byHand
            play(current, show: shelf.shows[show.id] ?? show, autoplay: autoplay)
        } else if byHand, autoplay, !deck.playing {
            // It’s in the deck already. All that’s missing is the sound.
            deck.play()
        }
        if open {
            playerPath = []
            playerVisible = true
        }
    }

    /// Put an episode in the deck and look for its ads.
    private func play(_ episode: Episode, show: Podcast, autoplay: Bool) {
        adSearch?.cancel()
        adSearch = nil
        showCover(show)
        defer { deck.setReads(HostReads.breaks(in: episode.notes), stated: episode.saidLength, for: episode.id) }
        if let file = localAudio ?? downloads.file(for: episode) ?? EpisodeCopy.file(episode.id) {
            let feed = localAudio == nil ? URL.podcast(episode.audio) : nil
            deck.load(episode, show: show, source: file, spare: feed, autoplay: autoplay)
            adSearch = Task { [deck] in
                guard let found = await EpisodeCopy.look(in: file, stated: episode.saidLength), !Task.isCancelled
                else { return }
                deck.setAds(found, for: episode.id)
            }
            return
        }
        let feed = URL.podcast(episode.audio)
        guard let feed, deck.skipsAds else {
            deck.load(episode, show: show, source: feed, autoplay: autoplay)
            return
        }
        deck.load(episode, show: show, source: nil, autoplay: autoplay, expected: true)
        findAds(in: episode, from: feed)
    }

    /// Find the ads of a streaming episode in a copy that’s made as it plays.
    private func findAds(in episode: Episode, from feed: URL) {
        let id = episode.id
        adSearch?.cancel()
        adSearch = Task { [deck] in
            // The next episode can start while the phone is locked, before there’s sound to keep Sette awake.
            let awake = UIApplication.shared.beginBackgroundTask(withName: "Next episode")
            let patience = Task {
                try? await Task.sleep(for: .seconds(4))
                // A slow answer shouldn’t hold up the show.
                if !Task.isCancelled { deck.supply(feed, spare: nil, for: id) }
                UIApplication.shared.endBackgroundTask(awake)
            }
            defer { patience.cancel() }
            var together = false
            for await news in EpisodeCopy.make(from: feed, id: id, stated: episode.saidLength) {
                switch news {
                case .address(let address): together = deck.supply(address, spare: feed, for: id)
                case .soFar(let found):
                    if together { deck.setAds(found, for: id) }
                case .whole(let file, let found):
                    deck.rest(on: file, for: id, matches: together)
                    if let found { deck.setAds(found, for: id) }
                }
            }
            guard !Task.isCancelled else { return }
            deck.supply(feed, spare: nil, for: id)
        }
    }

    func setSkipsAds(_ on: Bool) {
        deck.skipsAds = on
        guard on, !deck.looked, !deck.parked, let episode = deck.episode, downloads.file(for: episode) == nil,
            localAudio == nil, EpisodeCopy.file(episode.id) == nil, let feed = URL.podcast(episode.audio)
        else { return }
        findAds(in: episode, from: feed)
    }

    /// Mark an episode played, from the player or a row, with a way back.
    func finish(_ item: Episode) {
        let oldNext = shelf.next
        let oldLegacy = shelf.previousQueue
        if let current = deck.episode, current.id == item.id, let show = deck.show, !current.completed {
            let wasPlaying = deck.playing
            deck.complete()
            if deck.episode?.id == current.id { playerVisible = false }
            notify("Finished") { [weak self] in
                guard let self else { return }
                play(current, show: show, autoplay: wasPlaying)
                shelf.next = oldNext
                shelf.previousQueue = oldLegacy
                enqueue { library in
                    try await library.saveProgress(current)
                    try await library.changeQueue(oldNext, legacy: oldLegacy)
                }
            }
            return
        }
        let next = oldNext.filter { $0 != item.id }
        let legacy = oldLegacy.filter { $0 != item.id }
        shelf.next = next
        shelf.previousQueue = legacy
        enqueue { library in
            try await library.setCompleted(item.id, true)
            try await library.changeQueue(next, legacy: legacy)
        }
        notify("Marked as played") { [weak self] in
            self?.shelf.next = oldNext
            self?.shelf.previousQueue = oldLegacy
            self?.enqueue { library in
                try await library.setCompleted(item.id, false)
                try await library.changeQueue(oldNext, legacy: oldLegacy)
            }
        }
    }

    private func finished(_ episode: Episode, autoplay: Bool) {
        let next = shelf.next.filter { $0 != episode.id }
        let legacy = shelf.previousQueue.filter { $0 != episode.id }
        enqueue { library in
            try await library.saveProgress(episode)
            try await library.changeQueue(next, legacy: legacy)
        }
        if autoplay, let first = next.first, let item = shelf.episodes[first], let show = shelf.shows[item.showID] {
            choose(item, show: show, open: false, byHand: false)
        } else if autoplay && playerVisible && UIApplication.shared.applicationState == .active {
            DeckSounds.shared.play(.end)
        }
    }

    func act(_ item: Episode, _ move: Move) {
        let oldNext = shelf.next
        let oldLegacy = shelf.previousQueue
        var next = oldNext.filter { $0 != item.id }
        let legacy = oldLegacy.filter { $0 != item.id }
        let queued = oldNext.contains(item.id) || oldLegacy.contains(item.id)
        let remove = move == .remove && !queued
        let message: String
        switch move {
        case .first:
            next.insert(item.id, at: 0)
            message = "Playing next"
        case .last:
            next.append(item.id)
            message = "Added to Next"
        case .remove: message = queued ? "Out of Next" : "Removed from Feed"
        case .restore: message = "Restored episode"
        }
        let updated = next
        shelf.next = updated
        shelf.previousQueue = legacy
        enqueue { library in try await library.changeQueue(updated, legacy: legacy, removed: (item.id, remove)) }
        notify(message) { [weak self] in
            self?.shelf.next = oldNext
            self?.shelf.previousQueue = oldLegacy
            self?.enqueue { library in
                try await library.changeQueue(oldNext, legacy: oldLegacy, removed: (item.id, item.removed))
            }
        }
    }

    func adjustShow(_ original: Podcast, _ change: (inout Podcast) -> Void) {
        var show = shelf.shows[original.id] ?? original
        change(&show)
        shelf.shows[show.id] = show
        let value = show
        enqueue { try await $0.configure(value) }
    }

    func follow(_ name: String) {
        let new = !shelf.followed.contains(name)
        enqueue { try await $0.setFollow(name, new) }
    }

    func toggleSubscription(_ show: Podcast) {
        let old = show.subscribed
        adjustShow(show) { $0.subscribed = !old }
        notify(old ? "Show removed" : "Following show") { [weak self] in
            self?.adjustShow(show) { $0.subscribed = old }
        }
    }

    func speed(_ rate: Double) {
        guard let show = deck.show else { return }
        deck.changeSpeed(rate)
        adjustShow(show) { $0.speed = deck.speed }
    }

    func useSpeedEverywhere() {
        let rate = deck.speed
        UserDefaults.standard.set(rate, forKey: "newShowSpeed")
        enqueue { try await $0.setAllSpeeds(rate) }
        notify("All shows set to \(rate.rateLabel)")
    }

    func download(_ episode: Episode) {
        downloads.toggle(episode) { [weak self] text in self?.notify(text) }
    }

    /// A quiet refresh runs on its own and only speaks up through new rows in the Feed.
    /// Returns whether any publisher answered, so an offline attempt can be tried again soon.
    @discardableResult
    func refresh(_ shows: [Podcast], quiet: Bool = false) async -> Bool {
        guard !offlineFixture else { return false }
        if refreshing {
            // A pull during a quiet refresh should show that one’s progress.
            if !quiet { quietRefresh = false }
            return false
        }
        let sources = shows.filter { !$0.feed.isEmpty }
        guard !sources.isEmpty else {
            if !shows.isEmpty && !quiet { notify("Link an RSS feed on a show to refresh it.") }
            return false
        }
        refreshing = true
        quietRefresh = quiet
        defer {
            refreshing = false
            refreshStatus = ""
        }
        var new = 0
        var failed = 0
        for start in stride(from: 0, to: sources.count, by: 4) {
            guard !Task.isCancelled else { break }
            let end = min(sources.count, start + 4)
            refreshStatus = "Refreshing \(end) of \(sources.count)"
            let outcomes = await withTaskGroup(of: Int?.self, returning: [Int?].self) { group in
                for show in sources[start..<end] {
                    group.addTask { [library] in try? await library.refresh(show) }
                }
                var counts: [Int?] = []
                for await n in group { counts.append(n) }
                return counts
            }
            new += outcomes.compactMap { $0 }.reduce(0, +)
            failed += outcomes.filter { $0 == nil }.count
        }
        if new > 0 || !quietRefresh { await reload() }
        let reached = failed < sources.count && !Task.isCancelled
        guard !quietRefresh else { return reached }
        if failed == sources.count {
            notify("Couldn’t reach the feeds. Your library is still here.")
        } else if failed > 0 {
            notify("\(new) new · \(failed) feeds unavailable")
        } else {
            notify(new == 0 ? "Up to date" : "\(new) new \(new == 1 ? "episode" : "episodes")")
        }
        return reached
    }

    /// Take a show’s color from its cover the first time one loads. Covers arrive in bursts,
    /// so the lists redraw once after the last of them.
    func learnColor(_ id: String, from image: UIImage) {
        guard let show = shelf.shows[id], show.coverColor.isEmpty, let cover = image.cgImage,
            learnedColors.insert(id).inserted
        else { return }
        Task { [weak self] in
            let hex = await Task.detached(priority: .utility) { CoverColor.vivid(cover) }.value
            guard let self else { return }
            enqueue({ try await $0.setCoverColor(id, hex) }, reload: false)
            colorReload?.cancel()
            colorReload = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
                await self?.waitForWrites()
                await self?.reload()
            }
        }
    }

    /// Shows worth checking often: everything the listener still plays.
    var awakeShows: [Podcast] {
        let all = shelf.subscriptions
        let now = Date.now.timeIntervalSince1970
        let awake = all.filter { !$0.asleep(at: now) }
        return awake.isEmpty ? all : awake
    }

    /// Check for new episodes at most once an hour. Sleeping shows are checked once a day, so a
    /// show that comes back after years is still noticed.
    func refreshIfDue() async {
        guard ready, !offlineFixture, !refreshing, !shelf.isEmpty else { return }
        let defaults = UserDefaults.standard
        let now = Date.now.timeIntervalSince1970
        guard now - defaults.double(forKey: "lastAutoRefresh") > 3600 else { return }
        if await refresh(awakeShows, quiet: true) { defaults.set(now, forKey: "lastAutoRefresh") }
        guard !Task.isCancelled, now - defaults.double(forKey: "lastFullRefresh") > .day else { return }
        let awake = Set(awakeShows.map(\.id))
        let sleeping = shelf.subscriptions.filter { !awake.contains($0.id) }
        if await refresh(sleeping, quiet: true) { defaults.set(now, forKey: "lastFullRefresh") }
    }

    /// Pick up anything that should happen by itself when the app is open.
    func resumeWork() {
        Task { await refreshIfDue() }
        if UserDefaults.standard.bool(forKey: "linkingFeeds") { Task { await linkFeeds() } }
    }

    var unlinkedShows: [Podcast] { offlineFixture ? [] : shelf.subscriptions.filter(\.feed.isEmpty) }
    var showsToLink: [Podcast] { unlinkedShows.filter { !linkTried.contains($0.id) } }

    /// Runs only after the listener asks, because it sends show names to Apple. Shows they
    /// play go first. Apple limits searches, so this goes slowly and picks up where it left off.
    func linkFeeds(retry: Bool = false) async {
        guard !linking, !offlineFixture else { return }
        linking = true
        defer {
            linking = false
            linkStatus = ""
        }
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "linkingFeeds")
        if retry { linkTried = [] }
        let now = Date.now.timeIntervalSince1970
        let waiting = showsToLink
        guard !waiting.isEmpty else {
            defaults.set(false, forKey: "linkingFeeds")
            return
        }
        let ordered = waiting.filter { !$0.asleep(at: now) } + waiting.filter { $0.asleep(at: now) }
        var linked = 0
        var failures = 0
        for (index, show) in ordered.enumerated() {
            linkStatus = "Linking \(index + 1) of \(ordered.count)"
            do {
                if try await library.linkFeed(show) { linked += 1 }
                linkTried.insert(show.id)
                defaults.set(Array(linkTried), forKey: "linkTried")
                failures = 0
            } catch {
                failures += 1
                if failures == 3 {
                    await reload()
                    notify("Linking paused. It’ll pick up again next time you open Sette.")
                    return
                }
            }
            if index % 5 == 4 { await reload() }
            try? await Task.sleep(for: .seconds(3.2))
        }
        await reload()
        if showsToLink.isEmpty { defaults.set(false, forKey: "linkingFeeds") }
        notify("Linked \(linked) of \(ordered.count) shows")
    }

    func loadNotes(_ episode: Episode, show: Podcast) async {
        guard !offlineFixture, episode.link.isEmpty, !show.feed.isEmpty else { return }
        // An old export can hold only a short description. Retrieve complete notes on demand.
        _ = try? await library.refresh(show)
        if let updated = try? await library.episode(episode.id), !Task.isCancelled {
            deck.updateNotes(updated)
            deck.setReads(HostReads.breaks(in: updated.notes), stated: updated.saidLength, for: updated.id)
        }
    }

    func discover(force: Bool = false) async {
        let day = Int(Date.now.timeIntervalSince1970 / .day)
        guard !loadingPicks, !offlineFixture, force || day != discoveryDay else { return }
        loadingPicks = true
        defer { loadingPicks = false }
        let result = await mix()
        guard !Task.isCancelled else { return }
        picks = result
        triedDiscovery = true
        discoveryDay = day
    }

    private func mix() async -> [Pick] {
        let finished = (try? await library.finished(since: Date.now.timeIntervalSince1970 - 90 * .day)) ?? []
        return await Discover.suggestions(for: shelf, finished: finished, remix: remixes, besides: mixed)
            .filter { !shelf.dismissed.contains($0.id) }
    }

    private(set) var remixing = false
    @ObservationIgnored private var remixes = 0
    /// Shows that had a turn on an earlier mix.
    @ObservationIgnored private var mixed: Set<String> = []

    /// A new mix, without the shows from the last ones. Once they have all had a turn, it starts over.
    func remix() async {
        guard !remixing, !loadingPicks, !picks.isEmpty else { return }
        remixing = true
        defer { remixing = false }
        guard !offlineFixture else {
            picks.append(picks.removeFirst())
            return
        }
        let old = picks
        mixed.formUnion(old.map(\.id))
        remixes += 1
        var new = await mix()
        if new.count < 5 {
            mixed = Set((old + new).map(\.id))
            new += await mix().prefix(5 - new.count)
        }
        guard !new.isEmpty else {
            notify("Couldn’t make a new mix. Check your connection.")
            return
        }
        picks = new
        discoveryDay = Int(Date.now.timeIntervalSince1970 / .day)
    }

    func decide(_ pick: Pick, tryIt: Bool) {
        guard let index = picks.firstIndex(where: { $0.id == pick.id }) else { return }
        picks.remove(at: index)
        enqueue { try await $0.decide(pick, tryIt: tryIt) }
        if path.last == .preview(pick.id) { path.removeLast() }
        notify(tryIt ? "One episode added to Feed" : "Skipped") { [weak self] in
            guard let self else { return }
            self.picks.insert(pick, at: min(index, self.picks.count))
            self.enqueue { try await $0.decide(pick, tryIt: tryIt, undo: true) }
        }
    }
}

extension Library {
    func home() throws -> (Shelf, [EpisodeGroup]) {
        let shelf = try snapshot()
        return (shelf, Ranking.feed(shelf))
    }
}
