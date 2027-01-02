import XCTest

@testable import Sette

final class RankingTests: XCTestCase {
    let now = 1_800_000_000.0

    func show(_ id: String, score: Double = 1, favorite: Bool = false) -> Podcast {
        var result = Podcast(id: id, title: id, added: now - 200 * .day, favorite: favorite)
        result.stats = ListeningStats(
            lastPlayed: now - 4 * .day, lifetime: score * 3600, recent: score * 3600, starts: 4, finishes: 4, listens: 4
        )
        return result
    }

    func episode(_ id: String, show: String = "a", age: Double = 0, title: String? = nil) -> Episode {
        Episode(id: id, showID: show, title: title ?? id, published: now - age, duration: 3600)
    }

    func makeShelf(_ episodes: [Episode], shows: [Podcast], next: [String] = []) -> Shelf {
        Shelf(
            shows: Dictionary(uniqueKeysWithValues: shows.map { ($0.id, $0) }),
            episodes: Dictionary(uniqueKeysWithValues: episodes.map { ($0.id, $0) }), next: next)
    }

    func testExactDatesAndNoDuplication() {
        var resume = episode("resume")
        resume.position = 900
        resume.played = now
        var queued = episode("q")
        queued.position = 900
        var done = episode("done")
        done.completed = true
        var hidden = episode("hidden")
        hidden.removed = true
        var archived = episode("archived")
        archived.archived = true
        let shelf = makeShelf(
            [
                done, hidden, archived, resume, queued, episode("a", age: 7 * .day - 1),
                episode("b", age: 7 * .day), episode("c", age: 30 * .day - 1),
                episode("d", age: 30 * .day),
            ], shows: [show("a")], next: ["q"])
        let result = Ranking.feed(shelf, now: now)
        XCTAssertEqual(result.map(\.id), [.next, .resume, .week, .month, .older])
        XCTAssertEqual(result.map { $0.visible.map(\.id) }, [["q"], ["resume"], ["a"], ["b", "c"], ["d"]])
    }

    func testArchivedEpisodesResumeOnlyWhenPlayedRecently() {
        var recent = episode("recent", age: 40 * .day)
        recent.archived = true
        recent.position = 900
        recent.played = now - 89 * .day
        let stale = Episode(
            id: "stale", showID: "a", title: "stale", published: recent.published, duration: 3600, position: 900,
            played: now - 90 * .day, archived: true)
        let untouched = Episode(
            id: "untouched", showID: "a", title: "untouched", published: now, duration: 3600, archived: true)
        let shelf = makeShelf([recent, stale, untouched], shows: [show("a")])
        let result = Ranking.feed(shelf, now: now)
        XCTAssertEqual(result.map(\.id), [.resume])
        XCTAssertEqual(result.first?.visible.map(\.id), ["recent"])
        XCTAssertTrue(ListeningFilter().results(shelf, now: now).isEmpty)
    }

    func testStoppingInTheCreditsDoesNotComeBackAsNew() {
        var credits = episode("credits")
        credits.position = 3500
        credits.played = now
        var short = episode("short")
        short.duration = 200
        short.position = 20
        short.played = now
        let shelf = makeShelf([credits, short], shows: [show("a")])
        XCTAssertEqual(Ranking.feed(shelf, now: now).flatMap(\.visible).map(\.id), ["short"])
        XCTAssertEqual(ListeningFilter().results(shelf, now: now).map(\.id), ["short"])
    }

    func testOrderingAndTwoPerShow() {
        let shelf = makeShelf(
            [
                episode("a1", age: 1), episode("a2", age: 2), episode("a3", age: 3), episode("a4", age: 4),
                episode("b1", show: "b"), episode("b2", show: "b", title: "Encore: First Light"),
                episode("c", show: "c"),
            ], shows: [show("a", score: 10), show("b", score: 4, favorite: true), show("c", score: 5)])
        let rows = Ranking.feed(shelf, now: now).first?.visible ?? []
        XCTAssertEqual(rows.map(\.id), ["b1", "a1", "a2", "c", "b2"])
        XCTAssertEqual(rows.first(where: { $0.id == "a2" })?.more, 2)
        XCTAssertEqual(rows.last?.episode.displayTitle, "First Light")
        XCTAssertEqual(rows.last?.episode.title, "Encore: First Light")
        var manual = shelf
        manual.shows["c"]?.rank = 0
        XCTAssertEqual(Ranking.feed(manual, now: now).first?.visible.map(\.id), ["b1", "c", "a1", "a2", "b2"])
    }

