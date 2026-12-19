import Foundation
import Observation
import ArohaCore
import ArohaPluginSDK

/// Bangumi (bgm.tv), v1 `ArohaBangumi`: the personal access token in `bangumi_token` (0600), the 在看 list, the score and
/// progress of a series, and an episode marked 看过 once it is watched — through a persisted retry queue, so a mark made
/// while offline or while bgm.tv is down still lands later.
@MainActor @Observable
final class BangumiStore {
    static let pluginId = "aroha.bangumi"
    static let shared = BangumiStore()

    /// Last account that checked out, from disk (`bangumi_user.json`), so a Bangumi outage doesn't read as signed out.
    var user: String?
    var nickname: String?
    var userError: String?
    var checking = false
    /// The 在看 list, from disk at once (`watching_cache.json`, fallback `bangumi_watching.json`) until a fresh one comes.
    var watching: [BangumiSubject] = []
    var loadingWatching = false
    var watchingError: String?
    var lastSync: String?
    /// Marks waiting to be sent (offline, bgm.tv down).
    private(set) var pending: [PendingMark] = []

    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var synced = Set<String>()
    @ObservationIgnored private var flushing = false
    @ObservationIgnored private var mapCache: [String: Int]?
    @ObservationIgnored private(set) var mapGeneration = 0
    @ObservationIgnored private(set) var lastWatchingFetch: Date = .distantPast

    /// The token file, read once (rewritten only by `updateToken` / `disconnect`).
    @ObservationIgnored private var tokenCache: String??
    var token: String? {
        if let t = tokenCache { return t }
        let t = CommunityFiles.readSecret("bangumi_token")
        tokenCache = .some(t)
        return t
    }
    var connected: Bool { user != nil }
    var api: BangumiAPI { BangumiAPI(token: token) }

    private init() {}

    /// Reads the disk caches once synchronously (lightweight fallback).
    func loadFromDisk() {
        guard !loaded else { return }
        loaded = true
        if token != nil, let u = CommunityFiles.read(SavedUser.self, "bangumi_user.json") {
            user = u.user
            nickname = u.nickname
        }
        watching = Self.cachedWatching()
        pending = CommunityFiles.read([PendingMark].self, Self.pendingFile) ?? []
        if mapCache == nil {
            mapCache = CommunityFiles.read([String: Int].self, "bangumi_map.json") ?? [:]
        }
    }

    /// Reads disk caches off `@MainActor` so opening 追番 never stalls the UI thread.
    func loadFromDiskAsync() async {
        guard !loaded else { return }
        let snap = await Task.detached(priority: .userInitiated) { () -> (String?, SavedUser?, [BangumiSubject], [PendingMark], [String: Int]) in
            let tok = CommunityFiles.readSecret("bangumi_token")
            let u = tok != nil ? CommunityFiles.read(SavedUser.self, "bangumi_user.json") : nil
            let w = Self.cachedWatchingOffMain()
            let p = CommunityFiles.read([PendingMark].self, Self.pendingFile) ?? []
            let m = CommunityFiles.read([String: Int].self, "bangumi_map.json") ?? [:]
            return (tok, u, w, p, m)
        }.value
        guard !loaded else { return }
        loaded = true
        tokenCache = .some(snap.0)
        if let u = snap.1 {
            user = u.user
            nickname = u.nickname
        }
        watching = snap.2
        pending = snap.3
        mapCache = snap.4
        mapGeneration &+= 1
    }

    // MARK: Account

    func refreshUser() async {
        guard token != nil else { user = nil; userError = nil; return }
        checking = true
        defer { checking = false }
        switch await api.me() {
        case .ok(let me):
            user = me.username
            nickname = me.nickname
            userError = nil
            Self.saveUser(user, nickname)
        case .unauthorized:
            user = nil
            userError = "令牌无效或已过期，请重新生成"
            Self.saveUser(nil, nil)
        case .http(let code):
            // 5xx (Cloudflare 502/520/522/523/524 when bgm.tv's own server is down): keep the account as it was.
            userError = code >= 500 ? "Bangumi 服务器暂时故障（HTTP \(code)），不是本机网络问题，稍后再试" : "Bangumi 返回 HTTP \(code)"
        case .offline(let message, let timedOut):
            // Timeout / offline: also keep the account; the token is not the problem.
            userError = timedOut ? "Bangumi 服务器无响应（多为其源站故障），稍后再试" : "连不上 Bangumi：\(message)"
        }
    }

    private struct SavedUser: Codable, Sendable { var user: String?; var nickname: String? }
    private static func saveUser(_ u: String?, _ n: String?) {
        if let u { CommunityFiles.write(SavedUser(user: u, nickname: n), "bangumi_user.json") } else { CommunityFiles.remove("bangumi_user.json") }
    }

