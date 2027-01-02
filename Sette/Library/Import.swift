import Foundation
import ZIPFoundation

struct ImportCounts: Equatable, Sendable {
    var subscriptions: Int
    var episodes: Int
    var queue: Int
}

/// Read only our selected data tables. Never open a preference file, credentials, logs or audio.
enum Backup {
    static func extract(_ file: URL, into directory: URL) throws -> URL {
        let archive = try Archive(url: file, accessMode: .read)
        let matches = archive.filter { $0.type == .file && $0.path.lowercased().hasSuffix(".sqlite3") }
        guard matches.count == 1, let database = matches.first else { throw LibraryError.badImport }
        let target = directory.appendingPathComponent("incoming.sqlite3")
        for suffix in ["", "-wal"] {
            guard let entry = archive[database.path + suffix] else { continue }
            let limit = 512 * 1024 * 1024
            guard entry.type == .file, entry.uncompressedSize <= UInt64(limit) else { throw LibraryError.oversized }
            // Never build a destination path from a member name.
            let output = URL(fileURLWithPath: target.path + suffix)
            try Data().write(to: output)
            let handle = try FileHandle(forWritingTo: output)
            defer { try? handle.close() }
            var size = 0
            let crc = try archive.extract(entry, bufferSize: 64 * 1024) { bytes in
                size += bytes.count
                guard size <= limit else { throw LibraryError.oversized }
                try handle.write(contentsOf: bytes)
            }
            guard crc == entry.checksum, UInt64(size) == entry.uncompressedSize else { throw LibraryError.badImport }
        }
        return target
    }
}

