import Foundation
import ArohaKit

/// Connected servers (non-secret part in servers.json, tokens in the Keychain) and per-server stores.
public final class ServerRegistry: @unchecked Sendable {
    public static let shared = ServerRegistry()
    private var file: URL { ArohaPaths.support.appendingPathComponent("servers.json") }

    public private(set) var servers: [EmbyServer] = []

    init() {
        if let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode([EmbyServer].self, from: d) { servers = s }
    }

    public func add(_ s: EmbyServer, token: String) {
        _ = Keychain.set(token, account: s.id)
        servers.removeAll { $0.id == s.id }
        servers.insert(s, at: 0)
        save()
    }

    public func remove(_ s: EmbyServer) {
        Keychain.delete(account: s.id)
        servers.removeAll { $0.id == s.id }
        save()
    }

    private func save() { try? JSONEncoder().encode(servers).write(to: file, options: .atomic) }

    public func client(for s: EmbyServer) -> EmbyClient? {
        guard let t = Keychain.get(account: s.id) else { return nil }
        return EmbyClient(server: s, token: t)
    }

    private var stores: [String: LibraryStore] = [:]
    private let lock = NSLock()
    public func store(for s: EmbyServer) -> LibraryStore {
        lock.lock(); defer { lock.unlock() }
        if let st = stores[s.id] { return st }
        let safe = s.id.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        let st = LibraryStore(path: ArohaPaths.libraries.appendingPathComponent("\(safe).sqlite").path)
        stores[s.id] = st
        return st
    }
}

/// Image cache on disk keyed by host-less path + tag + size class (tag change = new image).
public final class ImageCache: @unchecked Sendable {
    public static let shared = ImageCache()
    private let mem = NSCache<NSString, NSData>()

    public func cached(_ ref: ImageRef) -> Data? {
        let k = ref.cacheKey as NSString
        if let d = mem.object(forKey: k) { return d as Data }
        let f = ArohaPaths.images.appendingPathComponent(ref.cacheKey + ".img")
        if let d = try? Data(contentsOf: f) { mem.setObject(d as NSData, forKey: k); return d }
        return nil
    }

    public func load(_ ref: ImageRef, client: EmbyClient?) async -> Data? {
        if let d = cached(ref) { return d }
        guard let c = client, let d = try? await c.imageData(ref) else { return nil }
        mem.setObject(d as NSData, forKey: ref.cacheKey as NSString)
        try? d.write(to: ArohaPaths.images.appendingPathComponent(ref.cacheKey + ".img"), options: .atomic)
        return d
    }
}
