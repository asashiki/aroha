import Foundation
import SQLite3

/// CONTRACT: local persistent cache so pages open instantly (stale-while-revalidate): show `value(...)` at once, then
/// fetch fresh and `store(...)`. Keys are free-form strings; namespace them by server: "\(serverId)/home".
/// Backed by SQLite (`~/Library/Caches/Aroha/cache.sqlite`, WAL) with an in-memory LRU in front. `value` is synchronous
/// (memory hit, else one indexed read); writes go to a private serial queue.
public final class MediaCache: @unchecked Sendable {
    public static let shared = MediaCache()

    private struct Entry { var data: Data; var updated: Double; var tick: UInt64 }

    private let lock = NSLock()
    private var memory: [String: Entry] = [:]
    private var memoryBytes = 0
    private var tick: UInt64 = 0
    private let memoryLimit: Int

    public let fileURL: URL
    private let queue = DispatchQueue(label: "win.aroha.cache", qos: .utility)
    /// Reader connection (guarded by `readLock`), writer connection (used only on `queue`).
    private var readDB: OpaquePointer?
    private var writeDB: OpaquePointer?
    private let readLock = NSLock()

    public convenience init() {
        self.init(fileURL: ArohaPaths.caches.appendingPathComponent("cache.sqlite"))
    }

    public init(fileURL: URL, memoryLimit: Int = 48 * 1024 * 1024) {
        self.fileURL = fileURL
        self.memoryLimit = memoryLimit
        writeDB = Self.open(fileURL, readOnly: false)
        if let db = writeDB {
            Self.exec(db, "PRAGMA journal_mode=WAL")
            Self.exec(db, "PRAGMA synchronous=NORMAL")
            Self.exec(db, "CREATE TABLE IF NOT EXISTS cache (key TEXT PRIMARY KEY, data BLOB, updated REAL)")
        }
        readDB = Self.open(fileURL, readOnly: true)
    }

    deinit {
        queue.sync {}
        sqlite3_close_v2(readDB)
        sqlite3_close_v2(writeDB)
    }

    // MARK: - Public API

    public func value<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = data(key: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    public func store<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        let now = Date().timeIntervalSince1970
        remember(key, data, updated: now)
        queue.async { [weak self] in
            guard let db = self?.writeDB else { return }
            Self.run(db, "INSERT OR REPLACE INTO cache (key, data, updated) VALUES (?, ?, ?)") { st in
                Self.bind(st, 1, key)
                _ = data.withUnsafeBytes { sqlite3_bind_blob(st, 2, $0.baseAddress, Int32(data.count), Self.transient) }
                sqlite3_bind_double(st, 3, now)
            }
        }
    }

    /// Seconds since `key` was stored, nil when absent.
    public func age(key: String) -> TimeInterval? {
        lock.lock()
        let mem = memory[key]?.updated
        lock.unlock()
        if let mem { return Date().timeIntervalSince1970 - mem }
        var updated: Double?
        readLock.lock()
        if let db = readDB {
            Self.run(db, "SELECT updated FROM cache WHERE key = ?", bind: { Self.bind($0, 1, key) }) { st in
                updated = sqlite3_column_double(st, 0)
            }
        }
        readLock.unlock()
        return updated.map { Date().timeIntervalSince1970 - $0 }
    }

    public func remove(prefix: String) {
        lock.lock()
        for k in memory.keys where k.hasPrefix(prefix) { memoryBytes -= memory[k]!.data.count; memory[k] = nil }
        lock.unlock()
        queue.async { [weak self] in
            guard let db = self?.writeDB else { return }
            Self.run(db, "DELETE FROM cache WHERE substr(key, 1, ?) = ?") { st in
                sqlite3_bind_int(st, 1, Int32(prefix.utf8.count))
                Self.bind(st, 2, prefix)
            }
        }
    }

