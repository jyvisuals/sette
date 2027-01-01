import Foundation

struct Pick: Identifiable, Sendable {
    let id: String
    let show: Podcast
    let episode: Episode
    let reason: String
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
    static func shortlist(_ catalog: [DirectoryItem], shelf: Shelf, day: Int) -> [DirectoryItem] {
        let prior = Set(shelf.shows.values.map { normalized($0.title) })
        let feeds = Set(shelf.shows.values.map(\.feed))
        let eligible = catalog.filter {
            !prior.contains(normalized($0.title)) && !feeds.contains($0.url) && !shelf.dismissed.contains($0.id)
        }
        let subscriptions = shelf.subscriptions
        let randomOrder = eligible.sorted { a, b in
            // Reproducible for a day, even when the process restarts.
            let left = ((Int(a.id) ?? 0) &* (day &* 37 &+ 1)) % 997
            let right = ((Int(b.id) ?? 0) &* (day &* 37 &+ 1)) % 997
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

    static func suggestions(for shelf: Shelf, now: Double = Date.now.timeIntervalSince1970) async -> [Pick] {
        guard let url = Bundle.main.url(forResource: "Directory", withExtension: "json"),
            let data = try? Data(contentsOf: url),
            let directory = try? JSONDecoder().decode([DirectoryItem].self, from: data)
        else { return [] }
        let candidates = Array(shortlist(directory, shelf: shelf, day: Int(now / .day)).prefix(15))
        var result: [Pick] = []
        for start in stride(from: 0, to: candidates.count, by: 3) {
            guard !Task.isCancelled else { return [] }
            let end = min(candidates.count, start + 3)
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
        return Array(result.prefix(5))
    }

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
        let similar = shelf.subscriptions.first {
            $0.category.lowercased().contains(candidate.category) && $0.stats.finishes > 0
        }
        let reason: String
        if let similar {
            let n = similar.stats.finishes
            reason =
                "You finished \(n) \(n == 1 ? "episode" : "episodes") of \(similar.title) in the last 90 days. Another pick in \(candidate.category)."
        } else {
            let excerpt = Notes.plain(item.notes).components(separatedBy: .newlines).first ?? ""
            if !excerpt.isEmpty && !excerpt.lowercased().hasPrefix("http") {
                let lead = excerpt.prefix(135)
                reason = String(lead) + (lead.count < excerpt.count ? "…" : "")
            } else {
                reason = "A different voice in \(candidate.category) from \(candidate.author)."
            }
        }
        return Pick(id: candidate.id, show: show, episode: item, reason: reason)
    }
}

extension Library {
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