    func testSleepingAndComeback() {
        var asleep = show("a")
        asleep.stats.lastPlayed = now - 180 * .day
        XCTAssertTrue(asleep.asleep(at: now))
        var returned = episode("new")
        returned.breakYears = 2
        let quiet = episode("quiet")
        var shelf = makeShelf([quiet, returned], shows: [asleep])
        XCTAssertEqual(Ranking.feed(shelf, now: now).first?.visible.map(\.id), ["new"])
        XCTAssertEqual(Ranking.feed(shelf, now: now).first?.folded.map(\.id), ["quiet"])
        shelf.shows["a"]?.stats.lastPlayed = now
        XCTAssertEqual(Ranking.feed(shelf, now: now).first?.visible.count, 2)
        let new = Podcast(id: "trying", title: "New", added: now - 5)
        XCTAssertTrue(new.trying(at: now))
        XCTAssertFalse(new.asleep(at: now))
    }

    func testStatsAndTrends() {
        var stats = ListeningStats()
        stats.record(duration: 3600, position: 0, completed: true, date: now, now: now)
        stats.record(duration: 6000, position: 1900, completed: false, date: now, now: now)
        stats.record(duration: 2000, position: 1600, completed: false, date: now - 60 * .day, now: now)
        stats.record(duration: 3600, position: 50, completed: false, date: now, now: now)
        XCTAssertEqual(stats.listens, 2)
        XCTAssertEqual(stats.starts, 3)
        XCTAssertEqual(stats.finishes, 1)
        XCTAssertEqual(stats.lifetime, 7150)
        XCTAssertEqual(stats.score, 7150 / 3600 / 3, accuracy: 0.0001)
        XCTAssertEqual(stats.trend, "arrow.up.right")
    }

    func testThresholdAfterSpeedChangeAndQueuePrecedence() {
        let e = (0...6).map { i in
            Episode(
                id: String(i), showID: "a", title: "Chapter", published: now, duration: 1500,
                position: i > 3 ? 1320 : 800, played: now - Double(i))
        }
        var shelf = makeShelf(e, shows: [show("a")])
        XCTAssertEqual(Ranking.feed(shelf, now: now).first?.folded.count, 3)
        shelf.shows["a"]?.speed = 1.1
        XCTAssertEqual(Ranking.feed(shelf, now: now).first?.folded.count, 0)
        shelf.next = ["6"]
        XCTAssertEqual(Ranking.feed(shelf, now: now).first?.visible.map(\.id), ["6"])
    }

    func testPillsAndReruns() {
        for length in [5, 29, 30, 31, 60, 127] {
            let values = Episode.pills(for: Double(length * 60))
            XCTAssertEqual(values.count, (length + 29) / 30)
            XCTAssertTrue(values.allSatisfy { $0 > 0 && $0 <= 1 })
        }
        XCTAssertEqual(episode("a", title: "From the Vault: The Basin").displayTitle, "The Basin")
        XCTAssertEqual(episode("a", title: "The Basin [Re-Run]").displayTitle, "The Basin")
        XCTAssertFalse(episode("a", title: "Best of luck").isRerun)
    }