extension Library {
    /// Import is additive. A later export can fill in missing shows or feed URLs without
    /// undoing a listen, a dismissal, or the listener’s own queue edits.
    func importBackup(from file: URL) throws -> ImportCounts {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        let source: URL
        do { source = try Backup.extract(file, into: directory) } catch let error as LibraryError { throw error } catch
        { throw LibraryError.badImport }
        let db = try connection()
        try db.execute("ATTACH DATABASE ? AS incoming", [.text(source.absoluteString + "?mode=ro")])
        defer { try? db.execute("DETACH DATABASE incoming") }
        let tables = try db.fetch(
            "SELECT lower(name) FROM incoming.sqlite_schema WHERE type='table' AND sql NOT LIKE 'CREATE VIRTUAL%'"
        ) { $0.string(0) }
        if tables.contains("shows"), tables.contains("episodes") {
            // One of Sette’s own copies.
            guard try db.count("SELECT count(*) FROM incoming.shows") > 0 else { throw LibraryError.empty }
            return try db.transaction {
                try mergeCopy(into: db)
                return try counts()
            }
        }
        guard tables.contains("sjpodcast"), tables.contains("sjepisode") else { throw LibraryError.badImport }
        guard
            try db.count(
                "SELECT EXISTS(SELECT 1 FROM incoming.SJPodcast WHERE length(uuid) BETWEEN 1 AND 128 AND length(title)>0)"
            ) == 1
        else {
            throw LibraryError.empty
        }
        let wasEmpty = try db.count("SELECT count(*) FROM shows") == 0
        return try db.transaction {
            try db.execute(
                """
                INSERT OR IGNORE INTO shows(id,title,author,category,color,background,subscribed,added,speed,intro,deep)
                SELECT uuid,substr(title,1,500),substr(coalesce(author,''),1,500),substr(coalesce(podcastCategory,''),1,100),
                  coalesce(primaryColor,'#E49672'),coalesce(backgroundColor,'#652F49'),
                  CASE WHEN subscribed=1 AND NOT coalesce(wasDeleted,0) THEN 1 ELSE 0 END,
                  CASE WHEN addedDate > 100000000000 THEN addedDate/1000.0 ELSE max(0,coalesce(addedDate,0)) END,
                  CASE WHEN overrideGlobalEffects=1 AND playbackSpeed BETWEEN 0.5 AND 3 THEN round(playbackSpeed,1) ELSE 1 END,
                  min(3600,max(0,coalesce(startFrom,0))),
                  CASE WHEN lower(podcastCategory) IN ('philosophy','science','history','books','education','documentary') THEN 1 ELSE 0 END
                FROM incoming.SJPodcast WHERE length(uuid) BETWEEN 1 AND 128 AND length(title)>0
                """)
            guard try db.count("SELECT count(*) FROM shows") > 0 else { throw LibraryError.empty }
            if tables.contains("settefeed") {
                try db.execute(
                    """
                    UPDATE shows SET
                     feed = CASE WHEN coalesce(shows.feed,'')='' AND f.feed LIKE 'https://%' THEN f.feed ELSE shows.feed END,
                     artwork = CASE WHEN coalesce(shows.artwork,'')='' AND f.art LIKE 'https://%' THEN f.art ELSE shows.artwork END,
                     color = coalesce((SELECT p.primaryColor FROM incoming.SJPodcast p WHERE p.uuid=f.uuid AND length(p.primaryColor)=7),shows.color),
                     deep = CASE WHEN ? AND f.deep IS NOT NULL THEN f.deep ELSE shows.deep END
                    FROM incoming.SetteFeed f WHERE f.uuid=shows.id
                    """, [.flag(wasEmpty)])
            }
            try db.execute(
                """
                INSERT OR IGNORE INTO episodes(id,show,title,published,duration,position,played,completed,archived,removed,audio,notes)
                SELECT e.uuid,e.podcastUuid,substr(e.title,1,2048),
                  CASE WHEN e.publishedDate BETWEEN 100000000000 AND 32503680000000 THEN e.publishedDate/1000.0
                       WHEN e.publishedDate BETWEEN 0 AND 32503680000 THEN e.publishedDate ELSE 0 END,
                  CASE WHEN e.duration BETWEEN 0 AND 604800 THEN e.duration ELSE 0 END,
                  CASE WHEN e.playingStatus=1 THEN 0 ELSE min(604800,max(0,coalesce(e.playedUpTo,0))) END,
                  CASE WHEN e.lastPlaybackInteractionDate > 100000000000 THEN e.lastPlaybackInteractionDate/1000.0
                       ELSE max(0,coalesce(e.lastPlaybackInteractionDate,0)) END,
                  e.playingStatus=3,coalesce(e.archived,0),coalesce(e.wasDeleted,0),
                  substr(coalesce(e.downloadUrl,''),1,16384),substr(coalesce(e.episodeDescription,''),1,65536)
                FROM incoming.SJEpisode e JOIN shows ON shows.id=e.podcastUuid
                WHERE length(e.uuid) BETWEEN 1 AND 128 AND length(e.title)>0
                """)
            try db.execute(
                """
                UPDATE shows SET latest=coalesce((SELECT max(published) FROM episodes WHERE show=shows.id),0)
                """)
            try db.execute(
                """
                UPDATE episodes SET breakYears=coalesce(CAST((published -
                  (SELECT prev.published FROM episodes prev WHERE prev.show=episodes.show
                     AND prev.published<episodes.published ORDER BY prev.published DESC LIMIT 1))/31536000 AS INTEGER),0)
                WHERE published=(SELECT latest FROM shows WHERE id=episodes.show) AND archived=0 AND completed=0
                """)
            if tables.contains("sjplaylistepisode"), wasEmpty {
                try db.execute(
                    """
                    INSERT OR IGNORE INTO queue(episode,ordinal,legacy)
                    SELECT q.episodeUuid,q.episodePosition,1 FROM incoming.SJPlaylistEpisode q
                    JOIN episodes ON episodes.id=q.episodeUuid
                    WHERE q.playlist_id=1 AND NOT coalesce(q.wasDeleted,0)
                    """)
            }
            return try counts()
        }
    }
}
