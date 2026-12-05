import Foundation
import SQLite3

/// One SQLite database per Emby server. M1 keeps JSON snapshots (home, series detail) plus a
/// pending-progress queue; the UI always draws from here first and refreshes in the background.
public final class LibraryStore: @unchecked Sendable {
    private var db: OpaquePointer?
    private let q = DispatchQueue(label: "aroha.store")
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(path: String) {
        q.sync {
            if sqlite3_open(path, &db) != SQLITE_OK { db = nil; return }
            exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;")
            exec("CREATE TABLE IF NOT EXISTS kv (key TEXT PRIMARY KEY, json BLOB NOT NULL, updated REAL NOT NULL)")
            exec("""
                CREATE TABLE IF NOT EXISTS pending_progress (
                  id INTEGER PRIMARY KEY AUTOINCREMENT, item_id TEXT NOT NULL, kind TEXT NOT NULL,
                  position_ticks INTEGER NOT NULL, session TEXT, created REAL NOT NULL)
                """)
        }
    }

    deinit { sqlite3_close(db) }

    private func exec(_ sql: String) { sqlite3_exec(db, sql, nil, nil, nil) }

    public func put<T: Encodable>(_ key: String, _ value: T) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        q.async {
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(self.db, "INSERT OR REPLACE INTO kv(key,json,updated) VALUES(?,?,?)", -1, &st, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(st) }
            sqlite3_bind_text(st, 1, key, -1, Self.transient)
            _ = data.withUnsafeBytes { sqlite3_bind_blob(st, 2, $0.baseAddress, Int32(data.count), Self.transient) }
            sqlite3_bind_double(st, 3, Date().timeIntervalSince1970)
            sqlite3_step(st)
        }
    }

    public func get<T: Decodable>(_ key: String, as: T.Type) -> T? {
        q.sync {
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT json FROM kv WHERE key=?", -1, &st, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(st) }
            sqlite3_bind_text(st, 1, key, -1, Self.transient)
            guard sqlite3_step(st) == SQLITE_ROW, let p = sqlite3_column_blob(st, 0) else { return nil }
            let d = Data(bytes: p, count: Int(sqlite3_column_bytes(st, 0)))
            return try? JSONDecoder().decode(T.self, from: d)
        }
    }

    // MARK: pending progress (offline-safe; flushed oldest-first when the server is reachable)

    public struct Pending: Sendable { public var id: Int64; public var itemId: String; public var kind: String; public var ticks: Int64; public var session: String? }

    public func enqueue(itemId: String, kind: String, ticks: Int64, session: String?) {
        q.async {
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(self.db, "INSERT INTO pending_progress(item_id,kind,position_ticks,session,created) VALUES(?,?,?,?,?)", -1, &st, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(st) }
            sqlite3_bind_text(st, 1, itemId, -1, Self.transient)
            sqlite3_bind_text(st, 2, kind, -1, Self.transient)
            sqlite3_bind_int64(st, 3, ticks)
            if let s = session { sqlite3_bind_text(st, 4, s, -1, Self.transient) } else { sqlite3_bind_null(st, 4) }
            sqlite3_bind_double(st, 5, Date().timeIntervalSince1970)
            sqlite3_step(st)
        }
    }

    public func pending() -> [Pending] {
        q.sync {
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT id,item_id,kind,position_ticks,session FROM pending_progress ORDER BY id", -1, &st, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(st) }
            var out: [Pending] = []
            while sqlite3_step(st) == SQLITE_ROW {
                out.append(Pending(id: sqlite3_column_int64(st, 0), itemId: String(cString: sqlite3_column_text(st, 1)),
                                   kind: String(cString: sqlite3_column_text(st, 2)), ticks: sqlite3_column_int64(st, 3),
                                   session: sqlite3_column_text(st, 4).map { String(cString: $0) }))
            }
            return out
        }
    }

    public func removePending(_ id: Int64) { q.async { self.exec("DELETE FROM pending_progress WHERE id=\(id)") } }
}
