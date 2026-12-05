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

    /// Stores the token (keychain, ≤ 8 s) and the server entry. Call off the main thread.
    public func add(_ server: EmbyServer, token: String) throws {
        var s = server
        let old = servers.first { $0.id == s.id }?.tokenRef
        s.tokenRef = "\(s.id)#\(UUID().uuidString.prefix(8))"
        switch Keychain.set(token, account: s.tokenRef!, timeout: 8) {
        case nil: throw EmbyError("钥匙串没有响应（屏幕锁定时钥匙串可能被锁），请解锁后重试")
        case false?: throw EmbyError("写入钥匙串失败")
        default: break
        }
        servers.removeAll { $0.id == s.id }
        servers.insert(s, at: 0)
        save()
        if let o = old { DispatchQueue.global(qos: .background).async { Keychain.delete(account: o) } }  // best effort; may wait on a prompt
    }

    public func remove(_ s: EmbyServer) {
        if let r = s.tokenRef { DispatchQueue.global(qos: .background).async { Keychain.delete(account: r) } }
        servers.removeAll { $0.id == s.id }
        save()
    }

    private func save() { try? JSONEncoder().encode(servers).write(to: file, options: .atomic) }

    public enum TokenState { case ok(EmbyClient), missing, waitingForPermission }

    /// Never blocks longer than `timeout` (a keychain permission prompt may be pending).
    public func client(for s: EmbyServer, timeout: TimeInterval = 3) -> TokenState {
        guard let ref = s.tokenRef else { return .missing }
        let r = Keychain.get(account: ref, timeout: timeout)
        if r.timedOut { return .waitingForPermission }
        guard let t = r.value else { return .missing }
        return .ok(EmbyClient(server: s, token: t))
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
