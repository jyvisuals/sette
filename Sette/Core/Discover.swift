import Foundation
import NaturalLanguage

struct Pick: Identifiable, Codable, Sendable {
    let id: String
    let show: Podcast
    let episode: Episode
    var category = ""
    /// Why it’s on the tape, as the person who made it would put it.
    var why = ""
}

/// An episode the listener got to the end of.
struct Finished: Sendable {
    var title: String
    var showID: String
}

struct DirectoryItem: Decodable, Sendable {
    let id: String
    let title: String
    let author: String
    let url: String
    let category: String
    let deep: Bool
}

enum Discover {
    static func normalized(_ title: String) -> String {
        title.lowercased().replacingOccurrences(of: "&", with: "and").filter { $0.isLetter || $0.isNumber }
    }

    /// Candidate metadata is public. Match history, reasons and exclusions entirely on device.
    /// A remix is another order of the same day, `besides` the shows that were on earlier ones.
    static func shortlist(
        _ catalog: [DirectoryItem], shelf: Shelf, day: Int, remix: Int = 0, besides: Set<String> = []
    ) -> [DirectoryItem] {
        let prior = Set(shelf.shows.values.map { normalized($0.title) })
        let feeds = Set(shelf.shows.values.map(\.feed))
        let eligible = catalog.filter {
            !prior.contains(normalized($0.title)) && !feeds.contains($0.url) && !shelf.dismissed.contains($0.id)
                && !besides.contains($0.id)
        }
        let subscriptions = shelf.subscriptions
        let turn = (day &+ remix &* 131) &* 37 &+ 1
        let randomOrder = eligible.sorted { a, b in
            // Reproducible for a day, even when the process restarts.
            let left = ((Int(a.id) ?? 0) &* turn) % 997
            let right = ((Int(b.id) ?? 0) &* turn) % 997
            return left == right ? a.id < b.id : left < right
        }
        let affinity = { (candidate: DirectoryItem) -> Double in
            subscriptions.filter {
                $0.category.lowercased().contains(candidate.category) && $0.stats.finishes > 0
            }.reduce(0.0) { $0 + $1.stats.score }
        }
        let scores = Dictionary(uniqueKeysWithValues: randomOrder.map { ($0.id, affinity($0)) })
        let ordered = randomOrder.sorted { scores[$0.id, default: 0] > scores[$1.id, default: 0] }
        var selected: [DirectoryItem] = []
        var genres = Set<String>()
        for entry in ordered where genres.insert(entry.category).inserted {
            selected.append(entry)
            if selected.count == 4 { break }
        }
        if let surprise = randomOrder.first(where: { !genres.contains($0.category) }) { selected.append(surprise) }
        let chosen = Set(selected.map(\.id))
        return selected + randomOrder.filter { !chosen.contains($0.id) }
    }

    static func suggestions(
        for shelf: Shelf, finished: [Finished] = [], remix: Int = 0, besides: Set<String> = [],
        now: Double = Date.now.timeIntervalSince1970
    ) async -> [Pick] {
        guard let url = Bundle.main.url(forResource: "Directory", withExtension: "json"),
            let data = try? Data(contentsOf: url),
            let directory = try? JSONDecoder().decode([DirectoryItem].self, from: data)
        else { return [] }
        let order = shortlist(directory, shelf: shelf, day: Int(now / .day), remix: remix, besides: besides)
        let candidates = Array(order.prefix(20))
        var result: [Pick] = []
        for start in stride(from: 0, to: candidates.count, by: 5) {
            guard !Task.isCancelled else { return [] }
            let end = min(candidates.count, start + 5)
            let batch = await withTaskGroup(of: (Int, Pick?).self, returning: [Pick].self) { group in
                for index in start..<end {
                    group.addTask {
                        let pick = await recommendation(candidates[index], shelf: shelf, now: now)
                        return (index, pick)
                    }
                }
                var options: [(Int, Pick)] = []
                for await (number, value) in group {
                    if let value { options.append((number, value)) }
                }
                return options.sorted { $0.0 < $1.0 }.map(\.1)
            }
            result += batch
            if result.count >= 5 { break }
        }
        return explain(Array(result.prefix(5)), shelf: shelf, finished: finished)
    }

