import Foundation

/// Whether a show that Discover brought is here to stay.
enum Trial: Int, Codable, Sendable {
    case none
    /// One of its tapes ended, and nobody has said yet whether to keep it. Its new episodes come in all the same.
    case asked
    case kept
}

struct Podcast: Identifiable, Hashable, Codable, Sendable {
    let id: String
    var title: String
    var author = ""
    var category = ""
    var color = "#E49672"
    var background = "#632E46"
    /// Learned from the artwork. Empty until a cover has loaded.
    var coverColor = ""
    var feed = ""
    var artwork = ""
    var subscribed = true
    var added: TimeInterval = 0
    var favorite = false
    var deep = false
    var rank: Int?
    var speed = 1.0
    var intro = 0
    var lastPublished: TimeInterval = 0
    var trial = Trial.none
    /// When its feed last answered.
    var refreshed: TimeInterval = 0
    var stats = ListeningStats()

    var shortName: String {
        let names = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let significant = names.filter { !["the", "of", "a", "and", "with"].contains($0.lowercased()) }
        let words = significant.isEmpty ? names : significant
        return words.isEmpty ? "•" : words.prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }

    func trying(at now: Double) -> Bool {
        trial != .kept && stats.listens < 3
            && (added > now - 30 * .day || stats.lastPlayed > now - 180 * .day)
    }

    func asleep(at now: Double) -> Bool {
        !favorite && !trying(at: now) && stats.lastPlayed <= now - 180 * .day
    }

    func outranks(_ other: Podcast) -> Bool {
        if favorite != other.favorite { return favorite }
        if rank != other.rank { return (rank ?? Int.max) < (other.rank ?? Int.max) }
        if stats.score != other.stats.score { return stats.score > other.stats.score }
        if stats.lifetime != other.stats.lifetime { return stats.lifetime > other.stats.lifetime }
        if title != other.title { return title.localizedCaseInsensitiveCompare(other.title) == .orderedAscending }
        return id < other.id
    }
}

extension Double {
    static let day = 86_400.0

    var rateLabel: String {
        formatted(.number.precision(.fractionLength(0...1))) + "×"
    }

    var timecode: String {
        let time = max(0, Int(self.rounded(.down)))
        if time >= 3600 { return String(format: "%d:%02d:%02d", time / 3600, time / 60 % 60, time % 60) }
        return String(format: "%d:%02d", time / 60, time % 60)
    }
}

struct ListeningStats: Codable, Sendable, Hashable {
    var lastPlayed = 0.0
    var lifetime = 0.0
    var recent = 0.0
    var prior = 0.0
    var starts = 0
    var finishes = 0
    var listens = 0

    var hours: Double { (recent + prior) / 3600 }
    var finishRate: Double { starts > 0 ? Double(finishes) / Double(starts) : 0 }
    var score: Double { hours * finishRate }
    var trend: String? {
        guard abs(recent - prior) >= 3600, max(recent, prior) >= 1.4 * min(recent, prior) else { return nil }
        return recent > prior ? "arrow.up.right" : "arrow.down.right"
    }

    mutating func record(duration: Double, position: Double, completed: Bool, date: Double, now: Double) {
        let heard = completed ? max(duration, position) : position
        lastPlayed = max(lastPlayed, date)
        lifetime += heard
        if completed || (duration > 0 && heard >= duration * 0.9) || (duration > 3600 && heard >= 1800) {
            listens += 1
        }
        guard date > now - 90 * .day else { return }
        if date > now - 45 * .day { recent += heard } else { prior += heard }
        if heard >= 120 {
            starts += 1
            if completed || (duration > 0 && heard > duration * 0.8) { finishes += 1 }
        }
    }
}

struct Episode: Identifiable, Hashable, Codable, Sendable {
    let id: String
    var showID: String
    var title: String
    var published: Double
    var duration: Double
    var position = 0.0
    var played = 0.0
    var completed = false
    var archived = false
    var removed = false
    var sample = false
    var audio = ""
    var notes = ""
    var link = ""
    var guest = ""
    var guid = ""
    var breakYears = 0
    /// How long the feed says it is, which is usually the show without its ads.
    var stated = 0.0

    /// Until it has been played, its length is still the one that came with the feed.
    var saidLength: Double { stated > 0 ? stated : played == 0 ? duration : 0 }

    var fraction: Double { completed ? 1 : (duration > 0 ? min(1, max(0, position / duration)) : 0) }

    func remaining(speed: Double) -> Double {
        max(0, duration - position) / max(0.5, speed)
    }

    func qualifiesForResume(speed: Double) -> Bool {
        !completed && fraction >= 0.03 && fraction < 0.97 && remaining(speed: speed) >= 180
    }

    /// Stopped in the credits. Don't offer it again as if it were new.
    func nearlyFinished(speed: Double) -> Bool {
        !completed && (fraction >= 0.97 || (fraction >= 0.8 && remaining(speed: speed) < 180))
    }

    /// Pocket Casts archives episodes by itself, so an archived one can still be worth resuming.
    func recentlyPlayed(at now: Double) -> Bool { played > now - 90 * .day }

    var dateLabel: String {
        let days = max(0, Int((Date.now.timeIntervalSince1970 - published) / .day))
        if days < 1 { return "Today" }
        if days <= 13 { return "\(days)d ago" }
        if days < 60 { return "\(days / 7)w ago" }
        if days < 365 { return "\(days / 30)mo ago" }
        return "\(days / 365)y ago"
    }