    /// Saves the token and checks it; nil on success, else what went wrong.
    func updateToken(_ t: String) async -> String? {
        tokenCache = nil
        do { try CommunityFiles.writeSecret("bangumi_token", t.trimmingCharacters(in: .whitespacesAndNewlines)) } catch {
            return error.localizedDescription
        }
        user = nil  // a new token must check out itself, not ride on the cached account
        nickname = nil
        await refreshUser()
        if user != nil {
            await loadWatching()
            await flushPending()
        }
        return userError
    }

    func disconnect() {
        try? CommunityFiles.writeSecret("bangumi_token", nil)
        tokenCache = nil
        Self.saveUser(nil, nil)
        user = nil
        nickname = nil
        watching = []
        CommunityFiles.remove("watching_cache.json")
        CommunityFiles.remove("bangumi_watching.json")
    }

    // MARK: 在看

    private struct WatchingCacheEnvelope: Codable, Sendable { var updatedAt: Date; var subjects: [BangumiSubject] }
    private nonisolated static let maxCachedWatching = 500

    private static func cachedWatching() -> [BangumiSubject] {
        cachedWatchingOffMain()
    }

    private nonisolated static func cachedWatchingOffMain() -> [BangumiSubject] {
        if let env = CommunityFiles.read(WatchingCacheEnvelope.self, "watching_cache.json") {
            return Array(env.subjects.prefix(maxCachedWatching))
        }
        if let list = CommunityFiles.read([BangumiSubject].self, "watching_cache.json") { return Array(list.prefix(maxCachedWatching)) }
        if let list = CommunityFiles.read([BangumiSubject].self, "bangumi_watching.json") {
            let bounded = Array(list.prefix(maxCachedWatching))
            CommunityFiles.write(WatchingCacheEnvelope(updatedAt: Date(), subjects: bounded), "watching_cache.json")
            return bounded
        }
        return []
    }

    private static func saveWatchingCache(_ subjects: [BangumiSubject]) {
        let bounded = Array(subjects.prefix(maxCachedWatching))
        Task.detached(priority: .utility) {
            CommunityFiles.write(WatchingCacheEnvelope(updatedAt: Date(), subjects: bounded), "watching_cache.json")
        }
    }

    /// 在看 (type 3) anime: three tries; a failure keeps the list shown and says why.
    func loadWatching(silent: Bool = false, force: Bool = false) async {
        guard !loadingWatching else { return }
        if !force, !watching.isEmpty, Date().timeIntervalSince(lastWatchingFetch) < 300 { return }
        loadingWatching = true
        defer { loadingWatching = false }
        if user == nil { await refreshUser() }
        guard let u = user else {
            if !silent || watching.isEmpty { watchingError = userError ?? "还没有连接 Bangumi" }
            return
        }
        var list: [BangumiSubject]?
        for attempt in 0..<3 {
            if let l = await api.watching(user: u) { list = l; break }
            try? await Task.sleep(for: .seconds(attempt + 1))
        }
        guard let list else {
            if !silent || watching.isEmpty { watchingError = "Bangumi 暂时连不上，显示的是上次的列表" }
            return
        }
        watchingError = nil
        watching = list
        lastWatchingFetch = Date()
        Self.saveWatchingCache(list)
    }

    /// On activation: account check, 在看 list, the library index and queued marks, quietly.
    func silentRefresh() async {
        guard token != nil else { return }
        if user == nil { await refreshUser() }
        guard connected else { return }
        async let w: Void = loadWatching(silent: !watching.isEmpty)
        async let idx: Void = BangumiLibraryIndex.shared.refresh()
        _ = await (w, idx)
        await flushPending()
    }

    // MARK: Series ↔ subject (`bangumi_map.json`: "<seriesId>#<season>" → subject id, v1 compatible)

    func loadMap() -> [String: Int] {
        if let mapCache { return mapCache }
        let loaded = CommunityFiles.read([String: Int].self, "bangumi_map.json") ?? [:]
        mapCache = loaded
        return loaded
    }

    func saveMap(_ m: [String: Int]) {
        mapCache = m
        mapGeneration &+= 1
        Task.detached(priority: .utility) {
            CommunityFiles.write(m, "bangumi_map.json")
        }
    }

    /// Library series (+ season) → Bangumi subject: a saved match, the server's own Bangumi id, else a scored search.
    func subject(_ s: BangumiSeriesRef, episode: Int?) async -> Int? {
        let key = "\(s.seriesId)#\(s.season)"
        if let id = loadMap()[key] { return id }
        if s.season <= 1, let b = s.bangumiId, let id = Int(b) { return id }
        guard let id = await api.searchSubject(series: s.series, original: s.original, season: s.season, year: s.year, episode: episode) else {
            return nil
        }
        var m = loadMap()
        m[key] = id
        saveMap(m)
        return id
    }

    func info(_ s: BangumiSeriesRef) async -> BangumiSeriesInfo? {
        guard let sid = await subject(s, episode: nil) else { return nil }
        if token != nil, user == nil { await refreshUser() }
        return await api.info(subject: sid, user: user)
    }

    // MARK: Marking 看过 (with a retry queue)