    func testFilterPhrasesAndDistinctShows() {
        XCTAssertEqual(ListeningFilter("thirty minutes, light"), ListeningFilter(minutes: 30, mood: .easy))
        XCTAssertEqual(ListeningFilter("an hour, something serious"), ListeningFilter(minutes: 60, mood: .deep))
        XCTAssertEqual(ListeningFilter("1 hour"), ListeningFilter(minutes: 60))
        XCTAssertEqual(ListeningFilter("1h30"), ListeningFilter(minutes: 90))
        XCTAssertEqual(ListeningFilter("1 hour 30 minutes"), ListeningFilter(minutes: 90))
        XCTAssertEqual(ListeningFilter(""), ListeningFilter())
        XCTAssertEqual(ListeningFilter("huh?"), ListeningFilter())
        var a = episode("a")
        a.position = 1800
        var b = episode("b", show: "b")
        b.position = 1500
        var c = episode("c", show: "c")
        c.position = 1499
        let alsoA = Episode(id: "a2", showID: "a", title: "A", published: now, duration: 1810)
        let shelf = makeShelf([a, b, c, alsoA], shows: [show("a"), show("b"), show("c")])
        XCTAssertEqual(ListeningFilter("30 minutes").results(shelf, now: now).map(\.id), ["a", "b"])
        // Only what’s on the phone.
        let plane = ListeningFilter("30 minutes, for the plane")
        XCTAssertEqual(plane.minutes, 30)
        XCTAssertEqual(plane.results(shelf, now: now, isHere: { $0.id == "b" }).map(\.id), ["b"])
    }

    func testSwipeDirectionYieldsVerticalAndAmbiguousDrags() {
        XCTAssertFalse(SwipeDirection.horizontal(.zero))
        for sign: CGFloat in [-1, 1] {
            XCTAssertFalse(SwipeDirection.horizontal(CGPoint(x: 0, y: sign * 40)))
            XCTAssertFalse(SwipeDirection.horizontal(CGPoint(x: sign * 13, y: -24)))
            XCTAssertFalse(SwipeDirection.horizontal(CGPoint(x: 14, y: sign * 10)))
            XCTAssertTrue(SwipeDirection.horizontal(CGPoint(x: sign * 15, y: 10)))
            XCTAssertTrue(SwipeDirection.horizontal(CGPoint(x: sign * 40, y: 0)))
        }
    }

    /// A swipe to the right brings up the keys, and all the way does the first one. To the left is for letting go.
    func testWhereASwipeEndsUp() {
        func place(_ x: CGFloat, _ speed: CGFloat = 0, from: CGFloat = 0, keys: Int = 3) -> SwipeStop {
            .place(x, speed: speed, from: from, keys: keys, width: 378)
        }
        let room = 3 * SwipeStop.key
        XCTAssertEqual(place(40), .shut)
        XCTAssertEqual(place(100), .open)
        XCTAssertEqual(place(room), .open)
        XCTAssertEqual(place(340), .all)
        XCTAssertEqual(place(-120), .shut)
        XCTAssertEqual(place(-140), .away)
        // A flick does it sooner, and the other way it shuts.
        XCTAssertEqual(place(30, 900), .open)
        XCTAssertEqual(place(150, -900), .shut)
        // An open row only shuts. It takes a second swipe to let go of the episode.
        XCTAssertEqual(place(room, from: room), .open)
        XCTAssertEqual(place(room - 90, from: room), .shut)
        XCTAssertEqual(place(0, from: room), .shut)
        XCTAssertEqual(place(100, keys: 2), .open)
    }

    /// However many wait behind the small player, they all fit, and the next one is on the left.
    func testTheStackBehindThePlayerFits() {
        for count in 1...20 {
            let places = (0..<count).map { NextStack.spot($0, of: count, across: 402).x }
            XCTAssertEqual(places[0], 15 + NextStack.width / 2)
            XCTAssertLessThanOrEqual(places.max()!, 402 - 15 - NextStack.width / 2 + 0.01)
            for (a, b) in zip(places.prefix(NextStack.most), places.prefix(NextStack.most).dropFirst()) {
                XCTAssertGreaterThan(b - a, 30)
            }
        }
    }

    func testWheelDetentsAndLimits() {
        XCTAssertEqual(SpeedWheel.rate(from: 1, displacement: 14), 1.1)
        XCTAssertEqual(SpeedWheel.rate(from: 1, displacement: -14), 0.9)
        XCTAssertEqual(SpeedWheel.rate(from: 1, displacement: -150), 0.5)
        XCTAssertEqual(SpeedWheel.rate(from: 1, displacement: 420), 3)
    }
}
