import Foundation

extension Library {
    struct KnownItem {
        var id: String
        var title: String
        var date: Double
        var guid: String
        var audio: String
    }

    func refresh(_ show: Podcast) async throws -> Int {
        let validators = try connection().fetch("SELECT etag,modified FROM shows WHERE id=?", [.text(show.id)]) {
            ($0.string(0), $0.string(1))
        }.first
        let document = try await PodcastNetwork.fetch(
            show.feed, id: show.id, etag: validators?.0 ?? "", modified: validators?.1 ?? "")
        if let document {
            return try merge(document, into: show.id)
        }
        try connection().execute(
            "UPDATE shows SET refreshed=? WHERE id=?", [.real(Date.now.timeIntervalSince1970), .text(show.id)])
        return 0
    }

    /// Resolve title changes and redirects without changing the identity of imported episodes.
    @discardableResult
    func merge(_ document: FeedDocument, into target: String, subscribe: Bool = false) throws -> Int {
        let db = try connection()
        return try db.transaction {
            var incoming = document.show
            let previous = try db.fetch("SELECT latest,feed FROM shows WHERE id=?", [.text(target)]) {
                ($0.double(0), $0.string(1))
            }.first
            if previous == nil {
                incoming.subscribed = subscribe
                try insertShow(incoming)
            }
            let values = try db.fetch(
                "SELECT id,title,published,guid,audio FROM episodes WHERE show=?", [.text(target)]
            ) {
                KnownItem(
                    id: $0.string(0), title: $0.string(1), date: $0.double(2), guid: $0.string(3), audio: $0.string(4))
            }
            var guids: [String: String] = [:]
            var audio: [String: String] = [:]
            var titles: [String: [KnownItem]] = [:]
            for item in values {
                if !item.guid.isEmpty { guids[item.guid] = item.id }
                if !item.audio.isEmpty { audio[item.audio] = item.id }
                titles[item.title.lowercased(), default: []].append(item)
            }
            let people = try db.fetch("SELECT name FROM followed") { $0.string(0) }
            var added = 0
            let last = previous?.0 ?? 0
            let now = Date.now.timeIntervalSince1970
            // A date in the future would keep everything after it out of the Feed.
            let latest = max(last, min(document.show.lastPublished, now))
            for (place, var item) in document.episodes.enumerated() {
                let title = item.title.lowercased()
                if item.guest.isEmpty {
                    item.guest = people.first { title.contains($0.lowercased()) } ?? ""
                }
                let byTitle = titles[title]?.first {
                    $0.date == 0 || item.published == 0 || abs($0.date - item.published) < 36 * 3600
                }?.id
                if let existing = guids[item.guid] ?? audio[item.audio] ?? byTitle {
                    try db.execute(
                        """
                        UPDATE episodes SET audio=?,
                          notes=CASE WHEN length(coalesce(notes,''))<length(?) THEN ? ELSE notes END,
                          guid=coalesce(nullif(?,''),guid), link=coalesce(nullif(?,''),link),
                          guest=coalesce(nullif(?,''),guest), duration=CASE WHEN duration=0 THEN ? ELSE duration END,
                          stated=CASE WHEN ?>0 THEN ? ELSE stated END,
                          archived=CASE WHEN coalesce(published,0)=0 AND played=0 AND ?>? THEN 0 ELSE archived END,
                          published=CASE WHEN coalesce(published,0)=0 THEN ? ELSE published END
                        WHERE id=?
                        """,
                        [
                            .text(item.audio), .text(item.notes), .text(item.notes), .text(item.guid),
                            .text(item.link), .text(item.guest), .real(item.duration),
                            .real(item.stated), .real(item.stated),
                            // It was filed as old while its date couldn’t be read.
                            .real(item.published), .real(now - 14 * .day), .real(item.published), .text(existing),
                        ])
                    continue
                }
                item.showID = target
                // No dates anywhere in this feed. It’s as old as the day it turned up.
                if item.published == 0 { item.published = last > 0 ? now : now - Double(place) * .day }
                // A feed can contain years of back catalog. Don't flood the Feed on first sync.
                item.archived = (last > 0 && item.published < last - .day) || (last == 0 && added >= 20)
                if last > 0 && item.published == latest && latest - last >= 365 * .day {
                    item.breakYears = Int((latest - last) / (365 * .day))
                }
                try insertEpisode(item)
                if !item.archived { added += 1 }
                if !item.guid.isEmpty { guids[item.guid] = item.id }
                if !item.audio.isEmpty { audio[item.audio] = item.id }
            }
            try db.execute(
                """
                UPDATE shows SET feed=?, artwork=coalesce(nullif(?,''),artwork),
                 latest=?, refreshed=?, etag=?, modified=?, subscribed=CASE WHEN ? THEN 1 ELSE subscribed END WHERE id=?
                """,
                [
                    .text(incoming.feed), .text(incoming.artwork), .real(latest), .real(Date.now.timeIntervalSince1970),
                    .text(document.etag), .text(document.modified), .flag(subscribe), .text(target),
                ])
            return added
        }
    }