    struct PendingMark: Codable, Hashable, Identifiable, Sendable {
        var ref: BangumiSeriesRef
        var episode: Int
        var added: Date
        var attempts: Int
        var id: String { "\(ref.seriesId)#\(ref.season)#\(episode)" }
    }

    private nonisolated static let pendingFile = "bangumi_pending_marks.json"
    private func savePending() { CommunityFiles.write(pending, Self.pendingFile) }

    /// Queues the episode and sends it now; whatever can't go now stays queued and is retried.
    func markWatched(_ ref: BangumiSeriesRef, episode: Int) async -> String {
        guard token != nil else { return "没有 Bangumi 令牌" }
        let tag = "\(ref.seriesId)#\(ref.season)#\(episode)"
        if synced.contains(tag) { return "已同步过" }
        if !pending.contains(where: { $0.id == tag }) {
            pending.append(PendingMark(ref: ref, episode: episode, added: Date(), attempts: 0))
            savePending()
        }
        await flushPending()
        return lastSync ?? ""
    }

    /// Sends every queued mark once; permanent failures (no such subject / episode) leave the queue, the rest stay.
    func flushPending() async {
        guard !flushing, token != nil, !pending.isEmpty else { return }
        flushing = true
        defer { flushing = false }
        if user == nil { await refreshUser() }
        for mark in pending {
            let outcome = await send(mark)
            if let i = pending.firstIndex(where: { $0.id == mark.id }) {
                switch outcome {
                case .done, .drop: pending.remove(at: i)
                case .retry: pending[i].attempts += 1
                    // A week of failures: give up on it.
                    if Date().timeIntervalSince(pending[i].added) > 7 * 86400 { pending.remove(at: i) }
                }
            }
            savePending()
        }
        if pending.isEmpty { await loadWatching(silent: true) }
    }

    private enum SendOutcome { case done, drop, retry }

    private func send(_ mark: PendingMark) async -> SendOutcome {
        let ref = mark.ref, episode = mark.episode
        let title = "\(ref.series) 第 \(episode) 话"
        // Unknown subject: retry only when bgm.tv couldn't be asked (search returning nothing is final).
        guard let sid = await subject(ref, episode: episode) else {
            if case .ok = await api.me() {
                lastSync = "Bangumi 上没找到「\(ref.series)」"
                return .drop
            }
            lastSync = "\(title)：Bangumi 暂时连不上，稍后自动重试"
            return .retry
        }
        guard let eid = await api.episodeId(subject: sid, episode: episode) else {
            if case .ok = await api.me() {
                lastSync = "\(title)：Bangumi 上没有对应剧集"
                return .drop
            }
            lastSync = "\(title)：Bangumi 暂时连不上，稍后自动重试"
            return .retry
        }
        switch await api.markEpisode(subject: sid, episodeId: eid, user: user) {
        case .done:
            synced.insert(mark.id)
            lastSync = "\(title) 已同步到 Bangumi"
            Log.info("bangumi", "marked \(sid) ep \(episode)")
            return .done
        case .failed(let code):
            lastSync = "\(title) 同步失败（HTTP \(code)）"
            // 401: token gone — keep it for after reconnecting; 5xx / 429: later. Other 4xx won't get better.
            return code == 401 || code == 429 || code >= 500 ? .retry : .drop
        case .offline:
            lastSync = "\(title)：连不上 Bangumi，稍后自动重试"
            return .retry
        }
    }

    /// Marks one episode directly (detail page grid).
    func toggleEpisode(subject sid: Int, episode: BangumiEpisode) async -> Bool {
        let type = episode.watched ? 0 : 2
        guard let (_, code) = try? await api.request("/v0/users/-/collections/-/episodes/\(episode.id)", method: "PUT", body: ["type": type])
        else { return false }
        return (200..<300).contains(code)
    }
}

/// What Bangumi matching needs to know about a library series (and season).
struct BangumiSeriesRef: Codable, Hashable, Sendable {
    var serverId: String
    var seriesId: String
    var series: String
    var original: String?
    var season: Int
    var year: Int?
    /// The server's Bangumi provider id of the series, when it has one.
    var bangumiId: String?
}

/// Detail-page state shared by the badge and the section: the season picked for a series, and loaded infos (one
/// request per series and season, whichever view asks first).
@MainActor @Observable
final class BangumiDetailState {
    static let shared = BangumiDetailState()
    var season: [String: Int] = [:]
    @ObservationIgnored private var infos: [String: Task<BangumiSeriesInfo?, Never>] = [:]

    func info(_ ref: BangumiSeriesRef, refresh: Bool = false) async -> BangumiSeriesInfo? {
        let key = "\(ref.serverId)/\(ref.seriesId)#\(ref.season)"
        if !refresh, let t = infos[key] { return await t.value }
        let t = Task { @MainActor in await BangumiStore.shared.info(ref) }
        infos[key] = t
        let v = await t.value
        if v == nil { infos[key] = nil }
        return v
    }
}
