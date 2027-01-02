import XCTest
import ZIPFoundation

@testable import Sette

final class LibraryTests: XCTestCase {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    func testImportReadsWALIsIdempotentAndPreservesProgress() async throws {
        let folder = root.appendingPathComponent("fixture.pcasts", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let db = try Database(at: folder.appendingPathComponent("test.sqlite3"))
        try db.execute(
            """
            CREATE TABLE SJPodcast AS SELECT 'a' AS uuid, 'Northern Lake' AS title,
              'Studio' AS author,'History' AS podcastCategory, 1 AS subscribed, 1700000000000 AS addedDate,
              '#555555' AS primaryColor, '#000000' AS backgroundColor, 1.3 AS playbackSpeed,
              1 AS overrideGlobalEffects, 25 AS startFrom, 0 AS wasDeleted
            """)
        try db.execute(
            """
            CREATE TABLE SJEpisode AS SELECT 'b' AS uuid, 'a' AS podcastUuid, 'Winter' AS title,
              1700000000456 AS publishedDate, 1800 AS duration, 52 AS playedUpTo,
              2 AS playingStatus, 1700001234 AS lastPlaybackInteractionDate, 0 AS archived,
              0 AS wasDeleted, 'https://example.org/b.mp3' AS downloadUrl, 'Record' AS episodeDescription
            """)
        try db.execute(
            "CREATE TABLE SJPlaylistEpisode AS SELECT 'b' AS episodeUuid,0 AS episodePosition,1 AS playlist_id,0 AS wasDeleted"
        )
        let file = root.appendingPathComponent("archive.zip")
        try withExtendedLifetime(db) {
            try FileManager.default.zipItem(at: folder, to: file, compressionMethod: .deflate)
        }
        let lib = Library(at: root.appendingPathComponent("Library"))
        let counts = try await lib.importBackup(from: file)
        XCTAssertEqual(counts, ImportCounts(subscriptions: 1, episodes: 1, queue: 1))
        let before = try await lib.snapshot()
        let show = try XCTUnwrap(before.shows["a"])
        XCTAssertEqual(show.speed, 1.3)
        XCTAssertEqual(show.intro, 25)
        XCTAssertEqual(show.added, 1_700_000_000)
        XCTAssertEqual(before.previousQueue, ["b"])
        var episode = try XCTUnwrap(before.episodes["b"])
        XCTAssertEqual(episode.position, 52)
        XCTAssertEqual(episode.published, 1700000000.456, accuracy: 0.01)
        episode.position = 620
        try await lib.saveProgress(episode)
        try await lib.changeQueue(["b"], legacy: [])
        let second = try await lib.importBackup(from: file)
        XCTAssertEqual(second.episodes, 1)
        let after = try await lib.snapshot()
        XCTAssertEqual(after.episodes["b"]?.position, 620)
        XCTAssertEqual(after.next, ["b"])
        XCTAssertEqual(after.previousQueue, [])
        let invalid = root.appendingPathComponent("invalid.zip")
        try Data("not a backup".utf8).write(to: invalid)
        do {
            _ = try await lib.importBackup(from: invalid)
            XCTFail("Bad input must be rejected")
        } catch {}
        let recovered = try await lib.snapshot()
        XCTAssertEqual(recovered.episodes["b"]?.position, 620)
    }

    func testPublisherRefreshKeepsProgressWhenEnclosureChanges() async throws {
        let library = Library(at: root)
        let show = Podcast(id: "a", title: "Garden")
        let episode = Episode(
            id: "b", showID: show.id, title: "Chapter", published: 1_700_000_000, duration: 1840, position: 1220,
            audio: "https://example.org/a.mp3")
        try await library.insertShow(show)
        try await library.insertEpisode(episode)
        var fresh = Episode(
            id: "c", showID: show.id, title: "Chapter", published: episode.published + 120, duration: 1840)
        fresh.audio = "https://example.org/c.mp3"
        fresh.guid = "permanent"
        fresh.notes = "Longer notes"
        var feed = FeedDocument(show: show, episodes: [fresh])
        try await library.merge(feed, into: show.id)
        feed.episodes[0].title = "Revised title"
        try await library.merge(feed, into: show.id)
        let shelf = try await library.snapshot()
        XCTAssertEqual(shelf.total, 1)
        XCTAssertEqual(shelf.episodes["b"]?.audio, fresh.audio)
        XCTAssertEqual(shelf.episodes["b"]?.position, 1220)
        XCTAssertEqual(shelf.episodes["b"]?.notes, fresh.notes)
    }

