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
    /// The side the page comes from: 1 is the right.
    private(set) var pageStep = 1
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
            if before == nil, episode.position > 120, self.shelf.shows[episode.showID] == nil,
                let pick = self.picks.first(where: { $0.episode.id == episode.id })
            {
                // Played straight from Discover. Past a taste, it’s his.
                self.enqueue {
                    try await $0.decide(pick, tryIt: true)
                    try await $0.saveProgress(episode)
                }
                return
            }
            if before == nil, episode.position > 120, self.shelf.shows[episode.showID]?.subscribed == false {
                // The same for one from the page of a show he doesn’t follow.
                self.enqueue {
                    try await $0.sample(episode.id)
                    try await $0.saveProgress(episode)
                }
                return
            }
            self.enqueue({ try await $0.saveProgress(episode) }, reload: force || crossed || before?.played == 0)
        }
        deck.onEnd = { [weak self] item, autoplay in self?.finished(item, autoplay: autoplay) }
        deck.onSkip = { [weak self] in
            guard self != nil else { return }
            DeckSounds.shared.play(.zip)
        }
        downloads.tell = { [weak self] text in self?.notify(text) }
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
        downloads.connect()
        Signal.shared.listen { [weak self] in
            Task { @MainActor in self?.connectionChanged() }
        }
        Task {
            guard let (episode, show) = try? await library.lastTape(), deck.episode == nil else { return }
            deck.park(episode, show: show)
            showCover(show)
        }
    }

    /// No connection, so only what’s on the phone will play.
    private(set) var offline = false

    private func connectionChanged() {
        offline = !Signal.shared.connected
        stockUp()
    }

    /// Save what’s next, and clear what has been heard.
    func stockUp() {
        guard ready, !offlineFixture else { return }
        downloads.stock(shelf.next.compactMap { shelf.episodes[$0] }, playing: deck.currentID)
    }

    /// Plays without a connection: saved, or still around from the last time.
    func isHere(_ episode: Episode) -> Bool {
        downloads.saved.contains(episode.id) || EpisodeCopy.file(episode.id) != nil
    }

    @ObservationIgnored private var hanging: Task<Void, Never>?
    @ObservationIgnored private var posters: [String: Poster] = [:]

    /// For the lock screen, the pill and the car, also when the player is closed. First the cover, and then the
    /// tape itself.
    private func showCover(_ show: Podcast) {
        hanging?.cancel()
        hanging = Task { [weak self] in
            if let url = URL.podcast(show.artwork), let image = await Artwork.shared.thumbnail(url, pixels: 1024) {
                self?.deck.setArtwork(image, for: show.id)
            }
            // Not while the tape is still on its way in.
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            await self?.hangPoster()
        }
    }

    /// The picture of the tape that’s in, as far along as it is now. Nothing can be drawn while the phone is
    /// locked, so the next tape gets its picture ahead of time.
    func hangPoster() async {
        guard !offlineFixture, let episode = deck.episode, let show = deck.show else { return }
        if let poster = await poster(episode, show) { deck.hang(poster) }
        guard !Task.isCancelled, let id = shelf.next.first(where: { $0 != episode.id }),
            let next = shelf.episodes[id], let show = shelf.shows[next.showID]
        else { return }
        _ = await poster(next, show)
        posters = posters.filter { [deck.currentID, id].contains($0.key) }
    }

    private func poster(_ episode: Episode, _ show: Podcast) async -> Poster? {
        let made = posters[episode.id]
        if let made, abs(made.progress - episode.fraction) < 0.04 { return made }
        guard UIApplication.shared.applicationState != .background else { return made }
        let show = colored(show)
        var image: UIImage?
        if let url = URL.podcast(show.artwork) {
            image = await Artwork.shared.thumbnail(url, pixels: 1024)
            // Without its cover it wouldn’t be the same tape.
            guard image != nil else { return made }
        }
        let tape = LoadedTape(
            episode: episode, show: show, image: image, progress: episode.fraction, fill: coverFill(show))
        guard !Task.isCancelled, let (poster, film) = await Poster.make(tape) else { return made }
        if Poster.moves { PosterFilms.shared.make(film) }
        posters[episode.id] = poster
        return poster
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
        for id in UserDefaults.standard.stringArray(forKey: "looking") ?? [] {
            try? await library.lookAway(from: id, keeping: downloads.saved)
        }
        looking = []
        await reload()
        ready = true
        stockUp()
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
                if args.contains("-show-question"), let pick = picks.first {
                    choose(pick.episode, show: pick.show, byHand: false)
                    try? await Task.sleep(for: .seconds(1.5))
                    deck.complete()
                }
                if args.contains("-rush") {
                    for _ in 0..<20 {
                        try? await Task.sleep(for: .seconds(1.5))
                        deck.race(from: deck.fraction, to: deck.fraction + 0.03)
                    }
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
            stockUp()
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
        } catch {
            if (error as? LibraryError)?.isDamage == true {
                damaged = true
            } else {
                importError = error.localizedDescription
            }
        }
    }

    // MARK: Copies

    /// The library can’t be read any more. The last copy can take its place.
    var damaged = false
    /// A copy that’s ready to go somewhere.
    var sharing: LibraryCopies.Copy?
    @ObservationIgnored private var copying = false

    func saveCopy() async {
        guard !copying, !offlineFixture else { return }
        copying = true
        defer { copying = false }
        notify("Making a copy…")
        await waitForWrites()
        let file = library.file
        do {
            let url = try await Task.detached(priority: .userInitiated) { try LibraryCopies.make(of: file) }.value
            sharing = LibraryCopies.Copy(url: url, date: .now)
        } catch { notify("Couldn’t make a copy. Check the available space and try again.") }
    }

    /// Once a week, quietly.
    private func copyIfDue() async {
        guard ready, !copying, !offlineFixture, !shelf.isEmpty, LibraryCopies.isDue() else { return }
        copying = true
        defer { copying = false }
        let file = library.file
        _ = await Task.detached(priority: .utility) { try? LibraryCopies.make(of: file) }.value
    }

    /// Nil starts over with an empty library.
    func restore(_ copy: LibraryCopies.Copy?) async {
        do {
            try await library.restore(from: copy?.url)
            await reload()
            if copy != nil { notify("Your library is back") }
        } catch { importError = "That copy couldn’t be opened. Choose another one in Files with Import history." }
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
                if (error as? LibraryError)?.isDamage != true { notify(error.localizedDescription) }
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
            path = []
            page = .feed
            showsMode = false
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
        if case .show(let id) = destination, shelf.shows[id] == nil {
            if let pick = picks.first(where: { $0.show.id == id }) {
                look(at: pick.show, pick.episode)
            } else if let show = deck.show, show.id == id {
                look(at: show, deck.episode)
            }
        }
        if playerVisible { playerPath.append(destination) } else { path.append(destination) }
    }

    // MARK: A show that isn’t his

    /// Shows he only opened to look at. They go again, unless something came of it.
    @ObservationIgnored private var looking: Set<String> = [] {
        didSet { UserDefaults.standard.set(Array(looking), forKey: "looking") }
    }
    /// Their episodes are on the way.
    private(set) var fetching: Set<String> = []

    private func look(at show: Podcast, _ episode: Episode?) {
        shelf.shows[show.id] = show
        looking.insert(show.id)
        enqueue { try await $0.look(at: show, episode) }
    }

    /// Nobody checks the feed of a show that isn’t followed, so its page does when it’s opened.
    func fill(_ id: String) async {
        guard !offlineFixture, let show = shelf.shows[id], !show.subscribed, !show.feed.isEmpty,
            show.refreshed < Date.now.timeIntervalSince1970 - 3600, fetching.insert(id).inserted
        else { return }
        await waitForWrites()
        let answered = (try? await library.refresh(show)) != nil
        fetching.remove(id)
        if answered {
            await reload()
        } else if !Task.isCancelled {
            notify("Couldn’t reach its feed. Pull down to try again.")
        }
    }

    private func lookAway() {
        let left = looking.filter { !path.contains(.show($0)) && !playerPath.contains(.show($0)) }
        guard !left.isEmpty else { return }
        looking.subtract(left)
        let keeping = downloads.saved.union(downloads.queued).union([deck.currentID].compactMap { $0 })
        enqueue { library in for id in left { try await library.lookAway(from: id, keeping: keeping) } }
    }

    func setPage(_ tab: Page) {
        let deep = !path.isEmpty
        path = []
        if page == tab && tab == .feed { showsMode = false }
        guard page != tab else { return }
        pageStep = tab.rawValue > page.rawValue ? 1 : -1
        // A page on top of it slides away by itself.
        withAnimation(deep ? nil : .smooth(duration: 0.36)) { page = tab }
    }

    // MARK: A show out of the rack

    private(set) var rack: RackMove?
    /// The case that was pulled out for the page that’s open, and where it came from.
    private(set) var pulled: (move: RackMove, source: TapeSource)?
    /// The cover at the top of a show’s page, on the screen.
    @ObservationIgnored private(set) var landing = CGRect(x: 17, y: 117, width: 96, height: 61.4)

    func pullOut(_ show: Podcast, from source: TapeSource) {
        guard !UIAccessibility.isReduceMotionEnabled, path.isEmpty, !playerVisible, rack == nil,
            let move = source.pull(show)
        else { return navigate(.show(show.id)) }
        pulled = (move, source)
        rack = move
        DeckSounds.shared.play(.slide)
        quietly { path.append(.show(show.id)) }
    }

    /// Nil when the page slides away like any other.
    func wayBack(from id: String) -> (() -> Void)? {
        guard let pulled, pulled.move.show.id == id, path == [.show(id)], shelf.shows[id]?.subscribed == true,
            !UIAccessibility.isReduceMotionEnabled
        else { return nil }
        return { [weak self] in
            guard let self, rack == nil else { return }
            guard let move = pulled.move.back(from: landing) else {
                path.removeLast()
                return
            }
            rack = move
            DeckSounds.shared.play(.slide)
            quietly { self.path = [] }
        }
    }

    /// The rack is as it was, unless a star or a new episode moved the show.
    func findSlot() async {
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(12))
            guard let frame = pulled?.source.frame else { continue }
            rack?.slot = frame
            return
        }
    }

    func racked(_ move: RackMove) {
        guard rack?.id == move.id else { return }
        rack = nil
        if !move.opens { pulled = nil }
        if DeckFeel.enabled { UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.6) }
    }

    func landed(at frame: CGRect, for id: String) {
        if pulled?.move.show.id == id { landing = frame }
    }

    /// Someone swiped back, or went to another page.
    func pathChanged() {
        if rack == nil, pulled.map({ path.first != .show($0.move.show.id) }) == true { pulled = nil }
        guard !looking.isEmpty else { return }
        Task { [weak self] in
            // The page is still on its way out.
            try? await Task.sleep(for: .seconds(0.8))
            self?.lookAway()
        }
    }

    private func quietly(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    // MARK: Behind the small player

    private(set) var flights: [Flight] = []
    private(set) var landings = 0
    /// Picks that just went into Next. They stay in the mix for a moment, with a check.
    private(set) var taken: Set<String> = []

    /// What comes after this tape, as far as it shows.
    var waiting: [Waiting] {
        Array(
            shelf.next.lazy.filter { $0 != self.deck.currentID }.compactMap { id in
                let show = self.shelf.episodes[id].flatMap { self.shelf.shows[$0.showID] }
                return (show ?? self.flights.first { $0.id == id }?.show).map { Waiting(id: id, show: $0) }
            }.prefix(NextStack.most))
    }

    private func toss(_ id: String, show: Podcast, from source: TapeSource?) {
        guard deck.currentID != nil, deck.currentID != id, !UIAccessibility.isReduceMotionEnabled, !playerVisible,
            !flights.contains(where: { $0.id == id }), let frame = source?.frame
        else { return }
        flights.append(Flight(id: id, show: show, from: frame))
        DeckSounds.shared.play(.slide)
    }

    func land(_ id: String) {
        flights.removeAll { $0.id == id }
        landings += 1
        DeckSounds.shared.play(.pause)
        if DeckFeel.enabled { UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7) }
    }

    /// The player holds its own copy of a show, from before its cover color was learned or it was kept.
    func colored(_ show: Podcast) -> Podcast {
        guard let known = shelf.shows[show.id] else { return show }
        var show = show
        show.coverColor = known.coverColor
        show.trial = known.trial
        show.stats = known.stats
        return show
    }

    /// Nil when the cover decides for itself.
    func coverFill(_ show: Podcast) -> Double? { coverFills[show.id] }

    func setCoverFill(_ value: Double?, for show: Podcast) {
        coverFills[show.id] = value
        UserDefaults.standard.set(coverFills, forKey: "coverFills")
    }

    var returning: LoadedTape?
    /// It’s on its way to the window in the bar.
    var stowing = false
    /// The door was open already, with the tape popped up. The way back starts from there.
    @ObservationIgnored var returnHead = 0.0

    /// The tape goes back in its case, and the page that was there before is still there.
    func eject(returning tape: LoadedTape? = nil) {
        returning = tape
        question = nil
        playerPath = []
        playerVisible = false
        tapeOut = true
    }

    /// Put the player away and go on where the listener was. The tape stays in the deck, and keeps playing.
    func putAway() {
        question = nil
        playerVisible = false
    }

    /// A finger let go of the open recorder. Far or fast enough, and it goes; otherwise it falls back into place.
    func letGo(_ move: CGSize, flung: CGSize) {
        if TapeStroke.leaves(move, flung: flung) {
            lift.upward = move.height < 0
            putAway()
        } else {
            lift.fallBack()
        }
    }

    @ObservationIgnored var pickup: CasePickup?

    /// A tap on an episode is the only event that can lift a jacket off a list.
    /// Returning from the mini player and automatic advances never replay it.
    func playFromShelf(_ item: Episode, show: Podcast, source: TapeSource) {
        let openCase = UserDefaults.standard.object(forKey: CaseTransfer.setting) as? Bool ?? true
        // A tape that’s in the deck has left its case. The player only has to come up.
        noticeTape()
        let inside = deck.currentID == item.id && !tapeOut
        if !inside, !playerVisible,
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
    /// Whatever plays is in the deck, also when it was taken out before.
    private func noticeTape() {
        if deck.playing { tapeOut = false }
    }

    /// The player comes up with the tape that lies in the window of the bar.
    func openPlayer() {
        tapeOut = false
        playerPath = []
        playerVisible = true
    }

    /// Someone picked this tape. The queue moving on by itself doesn’t count.
    @ObservationIgnored var pickedByHand = false

    /// A cold start from the play key gets the leader. Resuming a pause is immediate.
    func pressPlay() {
        if deck.parked, let episode = deck.episode, let show = deck.show {
            play(episode, show: show, autoplay: true, latchAfter: 0)
        } else {
            deck.toggle()
        }
    }

    func choose(
        _ item: Episode, show: Podcast, open: Bool = true, autoplay: Bool = true, byHand: Bool = true,
        head: Double = 0
    ) {
        let current = shelf.episodes[item.id] ?? item
        noticeTape()
        if deck.episode?.id != item.id {
            if let old = deck.episode, let previous = deck.show {
                outgoingTape = (old, colored(previous))
            } else if byHand {
                tapeOut = true
            }
            pickedByHand = byHand
            // The insert and swap recordings have different catches. For a drag,
            // subtract the part of the recording already covered by the hand.
            let catchTime = tapeOut || UIAccessibility.isReduceMotionEnabled ? 1.05 : 1.182
            let latch = pickup != nil
                ? CaseTransfer.duration * CaseTransfer.latchTime / CaseTransfer.end
                : catchTime - head * TapeMotion.Change.swap.duration
            play(current, show: shelf.shows[show.id] ?? show, autoplay: autoplay, latchAfter: byHand ? latch : nil)
        } else if byHand, autoplay, !deck.playing {
            // It’s in the deck already. All that’s missing is the sound.
            pressPlay()
        }
        if open {
            playerPath = []
            playerVisible = true
        }
    }

    /// Put an episode in the deck and look for its ads.
    private func play(_ episode: Episode, show: Podcast, autoplay: Bool, latchAfter: Double? = nil) {
        adSearch?.cancel()
        adSearch = nil
        showCover(show)
        defer { deck.setReads(HostReads.breaks(in: episode.notes), stated: episode.saidLength, for: episode.id) }
        if let file = localAudio ?? downloads.file(for: episode) ?? EpisodeCopy.file(episode.id) {
            let feed = localAudio == nil ? URL.podcast(episode.audio) : nil
            deck.load(episode, show: show, source: file, spare: feed, autoplay: autoplay, latchAfter: latchAfter)
            adSearch = Task { [deck] in
                guard let found = await EpisodeCopy.look(in: file, stated: episode.saidLength), !Task.isCancelled
                else { return }
                deck.setAds(found, for: episode.id)
            }
            return
        }
        let feed = URL.podcast(episode.audio)
        guard let feed, deck.skipsAds else {
            deck.load(episode, show: show, source: feed, autoplay: autoplay, latchAfter: latchAfter)
            return
        }
        deck.load(episode, show: show, source: nil, autoplay: autoplay, expected: true, latchAfter: latchAfter)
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
                case .address(let address, let partial):
                    together = deck.supply(address, spare: feed, for: id, partial: partial)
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
            // Marking a tape as played after a few minutes isn’t hearing it out.
            marking = current.fraction < 0.7
            deck.complete()
            marking = false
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

    /// The show whose tape just ended with someone watching. The recorder asks whether to keep it.
    struct Question: Equatable {
        let show: Podcast
        /// Three listens have answered it already.
        var kept = false
    }
    private(set) var question: Question?
    @ObservationIgnored private var marking = false

    /// A show from Discover goes on trial when one of its tapes has ended: its new episodes come in, and there
    /// is something to ask. After three listens it stays.
    private func tryOut(after episode: Episode) -> Question? {
        guard let show = shelf.shows[episode.showID] ?? deck.show, show.id == episode.showID else { return nil }
        let now = Date.now.timeIntervalSince1970
        guard show.subscribed else {
            let pick = picks.first { $0.episode.id == episode.id }
            guard !marking, episode.sample || shelf.episodes[episode.id]?.sample == true || pick != nil else { return nil }
            if shelf.shows[show.id] == nil, let pick {
                enqueue({
                    try await $0.decide(pick, tryIt: true)
                    try await $0.saveProgress(episode)
                }, reload: false)
            }
            adjustShow(show) {
                $0.subscribed = true
                $0.trial = .asked
                $0.added = now
            }
            Task { [weak self, library, offlineFixture] in
                await self?.waitForWrites()
                if !offlineFixture { _ = try? await library.refresh(show) }
                try? await library.offerNewest(of: show.id)
                await self?.reload()
            }
            return Question(show: shelf.shows[show.id] ?? show)
        }
        guard show.trying(at: now) else { return nil }
        if show.stats.listens >= 2 {
            adjustShow(show) { $0.trial = .kept }
            return Question(show: shelf.shows[show.id] ?? show, kept: true)
        }
        return show.trial == .asked ? Question(show: show) : nil
    }

    /// The tape that ended is still in the deck, so the recorder can ask again.
    func askAgain() {
        guard question == nil, deck.episode?.completed == true, let id = deck.show?.id, let show = shelf.shows[id],
            show.trial == .asked, show.subscribed
        else { return }
        question = Question(show: show)
    }

    /// The recorder stops asking. Without an answer, the Feed asks instead.
    func dropQuestion() { question = nil }

    /// The words can wait until the tab has landed.
    func answer(_ show: Podcast, keep: Bool, tellAfter delay: Double = 0) {
        adjustShow(show) {
            $0.subscribed = keep
            $0.trial = keep ? .kept : .none
        }
        let words = keep ? "Keeping \(show.title)" : "Let go of \(show.title)"
        let undo = { [weak self] in
            self?.adjustShow(show) {
                $0.subscribed = true
                $0.trial = .asked
            }
        }
        guard delay > 0 else { return notify(words, undo: { undo() }) }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            self?.notify(words, undo: { undo() })
        }
    }

    private func finished(_ episode: Episode, autoplay: Bool) {
        let next = shelf.next.filter { $0 != episode.id }
        let legacy = shelf.previousQueue.filter { $0 != episode.id }
        let watched = playerVisible && UIApplication.shared.applicationState == .active
        let asks = tryOut(after: episode)
        enqueue { library in
            try await library.saveProgress(episode)
            try await library.changeQueue(next, legacy: legacy)
        }
        if autoplay, let first = next.first, let item = shelf.episodes[first], let show = shelf.shows[item.showID] {
            choose(item, show: show, open: false, byHand: false)
        } else {
            if autoplay && watched { DeckSounds.shared.play(.end) }
            if watched { question = asks }
        }
    }

    func act(_ item: Episode, _ move: Move, from source: TapeSource? = nil) {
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
        let adding = move == .first || move == .last
        if adding, let show = shelf.shows[item.showID] { toss(item.id, show: show, from: source) }
        // From a show he doesn’t follow. It’s a try, like one from Discover.
        let tries = adding && !item.sample && shelf.shows[item.showID]?.subscribed == false
        enqueue { library in
            if tries { try await library.sample(item.id) }
            try await library.changeQueue(updated, legacy: legacy, removed: (item.id, remove))
        }
        notify(message) { [weak self] in
            self?.shelf.next = oldNext
            self?.shelf.previousQueue = oldLegacy
            self?.enqueue { library in
                if tries { try await library.sample(item.id, false) }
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
        adjustShow(show) {
            $0.subscribed = !old
            // Or it would count as one he hasn’t played in a long time.
            if !old { $0.added = Date.now.timeIntervalSince1970 }
        }
        notify(old ? "Show removed" : "Following show") { [weak self] in
            self?.adjustShow(show) {
                $0.subscribed = old
                $0.added = show.added
            }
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
        downloads.toggle(episode)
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
        var unseen = 0
        var shown = Date.now
        refreshStatus = "Refreshing 1 of \(sources.count)"
        // A few at a time. One slow publisher doesn’t hold up the others.
        await withTaskGroup(of: Int?.self) { group in
            var asked = min(6, sources.count)
            for show in sources.prefix(asked) { group.addTask { [library] in try? await library.refresh(show) } }
            var answered = 0
            while let outcome = await group.next() {
                answered += 1
                if let outcome {
                    new += outcome
                    unseen += outcome
                } else {
                    failed += 1
                }
                refreshStatus = "Refreshing \(min(sources.count, answered + 1)) of \(sources.count)"
                if unseen > 0, Date.now.timeIntervalSince(shown) > 2 {
                    await reload()
                    unseen = 0
                    shown = .now
                }
                guard !Task.isCancelled, asked < sources.count else { continue }
                let show = sources[asked]
                asked += 1
                group.addTask { [library] in try? await library.refresh(show) }
            }
        }
        if unseen > 0 || failed < sources.count || !quietRefresh { await reload() }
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

    /// Says so when a show’s feed has been quiet while others did answer.
    func silence(of show: Podcast) -> String? {
        let now = Date.now.timeIntervalSince1970
        guard !show.feed.isEmpty, show.subscribed, !offline, !offlineFixture else { return nil }
        let checked = UserDefaults.standard.double(
            forKey: show.asleep(at: now) ? "lastFullRefresh" : "lastAutoRefresh")
        guard show.refreshed > 0 else {
            return checked - show.added > 2 * .day ? "Its feed hasn’t answered yet" : nil
        }
        guard checked - show.refreshed > 1.5 * .day else { return nil }
        let date = Date(timeIntervalSince1970: show.refreshed)
        let style = Date.FormatStyle.dateTime.month(.wide).day()
        let old = now - show.refreshed > 300 * .day
        return "No answer since " + date.formatted(old ? style.year() : style)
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
        Task {
            await refreshIfDue()
            // The Feed’s suggestion shouldn’t wait for a visit to Discover.
            if Signal.shared.free, !shelf.isEmpty { await discover() }
            await copyIfDue()
        }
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
        if !force, discoveryDay == nil, let saved = await SavedMix.read(), saved.day == day {
            picks = saved.picks.filter { !shelf.dismissed.contains($0.id) && shelf.shows[$0.show.id] == nil }
            remixes = saved.remixes
            mixed = Set(saved.mixed)
            if !picks.isEmpty {
                triedDiscovery = true
                discoveryDay = day
                return
            }
        }
        let result = await mix()
        guard !Task.isCancelled else { return }
        picks = result
        triedDiscovery = true
        discoveryDay = day
        keepMix(day)
    }

    private func keepMix(_ day: Int) {
        guard !picks.isEmpty else { return }
        let mix = SavedMix(day: day, picks: picks, remixes: remixes, mixed: Array(mixed))
        Task.detached(priority: .utility) { mix.write() }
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
        let day = Int(Date.now.timeIntervalSince1970 / .day)
        discoveryDay = day
        keepMix(day)
    }

    func skip(_ pick: Pick) {
        guard let index = picks.firstIndex(where: { $0.id == pick.id }), !taken.contains(pick.id) else { return }
        _ = withAnimation(Motion.travel) { picks.remove(at: index) }
        enqueue { try await $0.decide(pick, tryIt: false) }
        if path.last == .preview(pick.id) { path.removeLast() }
        notify("Skipped") { [weak self] in
            guard let self else { return }
            self.picks.insert(pick, at: min(index, self.picks.count))
            self.enqueue { try await $0.decide(pick, tryIt: false, undo: true) }
        }
    }

    /// A pick goes into Next, and its show comes along to be tried out.
    func take(_ pick: Pick, _ place: Move = .last, from source: TapeSource? = nil) {
        guard let index = picks.firstIndex(where: { $0.id == pick.id }), !taken.contains(pick.id) else { return }
        let id = pick.episode.id
        let oldNext = shelf.next
        let legacy = shelf.previousQueue
        var next = oldNext.filter { $0 != id }
        next.insert(id, at: place == .first ? 0 : next.count)
        let updated = next
        // It shows behind the player before the library has read it back.
        if shelf.shows[pick.show.id] == nil { shelf.shows[pick.show.id] = pick.show }
        if shelf.episodes[id] == nil { shelf.episodes[id] = pick.episode }
        shelf.next = updated
        toss(id, show: pick.show, from: source)
        enqueue {
            try await $0.decide(pick, tryIt: true)
            try await $0.changeQueue(updated, legacy: legacy)
        }
        if path.last == .preview(pick.id) { path.removeLast() }
        taken.insert(pick.id)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.95))
            guard let self, taken.remove(pick.id) != nil else { return }
            withAnimation(Motion.travel) { self.picks.removeAll { $0.id == pick.id } }
        }
        notify(place == .first ? "Playing next" : "Added to Next") { [weak self] in
            guard let self else { return }
            if self.taken.remove(pick.id) == nil { self.picks.insert(pick, at: min(index, self.picks.count)) }
            self.shelf.next = oldNext
            self.enqueue {
                try await $0.changeQueue(oldNext, legacy: legacy)
                try await $0.decide(pick, tryIt: true, undo: true)
            }
        }
    }
}

/// The day’s mix, so it’s the same tape when Sette is opened again.
private struct SavedMix: Codable, Sendable {
    var day: Int
    var picks: [Pick]
    var remixes: Int
    var mixed: [String]

    private static let file = URL.cachesDirectory.appendingPathComponent("Mix.json")

    static func read() async -> SavedMix? {
        await Task.detached(priority: .userInitiated) {
            (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(SavedMix.self, from: $0) }
        }.value
    }

    func write() { try? JSONEncoder().encode(self).write(to: Self.file, options: .atomic) }
}

extension Library {
    func home() throws -> (Shelf, [EpisodeGroup]) {
        let shelf = try snapshot()
        return (shelf, Ranking.feed(shelf))
    }
}