    private static let rerun = try! NSRegularExpression(
        pattern:
            #"(?i)^\s*(?:from the vault|re[- ]?release|re[- ]?run|play it again|listen once more|best of|essentials|encore|rebroadcast|replay)\s*[:–—-]\s*|\s*[\[(](?:re[- ]?release|re[- ]?run|classic|encore|rebroadcast|replay)[\])]\s*$"#
    )
    var displayTitle: String {
        let stripped = Self.rerun.stringByReplacingMatches(
            in: title, range: NSRange(title.startIndex..., in: title), withTemplate: "")
        return stripped.isEmpty ? title : stripped
    }

    var isRerun: Bool { displayTitle != title }

    /// One capsule represents half an hour of listening, independent of play position.
    static func pills(for seconds: Double) -> [Double] {
        guard seconds > 0 else { return [] }
        let count = min(48.0, seconds / 1800)
        return (0..<Int(ceil(count))).map { min(1, max(0.12, count - Double($0))) }
    }
}

struct Shelf: Sendable {
    var shows: [String: Podcast] = [:]
    var episodes: [String: Episode] = [:]
    var next: [String] = []
    var previousQueue: [String] = []
    var followed: Set<String> = []
    var dismissed: Set<String> = []
    var total = 0
    var subscriptions: [Podcast] { shows.values.filter(\.subscribed).sorted { $0.outranks($1) } }
    /// Shows whose tape ended when nobody was looking, newest first.
    var unanswered: [Podcast] {
        shows.values.filter { $0.trial == .asked && $0.subscribed }
            .sorted { ($0.stats.lastPlayed, $0.id) > ($1.stats.lastPlayed, $1.id) }
    }
    var isEmpty: Bool { shows.isEmpty && episodes.isEmpty }
}

enum SectionKind: String, CaseIterable, Identifiable, Sendable {
    case next = "Next"
    case resume = "Keep going"
    case week = "This week"
    case month = "This month"
    case older = "Older"
    var id: Self { self }
}

struct FeedEntry: Identifiable, Sendable {
    let episode: Episode
    let show: Podcast
    var more = 0
    var id: String { episode.id }
}

struct EpisodeGroup: Identifiable, Sendable {
    var id: SectionKind
    var visible: [FeedEntry] = []
    var folded: [FeedEntry] = []
}

enum Ranking {
    static func feed(_ shelf: Shelf, now: Double = Date.now.timeIntervalSince1970) -> [EpisodeGroup] {
        var sections: [SectionKind: [FeedEntry]] = [:]
        let queued = Set(shelf.next)
        let users = shelf.next.compactMap { shelf.episodes[$0] }
        for episode in users + shelf.episodes.values.filter({ !queued.contains($0.id) }) {
            guard let show = shelf.shows[episode.showID], !episode.removed else { continue }
            let item = FeedEntry(episode: episode, show: show)
            if queued.contains(episode.id) {
                sections[.next, default: []].append(item)
                continue
            }
            guard !episode.completed, !episode.nearlyFinished(speed: show.speed),
                show.subscribed || episode.sample || shelf.followed.contains(episode.guest)
            else { continue }
            let age = now - episode.published
            let kind: SectionKind
            if episode.qualifiesForResume(speed: show.speed) && (!show.asleep(at: now) || episode.sample)
                && (!episode.archived || episode.recentlyPlayed(at: now))
            {
                kind = .resume
            } else if episode.archived {
                continue
            } else if episode.sample || age < 7 * .day {
                // A tried one is new to the listener, whatever its date.
                kind = .week
            } else if age < 30 * .day {
                kind = .month
            } else {
                kind = .older
            }
            sections[kind, default: []].append(item)
        }
        return SectionKind.allCases.compactMap { kind in
            guard var entries = sections[kind], !entries.isEmpty else { return nil }
            switch kind {
            case .next: return EpisodeGroup(id: kind, visible: entries)
            case .resume:
                entries.sort {
                    if $0.episode.played != $1.episode.played { return $0.episode.played > $1.episode.played }
                    return $0.id < $1.id
                }
                return EpisodeGroup(id: kind, visible: Array(entries.prefix(4)), folded: Array(entries.dropFirst(4)))
            default: break
            }
            let repeats = Set(entries.lazy.filter(\.episode.isRerun).map(\.id))
            entries.sort {
                if $0.episode.sample != $1.episode.sample { return $0.episode.sample }
                if repeats.contains($0.id) != repeats.contains($1.id) { return !repeats.contains($0.id) }
                if $0.show.id != $1.show.id { return $0.show.outranks($1.show) }
                if $0.episode.published != $1.episode.published { return $0.episode.published > $1.episode.published }
                return $0.id < $1.id
            }
            var result = EpisodeGroup(id: kind)
            var seen: [String: [Int]] = [:]
            for item in entries {
                if item.show.asleep(at: now) && item.episode.breakYears == 0 && !item.episode.sample
                    && !shelf.followed.contains(item.episode.guest)
                {
                    result.folded.append(item)
                } else if let list = seen[item.show.id], list.count >= 2 {
                    result.visible[list[1]].more += 1
                } else {
                    seen[item.show.id, default: []].append(result.visible.count)
                    result.visible.append(item)
                }
            }
            return result
        }
    }
}
