import Foundation

actor Library {
    let folder: URL
    private var storage: Database?

    init(at folder: URL = URL.applicationSupportDirectory.appendingPathComponent("Sette", isDirectory: true)) {
        self.folder = folder
    }

    nonisolated var file: URL { folder.appendingPathComponent("Listening.sqlite3") }

    func close() { storage = nil }

    func connection() throws -> Database {
        if let storage { return storage }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let db = try Database(at: file)
        try db.prepareSchema()
        storage = db
        return db
    }

    func counts() throws -> ImportCounts {
        let db = try connection()
        return try ImportCounts(
            subscriptions: db.count("SELECT count(*) FROM shows WHERE subscribed=1"),
            episodes: db.count("SELECT count(*) FROM episodes"),
            queue: db.count("SELECT count(*) FROM queue WHERE legacy=1"))
    }

    private static let showColumns = """
        id, title, author, category, color, background, feed, artwork, subscribed, added,
        favorite, deep, rank, speed, intro, latest, coverColor, trial, refreshed
        """
    static let episodeColumns = """
        id, show, title, published, duration, position, played, completed, archived, removed, sample,
        audio, notes, link, guest, guid, breakYears, stated
        """

    private static func readShow(_ row: Database.Row) -> Podcast {
        Podcast(
            id: row.string(0), title: row.string(1), author: row.string(2), category: row.string(3),
            color: row.string(4), background: row.string(5), coverColor: row.string(16), feed: row.string(6), artwork: row.string(7),
            subscribed: row.bool(8), added: row.double(9), favorite: row.bool(10), deep: row.bool(11),
            rank: row.isNull(12) ? nil : row.int(12), speed: row.double(13), intro: row.int(14),
            lastPublished: row.double(15), trial: Trial(rawValue: row.int(17)) ?? .none,
            refreshed: row.double(18))
    }

    static func readEpisode(_ row: Database.Row) -> Episode {
        Episode(
            id: row.string(0), showID: row.string(1), title: row.string(2),
            published: row.double(3), duration: row.double(4), position: row.double(5),
            played: row.double(6), completed: row.bool(7), archived: row.bool(8), removed: row.bool(9),
            sample: row.bool(10), audio: row.string(11), notes: row.string(12), link: row.string(13),
            guest: row.string(14), guid: row.string(15), breakYears: row.int(16), stated: row.double(17))
    }

    func snapshot(now: Double = Date.now.timeIntervalSince1970) throws -> Shelf {
        let db = try connection()
        var shelf = Shelf()
        try db.rows("SELECT \(Self.showColumns) FROM shows") { row in
            let show = Self.readShow(row)
            shelf.shows[show.id] = show
        }
        try db.rows(
            """
            SELECT show,played,duration,position,completed FROM episodes
            WHERE played>0 OR position>0 OR completed=1
            """
        ) { row in
            shelf.shows[row.string(0)]?.stats.record(
                duration: row.double(2), position: row.double(3),
                completed: row.bool(4), date: row.double(1), now: now)
        }
        try db.rows("SELECT episode,legacy FROM queue ORDER BY ordinal") { row in
            if row.bool(1) { shelf.previousQueue.append(row.string(0)) } else { shelf.next.append(row.string(0)) }
        }
        // The shelf holds only relevant episodes. Archive pages are fetched as the listener scrolls.
        try db.rows(
            """
            SELECT \(Self.episodeColumns) FROM episodes
            WHERE (archived=0 AND completed=0 AND removed=0 AND
              (show IN (SELECT id FROM shows WHERE subscribed=1) OR sample=1 OR guest IN (SELECT name FROM followed)))
              OR (archived=1 AND completed=0 AND removed=0 AND position>0 AND played>?
                AND show IN (SELECT id FROM shows WHERE subscribed=1))
              OR id IN (SELECT episode FROM queue)
            """, [.real(now - 90 * .day)]
        ) { row in
            let episode = Self.readEpisode(row)
            shelf.episodes[episode.id] = episode
        }
        shelf.total = try db.count("SELECT count(*) FROM episodes")
        shelf.followed = Set(try db.fetch("SELECT name FROM followed") { $0.string(0) })
        shelf.dismissed = Set(try db.fetch("SELECT id FROM dismissed") { $0.string(0) })
        return shelf
    }

    /// What was playing last, if it still has a way to go.
    func lastTape() throws -> (Episode, Podcast)? {
        let db = try connection()
        let recent = try db.fetch(
            """
            SELECT \(Self.episodeColumns) FROM episodes
            WHERE played>0 AND completed=0 AND removed=0 AND position>0 ORDER BY played DESC LIMIT 5
            """, [], Self.readEpisode)
        for episode in recent {
            guard
                let show = try db.fetch(
                    "SELECT \(Self.showColumns) FROM shows WHERE id=?", [.text(episode.showID)], Self.readShow
                ).first, !episode.nearlyFinished(speed: show.speed)
            else { continue }
            return (episode, show)
        }
        return nil
    }

    func episode(_ id: String) throws -> Episode? {
        try connection().fetch("SELECT \(Self.episodeColumns) FROM episodes WHERE id=?", [.text(id)], Self.readEpisode)
            .first
    }

    func episodes(show: String, removed: Bool = false, search: String = "", limit: Int = 60) throws -> [Episode] {
        let filter = search.isEmpty ? "" : " AND instr(lower(title),lower(?)) > 0"
        var values: [Bind] = [.text(show), .flag(removed)]
        if !search.isEmpty { values.append(.text(search)) }
        values.append(.int(limit))
        return try connection().fetch(
            """
            SELECT \(Self.episodeColumns) FROM episodes WHERE show=? AND removed=?\(filter)
            ORDER BY published DESC, id LIMIT ?
            """, values, Self.readEpisode)
    }

    func removedCount(show: String) throws -> Int {
        try connection().count("SELECT count(*) FROM episodes WHERE show=? AND removed=1", [.text(show)])
    }

    func appearances(_ name: String) throws -> [Episode] {
        try connection().fetch(
            """
            SELECT \(Self.episodeColumns) FROM episodes WHERE removed=0
              AND (guest=? OR instr(lower(title),lower(?))>0) ORDER BY published DESC LIMIT 250
            """, [.text(name), .text(name)], Self.readEpisode)
    }

    func setFollow(_ name: String, _ isFollowed: Bool) throws {
        let db = try connection()
        try db.transaction {
            try db.execute(
                isFollowed ? "INSERT OR IGNORE INTO followed(name) VALUES(?)" : "DELETE FROM followed WHERE name=?",
                [.text(name)])
            if isFollowed {
                try db.execute(
                    """
                    UPDATE episodes SET guest=? WHERE coalesce(guest,'')='' AND instr(lower(title),lower(?))>0
                    """, [.text(name), .text(name)])
            }
        }
    }

    /// Index only titles that will be visible. An empty string is a cached negative result.
    func indexPeople(_ items: [FeedEntry]) throws -> Bool {
        let db = try connection()
        var changed = false
        for item in items where item.episode.guest.isEmpty {
            if Task.isCancelled { break }
            let id = item.episode.id
            guard try db.count("SELECT guest IS NULL FROM episodes WHERE id=?", [.text(id)]) == 1 else { continue }
            let guest = People.candidate(in: item.episode.displayTitle, excluding: item.show.author)
            try db.execute("UPDATE episodes SET guest=? WHERE id=? AND guest IS NULL", [.text(guest), .text(id)])
            if !guest.isEmpty { changed = true }
        }
        return changed
    }

    func saveProgress(_ episode: Episode) throws {
        try connection().execute(
            """
            UPDATE episodes SET position=?, duration=?, played=?, completed=?, archived=0 WHERE id=?
            """,
            [
                .real(episode.position), .real(episode.duration), .real(episode.played), .flag(episode.completed),
                .text(episode.id),
            ])
    }

    func setCoverColor(_ id: String, _ hex: String) throws {
        try connection().execute("UPDATE shows SET coverColor=? WHERE id=?", [.text(hex), .text(id)])
    }

    /// Leaves the position and play date alone, so undoing it restores the episode exactly.
    func setCompleted(_ id: String, _ value: Bool) throws {
        try connection().execute("UPDATE episodes SET completed=? WHERE id=?", [.flag(value), .text(id)])
    }

    func configure(_ show: Podcast) throws {
        try connection().execute(
            """
            UPDATE shows SET subscribed=?, favorite=?, deep=?, speed=?, intro=?, added=?, trial=? WHERE id=?
            """,
            [
                .flag(show.subscribed), .flag(show.favorite), .flag(show.deep), .real(show.speed), .int(show.intro),
                .real(show.added), .int(show.trial.rawValue), .text(show.id),
            ])
    }

    /// A show on trial gets its newest unheard episode into the Feed, so there’s a second tape to try.
    func offerNewest(of show: String) throws {
        let db = try connection()
        let waiting = try db.count(
            "SELECT count(*) FROM episodes WHERE show=? AND archived=0 AND completed=0 AND removed=0", [.text(show)])
        guard waiting == 0 else { return }
        try db.execute(
            """
            UPDATE episodes SET archived=0 WHERE id=(
              SELECT id FROM episodes WHERE show=? AND completed=0 AND removed=0 AND played=0
                AND (duration=0 OR duration>=300) ORDER BY published DESC, id LIMIT 1)
            """, [.text(show)])
    }

    func setAllSpeeds(_ value: Double) throws {
        try connection().execute("UPDATE shows SET speed=?", [.real(value)])
    }

    func reorder(_ ids: [String]) throws {
        let db = try connection()
        try db.transaction {
            try db.execute("UPDATE shows SET rank=NULL")
            for (order, id) in ids.enumerated() {
                try db.execute("UPDATE shows SET rank=? WHERE id=?", [.int(order), .text(id)])
            }
        }
    }

    func changeQueue(_ next: [String], legacy: [String], removed: (String, Bool)? = nil) throws {
        let db = try connection()
        try db.transaction {
            if let (id, value) = removed {
                try db.execute("UPDATE episodes SET removed=? WHERE id=?", [.flag(value), .text(id)])
            }
            try db.execute("DELETE FROM queue")
            for (i, id) in next.enumerated() {
                try db.execute("INSERT INTO queue VALUES(?,?,0)", [.text(id), .int(i)])
            }
            for (i, id) in legacy.enumerated() {
                try db.execute("INSERT INTO queue VALUES(?,?,1)", [.text(id), .int(i)])
            }
        }
    }
}