    /// Bytes on disk (database + WAL + shared memory files).
    public var sizeOnDisk: Int64 {
        let fm = FileManager.default
        return ["", "-wal", "-shm"].reduce(Int64(0)) { sum, suffix in
            let attrs = try? fm.attributesOfItem(atPath: fileURL.path + suffix)
            return sum + ((attrs?[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }

    /// Empties memory and disk (waits for the disk work so `sizeOnDisk` is current afterwards).
    public func clearAll() {
        lock.lock(); memory = [:]; memoryBytes = 0; lock.unlock()
        queue.sync {
            guard let db = writeDB else { return }
            Self.exec(db, "DELETE FROM cache")
            Self.exec(db, "PRAGMA wal_checkpoint(TRUNCATE)")
            Self.exec(db, "VACUUM")
        }
    }

    /// Waits until queued writes are on disk.
    public func flush() { queue.sync {} }

    /// Drops the in-memory layer (tests, memory pressure).
    public func purgeMemory() { lock.lock(); memory = [:]; memoryBytes = 0; lock.unlock() }

    // MARK: - Internals

    private func data(key: String) -> Data? {
        lock.lock()
        if var e = memory[key] {
            tick += 1; e.tick = tick; memory[key] = e
            lock.unlock()
            return e.data
        }
        lock.unlock()
        var found: (Data, Double)?
        readLock.lock()
        if let db = readDB {
            Self.run(db, "SELECT data, updated FROM cache WHERE key = ?", bind: { Self.bind($0, 1, key) }) { st in
                let n = Int(sqlite3_column_bytes(st, 0))
                let d = n > 0 ? Data(bytes: sqlite3_column_blob(st, 0), count: n) : Data()
                found = (d, sqlite3_column_double(st, 1))
            }
        }
        readLock.unlock()
        guard let found else { return nil }
        remember(key, found.0, updated: found.1)
        return found.0
    }

    private func remember(_ key: String, _ data: Data, updated: Double) {
        lock.lock(); defer { lock.unlock() }
        tick += 1
        if let old = memory[key] { memoryBytes -= old.data.count }
        memory[key] = Entry(data: data, updated: updated, tick: tick)
        memoryBytes += data.count
        guard memoryBytes > memoryLimit else { return }
        // Evict least recently used until under 80% of the limit.
        let order = memory.sorted { $0.value.tick < $1.value.tick }
        for (k, e) in order where memoryBytes > memoryLimit * 8 / 10 && k != key {
            memory[k] = nil
            memoryBytes -= e.data.count
        }
    }

    // MARK: - SQLite helpers

    nonisolated(unsafe) static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private static func open(_ url: URL, readOnly: Bool) -> OpaquePointer? {
        var db: OpaquePointer?
        let flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK else {
            Log.error("cache", "open \(url.lastPathComponent) failed: \(db.map { String(cString: sqlite3_errmsg($0)) } ?? "?")")
            sqlite3_close_v2(db)
            return nil
        }
        sqlite3_busy_timeout(db, 2000)
        return db
    }

    private static func exec(_ db: OpaquePointer, _ sql: String) {
        if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
            Log.warn("cache", "\(sql.prefix(40)): \(String(cString: sqlite3_errmsg(db)))")
        }
    }

    private static func bind(_ st: OpaquePointer?, _ i: Int32, _ s: String) {
        sqlite3_bind_text(st, i, s, -1, transient)
    }

    /// Prepares, binds, steps through rows (calling `row` for each), finalises.
    private static func run(_ db: OpaquePointer, _ sql: String, bind: (OpaquePointer?) -> Void, row: ((OpaquePointer?) -> Void)? = nil) {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else {
            Log.warn("cache", "prepare failed: \(String(cString: sqlite3_errmsg(db)))")
            return
        }
        defer { sqlite3_finalize(st) }
        bind(st)
        while true {
            let rc = sqlite3_step(st)
            if rc == SQLITE_ROW { row?(st); continue }
            if rc != SQLITE_DONE { Log.warn("cache", "step failed: \(String(cString: sqlite3_errmsg(db)))") }
            break
        }
    }

    private static func run(_ db: OpaquePointer, _ sql: String, _ bind: (OpaquePointer?) -> Void) {
        run(db, sql, bind: bind, row: nil)
    }
}
