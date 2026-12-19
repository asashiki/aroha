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
    private var generation: UInt64 = 0
    private var removalEpoch: UInt64 = 0
    private var pendingRemovedPrefixes: [(id: UInt64, prefix: String)] = []
    private let memoryLimit: Int

    public let fileURL: URL
    private let queue = DispatchQueue(label: "win.aroha.cache", qos: .utility)
    private let readQueue = DispatchQueue(label: "win.aroha.cache.read", qos: .userInitiated)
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
        readLock.lock()
        sqlite3_close_v2(readDB)
        readDB = nil
        readLock.unlock()
        sqlite3_close_v2(writeDB)
        writeDB = nil
    }

    // MARK: - Public API

    public func value<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = data(key: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// Non-blocking cache read: checks in-memory cache synchronously first, then runs SQLite + JSON decoding off the
    /// caller's actor on a background queue on memory miss so `@MainActor` never stalls.
    public func valueAsync<T: Decodable & Sendable>(_ type: T.Type, key: String) async -> T? {
        switch memoryLookup(key: key) {
        case .hit(let data):
            return try? JSONDecoder().decode(T.self, from: data)
        case .removed:
            return nil
        case .miss:
            return await withCheckedContinuation { cont in
                readQueue.async {
                    let decoded = self.data(key: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
                    cont.resume(returning: decoded)
                }
            }
        }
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
        if let mem = memory[key]?.updated {
            lock.unlock()
            return Date().timeIntervalSince1970 - mem
        }
        if pendingRemovedPrefixes.contains(where: { key.hasPrefix($0.prefix) }) {
            lock.unlock()
            return nil
        }
        lock.unlock()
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
        for k in Array(memory.keys) where k.hasPrefix(prefix) {
            if let old = memory.removeValue(forKey: k) { memoryBytes -= old.data.count }
        }
        generation &+= 1
        removalEpoch &+= 1
        let pendingId = removalEpoch
        pendingRemovedPrefixes.append((id: pendingId, prefix: prefix))
        lock.unlock()
        queue.async { [weak self] in
            defer { self?.finishPendingRemoval(pendingId) }
            guard let db = self?.writeDB else { return }
            if prefix.isEmpty {
                Self.exec(db, "DELETE FROM cache")
            } else if let upper = Self.prefixUpperBound(prefix) {
                Self.run(db, "DELETE FROM cache WHERE key >= ? AND key < ?") { st in
                    Self.bind(st, 1, prefix)
                    Self.bind(st, 2, upper)
                }
            } else {
                Self.run(db, "DELETE FROM cache WHERE key >= ?") { st in
                    Self.bind(st, 1, prefix)
                }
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
        lock.lock()
        memory = [:]
        memoryBytes = 0
        generation &+= 1
        removalEpoch &+= 1
        let pendingId = removalEpoch
        pendingRemovedPrefixes.append((id: pendingId, prefix: ""))
        lock.unlock()
        defer { finishPendingRemoval(pendingId) }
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
    public func purgeMemory() {
        lock.lock()
        memory = [:]
        memoryBytes = 0
        generation &+= 1
        lock.unlock()
    }

    // MARK: - Internals

    private func finishPendingRemoval(_ id: UInt64) {
        lock.lock()
        pendingRemovedPrefixes.removeAll { $0.id == id }
        lock.unlock()
    }

    /// Exclusive upper bound for UTF-8 / Unicode-scalar range queries (`key >= prefix AND key < upper`).
    static func prefixUpperBound(_ prefix: String) -> String? {
        var scalars = Array(prefix.unicodeScalars)
        while let last = scalars.popLast() {
            let nextValue: UInt32
            if last.value == 0xD7FF {
                nextValue = 0xE000
            } else if last.value < 0x10FFFF {
                nextValue = last.value + 1
            } else {
                continue
            }
            if let nextScalar = Unicode.Scalar(nextValue) {
                scalars.append(nextScalar)
                return String(String.UnicodeScalarView(scalars))
            }
        }
        return nil
    }

    private enum MemoryLookup {
        case hit(Data)
        case removed
        case miss
    }

    private func memoryLookup(key: String) -> MemoryLookup {
        lock.lock()
        defer { lock.unlock() }
        if var e = memory[key] {
            tick += 1; e.tick = tick; memory[key] = e
            return .hit(e.data)
        }
        if pendingRemovedPrefixes.contains(where: { key.hasPrefix($0.prefix) }) {
            return .removed
        }
        return .miss
    }

    private func data(key: String) -> Data? {
        lock.lock()
        if var e = memory[key] {
            tick += 1; e.tick = tick; memory[key] = e
            lock.unlock()
            return e.data
        }
        if pendingRemovedPrefixes.contains(where: { key.hasPrefix($0.prefix) }) {
            lock.unlock()
            return nil
        }
        let readGen = generation
        let readRem = removalEpoch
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

        lock.lock()
        defer { lock.unlock() }
        if var fresh = memory[key] {
            tick += 1; fresh.tick = tick; memory[key] = fresh
            return fresh.data
        }
        if removalEpoch != readRem || pendingRemovedPrefixes.contains(where: { key.hasPrefix($0.prefix) }) {
            return nil
        }
        if generation == readGen {
            rememberLocked(key, found.0, updated: found.1)
        }
        return found.0
    }

    private func remember(_ key: String, _ data: Data, updated: Double) {
        lock.lock(); defer { lock.unlock() }
        generation &+= 1
        rememberLocked(key, data, updated: updated)
    }

    private func rememberLocked(_ key: String, _ data: Data, updated: Double) {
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
