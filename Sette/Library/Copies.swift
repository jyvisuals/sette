import Foundation
import SQLite3
import ZIPFoundation

/// Copies of the whole library, in the Files app under Sette. One a week, and the last four are kept.
enum LibraryCopies {
    struct Copy: Identifiable, Sendable {
        let url: URL
        let date: Date
        var id: URL { url }
    }

    static let kept = 4
    private static let name = "Sette library"

    /// Newest first.
    static func all(in folder: URL = .documentsDirectory) -> [Copy] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix(name) && $0.pathExtension == "sette" }
            .map { file in
                let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                return Copy(url: file, date: date ?? .distantPast)
            }
            .sorted { $0.date > $1.date }
    }

    static func isDue(in folder: URL = .documentsDirectory, now: Date = .now) -> Bool {
        all(in: folder).first.map { now.timeIntervalSince($0.date) > 7 * .day } ?? true
    }

    /// Reads through a connection of its own, so listening goes on while it works.
    @discardableResult
    static func make(of library: URL, in folder: URL = .documentsDirectory, now: Date = .now) throws -> URL {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }
        let plain = work.appendingPathComponent("Listening.sqlite3")
        try Database(at: library).execute("VACUUM INTO ?", [.text(plain.path)])
        let packed = work.appendingPathComponent("copy.sette")
        let archive = try Archive(url: packed, accessMode: .create)
        try archive.addEntry(with: plain.lastPathComponent, fileURL: plain, compressionMethod: .deflate)
        let day = now.formatted(.iso8601.year().month().day())
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent("\(name) \(day).sette")
        try? files.removeItem(at: target)
        try files.moveItem(at: packed, to: target)
        for old in all(in: folder).dropFirst(kept) where old.url != target { try? files.removeItem(at: old.url) }
        return target
    }
}

extension LibraryError {
    /// The file itself is broken. Trying again won’t help.
    var isDamage: Bool {
        guard case .database(let code) = self else { return false }
        return [SQLITE_CORRUPT, SQLITE_NOTADB].contains(code & 0xFF)
    }
}

extension Library {
    /// Put a copy in the place of a library that can’t be read, or start an empty one. What’s left of the old
    /// one stays next to it, in case someone can still get something out.
    func restore(from copy: URL?) throws {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }
        var source: URL?
        if let copy {
            let plain = try Backup.extract(copy, into: work)
            guard try Database(at: plain).count("SELECT count(*) FROM shows") > 0 else { throw LibraryError.empty }
            source = plain
        }
        close()
        let stamp = Int(Date.now.timeIntervalSince1970)
        for suffix in ["", "-wal", "-shm"] {
            let old = URL(fileURLWithPath: file.path + suffix)
            guard files.fileExists(atPath: old.path) else { continue }
            try files.moveItem(at: old, to: folder.appendingPathComponent("Damaged \(stamp).sqlite3" + suffix))
        }
        if let source { try files.moveItem(at: source, to: file) }
        _ = try connection()
    }

    /// Bring in one of Sette’s own copies. Nothing here gets lost: a later listen wins, and stars, follows and
    /// the order of shows are added to what there is.
    func mergeCopy(into db: Database) throws {
        func shared(_ table: String) throws -> [String] {
            let theirs = Set(try db.fetch("SELECT name FROM pragma_table_info(?,'incoming')", [.text(table)]) { $0.string(0) })
            return try db.fetch("SELECT name FROM pragma_table_info(?,'main')", [.text(table)]) { $0.string(0) }
                .filter(theirs.contains)
        }
        let show = try shared("shows")
        let episode = try shared("episodes")
        guard show.contains("id"), show.contains("title"), episode.contains("id"), episode.contains("show") else {
            throw LibraryError.badImport
        }
        let list = show.joined(separator: ",")
        try db.execute(
            """
            INSERT OR IGNORE INTO shows(\(list)) SELECT \(list) FROM incoming.shows
            WHERE length(id) BETWEEN 1 AND 128 AND length(title)>0
            """)
        let rules = [
            "subscribed": "max(coalesce(shows.subscribed,0),coalesce(i.subscribed,0))",
            "favorite": "max(coalesce(shows.favorite,0),coalesce(i.favorite,0))",
            "trial": "max(coalesce(shows.trial,0),coalesce(i.trial,0))",
            "rank": "coalesce(shows.rank,i.rank)",
            "speed": "CASE WHEN shows.speed=1 THEN i.speed ELSE shows.speed END",
            "feed": "coalesce(nullif(shows.feed,''),i.feed)",
            "artwork": "coalesce(nullif(shows.artwork,''),i.artwork)",
            "coverColor": "coalesce(nullif(shows.coverColor,''),i.coverColor)",
        ].filter { show.contains($0.key) }.sorted { $0.key < $1.key }
        if !rules.isEmpty {
            let changes = rules.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
            try db.execute("UPDATE shows SET \(changes) FROM incoming.shows i WHERE i.id=shows.id")
        }
        let items = episode.joined(separator: ",")
        try db.execute(
            """
            INSERT OR IGNORE INTO episodes(\(items)) SELECT \(items) FROM incoming.episodes
            WHERE length(id) BETWEEN 1 AND 128 AND length(title)>0 AND show IN (SELECT id FROM shows)
            """)
        try db.execute(
            """
            UPDATE episodes SET position=i.position, duration=i.duration, played=i.played, completed=i.completed,
              archived=i.archived, removed=i.removed
            FROM incoming.episodes i WHERE i.id=episodes.id AND coalesce(i.played,0)>coalesce(episodes.played,0)
            """)
        for (table, column) in [("followed", "name"), ("dismissed", "id")] where try !shared(table).isEmpty {
            try db.execute("INSERT OR IGNORE INTO \(table)(\(column)) SELECT \(column) FROM incoming.\(table)")
        }
        if try db.count("SELECT count(*) FROM queue") == 0, try !shared("queue").isEmpty {
            try db.execute(
                """
                INSERT OR IGNORE INTO queue(episode,ordinal,legacy) SELECT episode,ordinal,legacy
                FROM incoming.queue WHERE episode IN (SELECT id FROM episodes)
                """)
        }
    }
}
