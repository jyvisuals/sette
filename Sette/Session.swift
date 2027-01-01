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
    var page: Page = .feed
    var showsMode = false
    var path: [Destination] = []
    var playerPath: [Destination] = []
    var playerVisible = false
    var showImporter = false
    var addingShow = false
    var linkingShow: Podcast?
    var importError: String?
    var feedback: Feedback?
    @ObservationIgnored private var hideFeedback: Task<Void, Never>?
    @ObservationIgnored private var currentReload = 0
    @ObservationIgnored private var discoveryDay: Int?
    @ObservationIgnored private var writes: Task<Void, Never>?
    @ObservationIgnored var localAudio: URL?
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
                    choose(item.episode, show: item.show)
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
        if playerVisible { playerPath.append(destination) } else { path.append(destination) }
    }

    func setPage(_ tab: Page) {
        path = []
        if page == tab && tab == .feed { showsMode = false }
        page = tab
    }

    func eject() {
        playerPath = []
        path = []
        page = .feed
        showsMode = false
        playerVisible = false
    }

    func choose(_ item: Episode, show: Podcast, open: Bool = true) {
        let current = shelf.episodes[item.id] ?? item
        if deck.episode?.id != item.id {
            let source = localAudio ?? downloads.url(for: current)
            deck.load(current, show: shelf.shows[show.id] ?? show, source: source)
        }
        if open {
            playerPath = []
            playerVisible = true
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
            choose(item, show: show, open: false)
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

    func refresh(_ shows: [Podcast]) async {
        guard !refreshing, !offlineFixture else { return }
        let sources = shows.filter { !$0.feed.isEmpty }
        guard !sources.isEmpty else {
            if !shows.isEmpty { notify("Link an RSS feed on a show to refresh it.") }
            return
        }
        refreshing = true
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
        await reload()
        if failed == sources.count {
            notify("Couldn’t reach the feeds. Your library is still here.")
        } else if failed > 0 {
            notify("\(new) new · \(failed) feeds unavailable")
        } else {
            notify(new == 0 ? "Up to date" : "\(new) new \(new == 1 ? "episode" : "episodes")")
        }
    }

    func loadNotes(_ episode: Episode, show: Podcast) async {
        guard !offlineFixture, episode.link.isEmpty, !show.feed.isEmpty else { return }
        // An old export can hold only a short description. Retrieve complete notes on demand.
        _ = try? await library.refresh(show)
        if let updated = try? await library.episode(episode.id), !Task.isCancelled {
            deck.updateNotes(updated)
        }
    }

    func discover(force: Bool = false) async {
        let day = Int(Date.now.timeIntervalSince1970 / .day)
        guard !loadingPicks, !offlineFixture, force || day != discoveryDay else { return }
        loadingPicks = true
        defer { loadingPicks = false }
        let result = await Discover.suggestions(for: shelf)
        guard !Task.isCancelled else { return }
        picks = result.filter { !shelf.dismissed.contains($0.id) }
        triedDiscovery = true
        discoveryDay = day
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