    /// Find the RSS feed for an imported show. The name must match, and the feed has to carry
    /// episodes already in the library, so a copycat or a namesake is never linked.
    func linkFeed(_ show: Podcast) async throws -> Bool {
        let name = Notes.plain(show.title)
        let wanted = Discover.normalized(name)
        let results = try await PodcastNetwork.search(name)
        let known = Set(
            try connection().fetch(
                "SELECT title FROM episodes WHERE show=? ORDER BY published DESC LIMIT 400", [.text(show.id)]
            ) { Discover.normalized(Notes.plain($0.string(0))) })
        let matches = results.filter { Discover.normalized($0.collectionName) == wanted }
        for candidate in matches.prefix(3) {
            guard let feed = candidate.feedUrl, let document = try? await PodcastNetwork.fetch(feed, id: show.id)
            else { continue }
            guard Self.sameShow(document, known: known, author: show.author) else { continue }
            try merge(document, into: show.id)
            return true
        }
        return false
    }

    static func sameShow(_ document: FeedDocument, known: Set<String>, author: String) -> Bool {
        if known.isEmpty {
            return !author.isEmpty && Discover.normalized(document.show.author) == Discover.normalized(author)
        }
        let titles = Set(document.episodes.map { Discover.normalized(Notes.plain($0.title)) })
        return titles.intersection(known).count >= min(2, known.count)
    }

    func insertShow(_ show: Podcast) throws {
        try connection().execute(
            """
            INSERT OR IGNORE INTO shows (id,title,author,category,color,background,feed,artwork,
              subscribed,added,favorite,deep,speed,intro,latest) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            """,
            [
                .text(show.id), .text(show.title), .text(show.author), .text(show.category),
                .text(show.color), .text(show.background), .text(show.feed), .text(show.artwork),
                .flag(show.subscribed), .real(show.added), .flag(show.favorite), .flag(show.deep),
                .real(show.speed), .int(show.intro), .real(show.lastPublished),
            ])
    }

    func insertEpisode(_ item: Episode) throws {
        try connection().execute(
            """
            INSERT OR IGNORE INTO episodes (\(Self.episodeColumns)) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            """,
            [
                .text(item.id), .text(item.showID), .text(item.title), .real(item.published), .real(item.duration),
                .real(item.position), .real(item.played), .flag(item.completed), .flag(item.archived),
                .flag(item.removed),
                .flag(item.sample), .text(item.audio), .text(item.notes), .text(item.link),
                item.guest.isEmpty ? .null : .text(item.guest),
                .text(item.guid), .int(item.breakYears), .real(item.stated),
            ])
    }

    func subscribe(_ feed: String, linking target: String? = nil) async throws -> String {
        guard var document = try await PodcastNetwork.fetch(feed) else { throw LibraryError.invalidFeed }
        let db = try connection()
        let match = try db.fetch(
            """
            SELECT id FROM shows WHERE feed=? OR (lower(title)=lower(?) AND lower(author)=lower(?) AND ?!='')
            ORDER BY subscribed DESC LIMIT 1
            """,
            [
                .text(document.show.feed), .text(document.show.title),
                .text(document.show.author), .text(document.show.author),
            ]
        ) { $0.string(0) }.first
        let id = target ?? match ?? document.show.id
        let colors = ["#DC8666", "#7894EA", "#D68095", "#70B99C", "#DBB568", "#9E8AE0"]
        let shade = document.show.title.utf8.reduce(0) { ($0 + Int($1)) % colors.count }
        document.show.color = colors[shade]
        let defaultSpeed = UserDefaults.standard.double(forKey: "newShowSpeed")
        if (0.5...3.0).contains(defaultSpeed) { document.show.speed = defaultSpeed }
        if target == nil && match != nil {
            let subscribed = try db.count("SELECT subscribed FROM shows WHERE id=?", [.text(id)])
            if subscribed == 0 {
                try db.execute(
                    "UPDATE shows SET added=? WHERE id=?", [.real(Date.now.timeIntervalSince1970), .text(id)])
            }
        }
        try merge(document, into: id, subscribe: true)
        return id
    }
}
