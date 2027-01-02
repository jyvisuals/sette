import Foundation
import SQLite3

enum LibraryError: Error, LocalizedError {
    case database(Int32)
    case badImport, empty, missingURL, invalidFeed, oversized
    var errorDescription: String? {
        switch self {
        case .database: return "Couldn’t update the library. Check the available space and try again."
        case .badImport: return "Choose a Sette library or the original Pocket Casts database export ZIP."
        case .empty: return "No shows were found in that backup."
        case .missingURL: return "That episode doesn’t have a playable HTTPS audio link."
        case .invalidFeed: return "No podcast episodes were found at that address."
        case .oversized: return "That file is too large to open safely."
        }
    }
}

enum Bind: Sendable {
    case text(String)
    case int(Int)
    case real(Double)
    case null
    static func flag(_ value: Bool) -> Self { .int(value ? 1 : 0) }
}

/// A connection is confined to the library actor. No episode data appears in errors or logs.
final class Database {
    private let handle: OpaquePointer

    init(at url: URL) throws {
        var result: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        let status = sqlite3_open_v2(url.path, &result, flags, nil)
        guard status == SQLITE_OK, let connection = result else {
            sqlite3_close(result)
            throw LibraryError.database(status)
        }
        handle = connection
        sqlite3_busy_timeout(handle, 3000)
        try execute("PRAGMA trusted_schema=OFF")
        try execute("PRAGMA foreign_keys=ON")
        try execute("PRAGMA journal_mode=WAL")
    }

    deinit { sqlite3_close(handle) }

    struct Row {
        fileprivate let pointer: OpaquePointer
        func string(_ i: Int32) -> String {
            sqlite3_column_text(pointer, i).map { String(cString: $0) } ?? ""
        }
        func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(pointer, i)) }
        func double(_ i: Int32) -> Double { sqlite3_column_double(pointer, i) }
        func bool(_ i: Int32) -> Bool { int(i) != 0 }
        func isNull(_ i: Int32) -> Bool { sqlite3_column_type(pointer, i) == SQLITE_NULL }
    }

    func rows(_ sql: String, _ values: [Bind] = [], visit: (Row) throws -> Void) throws {
        var ptr: OpaquePointer?
        let code = sqlite3_prepare_v2(handle, sql, -1, &ptr, nil)
        guard code == SQLITE_OK, let statement = ptr else { throw LibraryError.database(code) }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_parameter_count(statement) == values.count else { throw LibraryError.database(SQLITE_RANGE) }
        for (offset, value) in values.enumerated() {
            let i = Int32(offset + 1)
            let result: Int32
            switch value {
            case .int(let number): result = sqlite3_bind_int64(statement, i, sqlite3_int64(number))
            case .real(let number): result = sqlite3_bind_double(statement, i, number)
            case .text(let text):
                result = sqlite3_bind_text(statement, i, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case .null: result = sqlite3_bind_null(statement, i)
            }
            guard result == SQLITE_OK else { throw LibraryError.database(result) }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try visit(Row(pointer: statement))
            case SQLITE_DONE: return
            default: throw LibraryError.database(sqlite3_errcode(handle))
            }
        }
    }

    func fetch<T>(_ sql: String, _ values: [Bind] = [], _ transform: (Row) throws -> T) throws -> [T] {
        var results: [T] = []
        try rows(sql, values) { results.append(try transform($0)) }
        return results
    }

    func execute(_ sql: String, _ values: [Bind] = []) throws {
        try rows(sql, values) { _ in }
    }

    func count(_ sql: String, _ values: [Bind] = []) throws -> Int {
        try fetch(sql, values) { $0.int(0) }.first ?? 0
    }

    func transaction<T>(_ work: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let value = try work()
            try execute("COMMIT")
            return value
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func prepareSchema() throws {
        try transaction {
            try execute(
                """
                CREATE TABLE IF NOT EXISTS shows (
                  id TEXT PRIMARY KEY NOT NULL, title TEXT NOT NULL, author TEXT, category TEXT,
                  color TEXT, background TEXT, feed TEXT, artwork TEXT, subscribed INTEGER,
                  added REAL, favorite INTEGER DEFAULT 0, deep INTEGER DEFAULT 0, rank INTEGER,
                  speed REAL DEFAULT 1, intro INTEGER DEFAULT 0, latest REAL DEFAULT 0,
                  etag TEXT, modified TEXT, refreshed REAL DEFAULT 0
                )
                """)
            try execute(
                """
                CREATE TABLE IF NOT EXISTS episodes (
                  id TEXT PRIMARY KEY NOT NULL, show TEXT NOT NULL REFERENCES shows(id),
                  title TEXT NOT NULL, published REAL, duration REAL, position REAL DEFAULT 0,
                  played REAL DEFAULT 0, completed INTEGER DEFAULT 0, archived INTEGER DEFAULT 0,
                  removed INTEGER DEFAULT 0, sample INTEGER DEFAULT 0, audio TEXT, notes TEXT,
                  link TEXT, guest TEXT, guid TEXT, breakYears INTEGER DEFAULT 0
                )
                """)
            try execute(
                """
                CREATE TABLE IF NOT EXISTS queue (
                  episode TEXT PRIMARY KEY NOT NULL REFERENCES episodes(id), ordinal INTEGER, legacy INTEGER
                )
                """)
            try execute("CREATE TABLE IF NOT EXISTS followed (name TEXT PRIMARY KEY NOT NULL)")
            try execute("CREATE TABLE IF NOT EXISTS dismissed (id TEXT PRIMARY KEY NOT NULL)")
            try execute("CREATE INDEX IF NOT EXISTS by_show ON episodes(show, published DESC)")
            try execute("CREATE INDEX IF NOT EXISTS playable ON episodes(archived, completed, removed, show)")
            try execute("CREATE INDEX IF NOT EXISTS guests ON episodes(guest) WHERE guest != ''")
            try execute(
                "CREATE INDEX IF NOT EXISTS history ON episodes(show, played, duration, position, completed) WHERE played > 0 OR position > 0 OR completed = 1"
            )
            let hasCoverColor = try count(
                "SELECT count(*) FROM pragma_table_info('shows') WHERE name='coverColor'")
            if hasCoverColor == 0 { try execute("ALTER TABLE shows ADD COLUMN coverColor TEXT") }
            let hasStated = try count("SELECT count(*) FROM pragma_table_info('episodes') WHERE name='stated'")
            if hasStated == 0 { try execute("ALTER TABLE episodes ADD COLUMN stated REAL DEFAULT 0") }
            let hasTrial = try count("SELECT count(*) FROM pragma_table_info('shows') WHERE name='trial'")
            if hasTrial == 0 { try execute("ALTER TABLE shows ADD COLUMN trial INTEGER DEFAULT 0") }
            try execute("PRAGMA user_version = 3")
        }
    }
}