    func testArchivedHalfHeardEpisodeLoadsAndFinishingIsReversible() async throws {
        let library = Library(at: root)
        let now = 1_800_000_000.0
        try await library.insertShow(Podcast(id: "a", title: "Garden"))
        try await library.insertEpisode(
            Episode(
                id: "b", showID: "a", title: "Chapter", published: now - 20 * .day, duration: 3600, position: 900,
                played: now - 5 * .day, archived: true))
        try await library.insertEpisode(
            Episode(
                id: "c", showID: "a", title: "Old", published: now - 200 * .day, duration: 3600, position: 900,
                played: now - 120 * .day, archived: true))
        let before = try await library.snapshot(now: now)
        XCTAssertEqual(Set(before.episodes.keys), ["b"])
        try await library.setCompleted("b", true)
        let finished = try await library.snapshot(now: now)
        XCTAssertTrue(finished.episodes.isEmpty)
        try await library.setCompleted("b", false)
        let restored = try await library.snapshot(now: now)
        XCTAssertEqual(restored.episodes["b"], before.episodes["b"])
    }

    func testOlderLibraryGainsCoverColors() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("Listening.sqlite3")
        do {
            let old = try Database(at: file)
            try old.prepareSchema()
            try old.execute("ALTER TABLE shows DROP COLUMN coverColor")
            try old.execute("ALTER TABLE episodes DROP COLUMN stated")
            try old.execute("INSERT INTO shows(id,title,color,subscribed) VALUES('a','Garden','#F44336',1)")
        }
        let library = Library(at: root)
        let before = try await library.snapshot()
        XCTAssertEqual(before.shows["a"]?.coverColor, "")
        try await library.setCoverColor("a", "#3366CC")
        let after = try await library.snapshot()
        XCTAssertEqual(after.shows["a"]?.coverColor, "#3366CC")
        XCTAssertEqual(after.shows["a"]?.color, "#F44336")
        // The length a feed gives outlasts the one the player measures.
        var item = Episode(id: "e", showID: "a", title: "A walk", published: 1, duration: 600, stated: 600)
        try await library.insertEpisode(item)
        item.duration = 690
        try await library.saveProgress(item)
        let kept = try await library.episode("e")
        XCTAssertEqual(kept?.stated, 600)
        XCTAssertEqual(kept?.duration, 690)
    }

    func testFeedLinkingNeedsSharedEpisodes() {
        let show = Podcast(id: "a", title: "Garden", author: "Kestrel")
        let items = ["One", "Two", "Three"].map {
            Episode(id: $0, showID: "a", title: $0, published: 1, duration: 60)
        }
        let feed = FeedDocument(show: show, episodes: items)
        XCTAssertTrue(Library.sameShow(feed, known: ["one", "two", "nine"], author: ""))
        XCTAssertFalse(Library.sameShow(feed, known: ["one", "eight", "nine"], author: "Kestrel"))
        XCTAssertTrue(Library.sameShow(feed, known: ["one"], author: ""))
        XCTAssertTrue(Library.sameShow(feed, known: [], author: "kestrel"))
        XCTAssertFalse(Library.sameShow(feed, known: [], author: ""))
    }

    func testTryingAnEpisodeDoesNotSubscribeOrQueueAndReversesCleanly() async throws {
        let lib = Library(at: root)
        let show = Podcast(id: "field", title: "Fieldwork", subscribed: false)
        let item = Episode(
            id: "owl", showID: show.id, title: "A call", published: 1_700_000_000, duration: 900, sample: true)
        let pick = Pick(id: "one", show: show, episode: item, why: "One short field recording")
        try await lib.decide(pick, tryIt: false)
        let skipped = try await lib.snapshot()
        XCTAssertTrue(skipped.episodes.isEmpty)
        XCTAssertTrue(skipped.dismissed.contains(pick.id))
        try await lib.decide(pick, tryIt: false, undo: true)
        try await lib.decide(pick, tryIt: true)
        let attempted = try await lib.snapshot()
        XCTAssertEqual(attempted.episodes.count, 1)
        XCTAssertEqual(Ranking.feed(attempted).flatMap(\.visible).map(\.id), ["owl"])
        XCTAssertTrue(attempted.subscriptions.isEmpty)
        XCTAssertEqual(attempted.episodes["owl"]?.position, 0)
        XCTAssertTrue(attempted.next.isEmpty)
        try await lib.decide(pick, tryIt: true, undo: true)
        let restored = try await lib.snapshot()
        XCTAssertTrue(restored.episodes.isEmpty)
        XCTAssertTrue(restored.dismissed.isEmpty)
        XCTAssertTrue(restored.shows.isEmpty)
    }

