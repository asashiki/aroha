import Foundation

/// CONTRACT: local persistent cache so pages open instantly (stale-while-revalidate): show `value(...)` at once, then
/// fetch fresh and `store(...)`. Keys are free-form strings; namespace them by server: "\(serverId)/home".
/// The core work package backs this with SQLite (`~/Library/Caches/Aroha/cache.sqlite`); this stub is memory-only.
public final class MediaCache: @unchecked Sendable {
    public static let shared = MediaCache()
    private let lock = NSLock()
    private var memory: [String: Data] = [:]

    public init() {}

    public func value<T: Decodable>(_ type: T.Type, key: String) -> T? {
        lock.lock(); defer { lock.unlock() }
        guard let data = memory[key] else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    public func store<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        lock.lock(); memory[key] = data; lock.unlock()
    }

    public func remove(prefix: String) {
        lock.lock(); memory = memory.filter { !$0.key.hasPrefix(prefix) }; lock.unlock()
    }

    /// Bytes on disk (Settings → 缓存).
    public var sizeOnDisk: Int64 { 0 }
    public func clearAll() { lock.lock(); memory = [:]; lock.unlock() }
}
