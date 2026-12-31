import Foundation
import Observation
import ArohaCore

/// Persistent Home state across sidebar switches:
/// - Cached sections render immediately (<16ms, zero skeleton/spinner) when returning to 首页.
/// - Disk cache hydration runs off `@MainActor` via `MediaCache.shared.valueAsync`.
/// - Observes `aroha.playbackDidStop` globally so Continue Watching stays fresh even when playback stops from Detail.
@MainActor @Observable
public final class HomeModel {
    public static let shared = HomeModel()

    public struct ServerHome {
        public internal(set) var sections: [HomeSection] = []
        public internal(set) var loaded = false
        public internal(set) var loading = false
        public internal(set) var error: String?
    }
    public private(set) var servers: [String: ServerHome] = [:]
    /// True only during an explicit user-triggered refresh (`⌘R`) or initial load with no cached data.
    public private(set) var showingRefreshIndicator = false

    @ObservationIgnored private var lastFetchedAt: Date?
    @ObservationIgnored private var lastHandledRefreshTick = 0
    @ObservationIgnored private var activeFetchTask: Task<Void, Never>?
    @ObservationIgnored private var stopObserver: NSObjectProtocol?
    @ObservationIgnored private var fetchGeneration = 0
    @ObservationIgnored private var retrying: Set<String> = []

    private static let staleInterval: TimeInterval = 30

    private init() {
        stopObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("aroha.playbackDidStop"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.triggerLoad(force: true, silent: true)
            }
        }
    }

    public func triggerLoad(force: Bool, silent: Bool = false) {
        activeFetchTask?.cancel()
        activeFetchTask = Task { [weak self] in
            await self?.load(force: force, silent: silent)
        }
    }

    public func loadIfNeeded(refreshTick: Int) async {
        let force = refreshTick != lastHandledRefreshTick
        lastHandledRefreshTick = refreshTick
        await load(force: force, silent: everLoaded && !force)
    }

    public func load(force: Bool, silent: Bool = false) async {
        // A view's initial load can still be in flight when playback reports a stop.
        // Its older snapshots must not overwrite the forced refresh or the disk cache.
        if force { fetchGeneration &+= 1 }
        let generation = fetchGeneration
        let accounts = ServerManager.shared.accounts
        let validIds = Set(accounts.map(\.id))

        // Drop removed servers.
        for id in servers.keys where !validIds.contains(id) {
            servers[id] = nil
        }

        // Hydrate any uncached servers asynchronously off @MainActor.
        let unhydrated = accounts.filter { servers[$0.id] == nil }
        if !unhydrated.isEmpty {
            await withTaskGroup(of: (String, [HomeSection]?).self) { group in
                for a in unhydrated {
                    let id = a.id
                    group.addTask {
                        let cached = await MediaCache.shared.valueAsync([HomeSection].self, key: "\(id)/home")
                        return (id, cached)
                    }
                }
                for await (id, cached) in group {
                    guard generation == fetchGeneration, servers[id] == nil else { continue }
                    var home = ServerHome()
                    if let cached {
                        home.sections = cached
                        home.loaded = true
                    }
                    servers[id] = home
                }
            }
        }

        guard !Task.isCancelled, generation == fetchGeneration else { return }

        // If we already have fresh data and this isn't a forced refresh, return immediately with zero flicker.
        let hasUnloadedServer = accounts.contains { servers[$0.id]?.loaded != true }
        if !force, !hasUnloadedServer, let last = lastFetchedAt, Date().timeIntervalSince(last) < Self.staleInterval {
            return
        }

        let shouldIndicate = !silent && (force || !everLoaded)
        if shouldIndicate { showingRefreshIndicator = true }
        defer { if shouldIndicate { showingRefreshIndicator = false } }

        await withTaskGroup(of: Void.self) { group in
            for a in accounts {
                let id = a.id
                let isSilent = silent || servers[id]?.loaded == true
                group.addTask { await self.fetch(id, silent: isSilent, generation: generation) }
            }
        }
        if !Task.isCancelled, generation == fetchGeneration {
            lastFetchedAt = Date()
        }
    }

    /// Retries only the failed servers. Keeps the current generation so in-flight results from the others still land.
    /// A server already being retried is left out: an older attempt timing out late would overwrite a newer success.
    public func reconnect() async {
        let failed = ServerManager.shared.accounts.map(\.id).filter { servers[$0]?.error != nil && !retrying.contains($0) }
        guard !failed.isEmpty else { return }
        retrying.formUnion(failed)
        let generation = fetchGeneration
        showingRefreshIndicator = true
        await withTaskGroup(of: String.self) { group in
            for id in failed {
                group.addTask {
                    await self.fetch(id, silent: true, generation: generation)
                    return id
                }
            }
            for await id in group { retrying.remove(id) }
        }
        if retrying.isEmpty { showingRefreshIndicator = false }
    }

    private func fetch(_ id: String, silent: Bool, generation: Int) async {
        guard generation == fetchGeneration else { return }
        guard let client = ServerManager.shared.client(id) else {
            servers[id, default: .init()].error = "未登录"
            servers[id, default: .init()].loaded = true
            return
        }
        if !silent {
            servers[id, default: .init()].loading = true
        }
        do {
            let sections = try await client.homeSections()
            guard !Task.isCancelled, generation == fetchGeneration else { return }
            servers[id, default: .init()].sections = sections
            servers[id, default: .init()].error = nil
            MediaCache.shared.store(sections, key: "\(id)/home")
            ServerManager.shared.unreachable.remove(id)
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, generation == fetchGeneration else { return }
            servers[id, default: .init()].error = error.localizedDescription
            ServerManager.shared.unreachable.insert(id)
        }
        guard generation == fetchGeneration else { return }
        servers[id, default: .init()].loading = false
        servers[id, default: .init()].loaded = true
    }

    public var anyLoading: Bool { servers.values.contains { $0.loading } }
    public var everLoaded: Bool { servers.values.contains { $0.loaded } }

    /// Continue watching across servers, newest first.
    public func merged(_ kind: HomeSection.Kind) -> [MediaItem] {
        let lists = ServerManager.shared.accounts.compactMap { servers[$0.id]?.sections.filter { $0.kind == kind }.flatMap(\.items) }
        let all = lists.flatMap { $0 }
        guard lists.count > 1 else { return all }
        return all.sorted { ($0.user.lastPlayed ?? .distantPast) > ($1.user.lastPlayed ?? .distantPast) }
    }

    public func titled(_ kind: HomeSection.Kind) -> String? {
        for a in ServerManager.shared.accounts {
            if let s = servers[a.id]?.sections.first(where: { $0.kind == kind }) { return s.title }
        }
        return nil
    }

    /// The other sections (latest per library, server custom ones), in server order.
    public func perServer() -> [(account: ServerAccount, sections: [HomeSection])] {
        ServerManager.shared.accounts.map { a in
            (a, (servers[a.id]?.sections ?? []).filter { $0.kind != .continueWatching && $0.kind != .nextUp && !$0.items.isEmpty })
        }
    }

    public static func serverSectionKey(_ serverId: String, _ sectionId: String) -> String {
        "server:\(serverId):\(sectionId)"
    }

    public static func decodeHidden(_ raw: String) -> Set<String> {
        guard !raw.isEmpty,
              let data = raw.data(using: .utf8),
              let list = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return Set(list)
    }

    public static func encodeHidden(_ set: Set<String>) -> String {
        guard !set.isEmpty,
              let data = try? JSONEncoder().encode(Array(set).sorted()),
              let str = String(data: data, encoding: .utf8)
        else { return "" }
        return str
    }
}