    /// A reason for each pick, and always a true one. No show is the reason twice in a mix.
    static func explain(_ picks: [Pick], shelf: Shelf, finished: [Finished] = []) -> [Pick] {
        let follows = shelf.subscriptions
        let heard = finished.map { (title: Notes.plain($0.title), topics: topics(in: $0.title)) }
        var used: Set<String> = []
        return picks.map { pick in
            var pick = pick
            let category = pick.category.lowercased()
            let alike = category.isEmpty ? [] : follows.filter { $0.category.lowercased().contains(category) }
            let words = topics(in: pick.episode.title)
            if let person = shelf.followed.sorted().first(where: { isOn(pick.episode, $0) }) {
                pick.why = "Because \(person) is on it"
            } else if let match = heard.first(where: {
                !used.contains($0.title) && !$0.topics.keys.filter({ words[$0] != nil }).isEmpty
            }), let topic = match.topics.keys.filter({ words[$0] != nil }).max(by: { $0.count < $1.count }) {
                used.insert(match.title)
                pick.why = "More about \(words[topic] ?? topic), after “\(clipped(match.title))”"
            } else if let show = alike.first(where: { $0.stats.finishes > 0 && !used.contains($0.id) }) {
                used.insert(show.id)
                let n = show.stats.finishes
                pick.why = "Because you finished \(n == 1 ? "one" : "\(n)") of \(show.title) lately"
            } else if let show = alike.first(where: { !used.contains($0.id) }) {
                used.insert(show.id)
                let kind = kinds[category] ?? category
                pick.why =
                    alike.count == 1
                    ? "Because you follow \(show.title)" : "Because you follow \(alike.count) \(kind) shows"
            } else {
                pick.why = "A wild card. You don’t follow any \(kinds[category] ?? category) shows"
            }
            return pick
        }
    }

    private static let kinds = [
        "arts": "arts", "society": "culture", "science": "science", "history": "history", "technology": "tech",
        "comedy": "comedy", "business": "business", "news": "news", "tv": "film and TV", "health": "health",
    ]

    private static func isOn(_ episode: Episode, _ person: String) -> Bool {
        episode.guest.caseInsensitiveCompare(person) == .orderedSame
            || episode.title.range(of: person, options: .caseInsensitive) != nil
    }

    private static func clipped(_ title: String) -> String {
        guard title.count > 44 else { return title }
        let start = title.prefix(40)
        return (start.lastIndex(of: " ").map { start[..<$0] } ?? start) + "…"
    }

    /// Nouns in a title, by their root, with how they were written. A word that could be in any title says nothing.
    static func topics(in title: String) -> [String: String] {
        let text = Notes.plain(title)
        let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma])
        tagger.string = text
        var found: [String: String] = [:]
        tagger.enumerateTags(
            in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass,
            options: [.omitWhitespace, .omitPunctuation]
        ) { tag, range in
            guard tag == .noun else { return true }
            let word = String(text[range])
            let root = (tagger.tag(at: range.lowerBound, unit: .word, scheme: .lemma).0?.rawValue ?? word).lowercased()
            if root.count > 3, !vague.contains(root), !vague.contains(word.lowercased()),
                root.allSatisfy({ $0.isLetter || $0 == "-" })
            {
                found[root] = word.lowercased()
            }
            return true
        }
        return found
    }

    private static let vague = Set(
        """
        america american answer art back beginning best book case chapter city conversation country day edition end \
        episode everyone everything fact fall friend future game great guide guy hate history home hour house idea \
        interview kind lesson life list live look love mailbag man mean moment money month moments morning music name \
        news night nobody number part people person place point power president problem question reason return rise \
        rule school science season secret series show side someone something special start state story stuff thing \
        time today tonight trouble truth update version volume wait week weekend woman word work world year york
        """.split(separator: " ").map(String.init))

    private static func recommendation(_ candidate: DirectoryItem, shelf: Shelf, now: Double) async -> Pick? {
        guard let feed = try? await PodcastNetwork.fetch(candidate.url, id: "directory-" + candidate.id),
            normalized(feed.show.title) == normalized(candidate.title),
            !shelf.shows.values.contains(where: {
                normalized($0.title) == normalized(feed.show.title) || $0.feed == candidate.url
            })
        else { return nil }
        let banned = [
            "trailer", "preview", "introducing:", "presenting:", "from our friends", "feed drop", "bonus teaser",
            "sampler",
        ]
        guard
            var item = feed.episodes.first(where: {
                $0.published > now - 90 * .day && $0.published <= now + 3600 && !$0.isRerun
                    && (300...14_400).contains($0.duration) && !banned.contains(where: $0.title.lowercased().contains)
            })
        else { return nil }
        var show = feed.show
        show.subscribed = false
        show.deep = candidate.deep
        let colors = ["#E48F69", "#70BA98", "#97ADF3", "#DA82B0", "#DBBA5D", "#C896E7"]
        show.color = colors[(Int(candidate.id) ?? 0) % colors.count]
        item.sample = true
        return Pick(id: candidate.id, show: show, episode: item, category: candidate.category)
    }
}