    func testATriedShowGoesOnTrialAndStays() async throws {
        let lib = Library(at: root)
        let now = Date.now.timeIntervalSince1970
        var show = Podcast(id: "field", title: "Fieldwork", subscribed: false, lastPublished: now - 3 * .day)
        let item = Episode(
            id: "owl", showID: show.id, title: "A call", published: now - 40 * .day, duration: 900, sample: true)
        try await lib.decide(Pick(id: "one", show: show, episode: item), tryIt: true)
        try await lib.insertShow(Podcast(id: "fav", title: "Old favorite", favorite: true))
        try await lib.insertEpisode(Episode(id: "new", showID: "fav", title: "Today", published: now, duration: 900))
        // A tried one leads the week, however old it is.
        let tried = Ranking.feed(try await lib.snapshot())
        XCTAssertEqual(tried.first?.id, .week)
        XCTAssertEqual(tried.first?.visible.map(\.id), ["owl", "new"])

        // It was heard to the end. The show joins the ones being tried, and its next one comes in.
        for (id, age) in [("fox", 5.0), ("bat", 20)] {
            try await lib.insertEpisode(
                Episode(
                    id: id, showID: show.id, title: id, published: now - age * .day, duration: 900, archived: true))
        }
        var heard = item
        heard.completed = true
        heard.position = 900
        heard.played = now
        try await lib.saveProgress(heard)
        show.subscribed = true
        show.trial = .asked
        show.added = now
        try await lib.configure(show)
        try await lib.offerNewest(of: show.id)
        try await lib.offerNewest(of: show.id)
        let trial = try await lib.snapshot()
        XCTAssertEqual(trial.unanswered.map(\.id), ["field"])
        XCTAssertEqual(trial.shows["field"]?.stats.listens, 1)
        XCTAssertEqual(trial.shows["field"]?.trying(at: now), true)
        XCTAssertEqual(trial.episodes.values.filter { $0.showID == "field" }.map(\.id), ["fox"])

        show.trial = .kept
        try await lib.configure(show)
        let kept = try await lib.snapshot()
        XCTAssertTrue(kept.unanswered.isEmpty)
        XCTAssertEqual(kept.shows["field"]?.trying(at: now), false)
        XCTAssertEqual(kept.shows["field"]?.asleep(at: now), false)
        XCTAssertEqual(Set(kept.subscriptions.map(\.id)), ["fav", "field"])
    }

    func testDiscoveryRespectsPastShowsAndPriorSkips() {
        let old = Podcast(id: "1", title: "A View!", feed: "https://example.org/old", subscribed: false)
        let shelf = Shelf(shows: [old.id: old], dismissed: ["skip"])
        let records = [
            DirectoryItem(
                id: "dupe", title: "A View", author: "Someone", url: "https://example.org/view", category: "arts",
                deep: false),
            DirectoryItem(
                id: "old", title: "Different", author: "Another", url: old.feed, category: "arts", deep: false),
            DirectoryItem(
                id: "skip", title: "Skipped", author: "Writer", url: "https://example.org/skip", category: "arts",
                deep: false),
            DirectoryItem(
                id: "new", title: "New", author: "Artist", url: "https://example.org/new", category: "arts", deep: false
            ),
        ]
        XCTAssertEqual(Discover.shortlist(records, shelf: shelf, day: 2).map(\.id), ["new"])
        // A remix leaves out what was on the last mix.
        XCTAssertTrue(Discover.shortlist(records, shelf: shelf, day: 2, remix: 1, besides: ["new"]).isEmpty)
    }