extension Library {
    /// What the listener got to the end of, newest first.
    func finished(since date: Double) throws -> [Finished] {
        try connection().fetch(
            "SELECT title,show FROM episodes WHERE completed=1 AND played>? ORDER BY played DESC LIMIT 150",
            [.real(date)]
        ) { Finished(title: $0.string(0), showID: $0.string(1)) }
    }

    /// A show that’s only being looked at comes in without being followed, and nothing of it is in the Feed.
    func look(at show: Podcast, _ episode: Episode?) throws {
        try insertShow(show)
        guard var episode else { return }
        episode.sample = false
        try insertEpisode(episode)
    }

    /// It goes again when nobody followed it, except for what was played or put in Next.
    func lookAway(from show: String, keeping: Set<String> = []) throws {
        let db = try connection()
        try db.transaction {
            guard try db.count("SELECT count(*) FROM shows WHERE id=? AND subscribed=0 AND favorite=0", [.text(show)]) > 0
            else { return }
            let untouched = try db.fetch(
                """
                SELECT id FROM episodes WHERE show=? AND played=0 AND position=0 AND completed=0 AND sample=0
                AND id NOT IN (SELECT episode FROM queue)
                """, [.text(show)]
            ) { $0.string(0) }
            for id in untouched where !keeping.contains(id) {
                try db.execute("DELETE FROM episodes WHERE id=?", [.text(id)])
            }
            try db.execute(
                "DELETE FROM shows WHERE id=? AND NOT EXISTS (SELECT 1 FROM episodes WHERE show=?)",
                [.text(show), .text(show)])
        }
    }

    /// An episode worth coming back to, of a show nobody follows.
    func sample(_ id: String, _ value: Bool = true) throws {
        try connection().execute(
            "UPDATE episodes SET sample=? WHERE id=? AND show IN (SELECT id FROM shows WHERE subscribed=0)",
            [.flag(value), .text(id)])
    }

    func decide(_ pick: Pick, tryIt: Bool, undo: Bool = false) throws {
        let db = try connection()
        try db.transaction {
            if undo {
                try db.execute("DELETE FROM dismissed WHERE id=?", [.text(pick.id)])
                if tryIt {
                    try db.execute("UPDATE episodes SET sample=0 WHERE id=?", [.text(pick.episode.id)])
                    try db.execute(
                        """
                        DELETE FROM episodes WHERE id=? AND played=0 AND id NOT IN (SELECT episode FROM queue)
                        AND show IN (SELECT id FROM shows WHERE subscribed=0)
                        """, [.text(pick.episode.id)])
                    try db.execute(
                        "DELETE FROM shows WHERE id=? AND subscribed=0 AND NOT EXISTS (SELECT 1 FROM episodes WHERE show=?)",
                        [.text(pick.show.id), .text(pick.show.id)])
                }
            } else {
                try db.execute("INSERT OR IGNORE INTO dismissed VALUES(?)", [.text(pick.id)])
                if tryIt {
                    try insertShow(pick.show)
                    try insertEpisode(pick.episode)
                    try db.execute("UPDATE episodes SET sample=1 WHERE id=?", [.text(pick.episode.id)])
                }
            }
        }
    }
}