    func testRemixesComeInAnotherOrder() {
        let records = (1...60).map {
            DirectoryItem(
                id: String(1_000_003 * $0), title: "Show \($0)", author: "", url: "https://example.org/\($0)",
                category: ["arts", "science", "history", "comedy", "news"][$0 % 5], deep: false)
        }
        let first = Discover.shortlist(records, shelf: Shelf(), day: 20_000).prefix(5).map(\.id)
        XCTAssertEqual(first, Discover.shortlist(records, shelf: Shelf(), day: 20_000).prefix(5).map(\.id))
        XCTAssertEqual(Set(first).count, 5)
        let second = Discover.shortlist(records, shelf: Shelf(), day: 20_000, remix: 1, besides: Set(first)).prefix(5)
        XCTAssertTrue(Set(first).isDisjoint(with: second.map(\.id)))
    }

    func testEveryPickSaysWhy() {
        var loved = Podcast(id: "a", title: "Deep Water", category: "Science")
        loved.stats.finishes = 4
        loved.stats.recent = 9000
        loved.stats.starts = 4
        let other = Podcast(id: "b", title: "Small Rocks", category: "Science")
        let shelf = Shelf(shows: ["a": loved, "b": other], followed: ["Celia Lane"])
        func pick(_ id: String, _ title: String, _ category: String) -> Pick {
            Pick(
                id: id, show: Podcast(id: id, title: id),
                episode: Episode(id: id, showID: id, title: title, published: 1, duration: 1800), category: category)
        }
        let mix = Discover.explain(
            [
                pick("1", "Celia Lane walks home", "arts"), pick("2", "Tide", "science"), pick("3", "Silt", "science"),
                pick("4", "Jokes", "comedy"),
            ], shelf: shelf)
        XCTAssertEqual(
            mix.map(\.why),
            [
                "Because Celia Lane is on it", "Because you finished 4 of Deep Water lately",
                "Because you follow 2 science shows", "A wild card. You don’t follow any comedy shows",
            ])
    }

    func testATopicTheyJustFinishedIsTheReason() throws {
        let finished = [
            Finished(title: "The coldest day of the year", showID: "a"),
            Finished(title: "What an octopus knows", showID: "b"),
        ]
        // Some simulators come without the word lists.
        try XCTSkipIf(Discover.topics(in: "What an octopus knows")["octopus"] == nil, "Can’t tell nouns here")
        XCTAssertNil(Discover.topics(in: "The day of the story")["story"])
        let pick = Pick(
            id: "1", show: Podcast(id: "1", title: "Sea"),
            episode: Episode(
                id: "1", showID: "1", title: "The octopus who came to dinner", published: 1, duration: 1800),
            category: "science")
        XCTAssertEqual(
            Discover.explain([pick], shelf: Shelf(), finished: finished).first?.why,
            "More about octopus, after “What an octopus knows”")
    }

    func testRSSAndNotes() throws {
        let xml = """
            <rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" xmlns:podcast="https://podcastindex.org/namespace/1.0">
            <channel><title>Garden</title><itunes:author>Kestrel</itunes:author>
            <item><title>A walk</title><itunes:duration>1:02:03</itunes:duration>
            <podcast:person role="guest">Celia Lane</podcast:person>
            <pubDate>Tue, 05 Mar 2024 17:00:00 +0000</pubDate>
            <description><![CDATA[<p>A &amp; B</p><script>bad()</script><a href="https://example.org">Map</a>]]></description>
            <enclosure url="https://example.org/walk.mp3" type="audio/mpeg"/></item>
            <item><title>Blog post without audio</title></item></channel></rss>
            """
        let doc = try RSSParser().parse(Data(xml.utf8), feed: "https://example.org/feed", id: "one")
        XCTAssertEqual(doc.episodes.count, 1)
        let item = try XCTUnwrap(doc.episodes.first)
        XCTAssertEqual(item.guest, "Celia Lane")
        XCTAssertGreaterThan(item.published, 0)
        XCTAssertEqual(item.duration, 3723)
        XCTAssertEqual(item.stated, 3723)
        XCTAssertEqual(Notes.plain(item.notes), "A & B\nMap https://example.org")
        XCTAssertNil(URL.podcast("file:///etc/passwd"))
        XCTAssertNil(URL.podcast("https://name:password@example.org/feed"))
    }
}
