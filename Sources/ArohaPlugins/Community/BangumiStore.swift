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
    var pendingCount: Int { pending.filter { $0.owner == nil || $0.owner == user }.count }

    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var synced = Set<String>()
    @ObservationIgnored private var flushing = false
    @ObservationIgnored private var watchingRequest = 0
    private(set) var detailRevision = 0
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
        loadPending(CommunityFiles.read([PendingMark].self, Self.pendingFile) ?? [])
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
        loadPending(snap.3)
        mapCache = snap.4
        mapGeneration &+= 1
    }

    // MARK: Account

    func refreshUser() async {
        guard let sessionToken = token else { user = nil; userError = nil; return }
        checking = true
        defer { checking = false }
        let result = await api.me()
        guard token == sessionToken else { return }
        switch result {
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
        loadFromDisk()
        tokenCache = nil
        do { try CommunityFiles.writeSecret("bangumi_token", t.trimmingCharacters(in: .whitespacesAndNewlines)) } catch {
            return error.localizedDescription
        }
        clearSession()
        user = nil  // a new token must check out itself, not ride on the cached account
        nickname = nil
        await refreshUser()
        if user != nil {
            await loadWatching()
            await flushPending()
        }
        return userError
    }

    private func clearSession() {
        watchingRequest &+= 1
        loadingWatching = false
        lastWatchingFetch = .distantPast
        detailRevision &+= 1
        synced.removeAll()
        watching = []
        lastSync = nil
        watchingError = nil
    }

    func disconnect() {
        clearSession()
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
        guard !loadingWatching || force else { return }
        if !force, !watching.isEmpty, Date().timeIntervalSince(lastWatchingFetch) < 300 { return }
        watchingRequest &+= 1
        let request = watchingRequest
        loadingWatching = true
        defer { if request == watchingRequest { loadingWatching = false } }
        if user == nil { await refreshUser() }
        guard request == watchingRequest, !Task.isCancelled else { return }
        guard let u = user else {
            if !silent || watching.isEmpty { watchingError = userError ?? "还没有连接 Bangumi" }
            return
        }
        var list: [BangumiSubject]?
        for attempt in 0..<3 {
            guard request == watchingRequest, !Task.isCancelled else { return }
            if let l = await api.watching(user: u) { list = l; break }
            try? await Task.sleep(for: .seconds(attempt + 1))
        }
        guard request == watchingRequest, !Task.isCancelled else { return }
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

    /// Existing unqualified keys remain readable. Never apply an ambiguous legacy id
    /// to a second library whose item numbers happen to be the same.
    func mappedSubject(server: String, series: String, season: Int) -> Int? {
        let map = loadMap()
        let legacy = "\(series)#\(season)"
        if let id = map["\(server)/\(legacy)"] { return id }
        guard let id = map[legacy] ?? (season == 1 ? map[series] : nil) else { return nil }
        if ServerManager.shared.accounts.count > 1 {
            let owners = Set(BangumiLibraryIndex.shared.entries.filter { $0.id == series }.compactMap(\.serverId))
            guard owners == [server] else { return nil }
        }
        return id
    }

    @discardableResult
    func bind(server: String, series: String, season: Int, subject: Int, replacing: Bool = false) -> Bool {
        guard season > 0, subject > 0 else { return false }
        if let saved = mappedSubject(server: server, series: series, season: season), !replacing {
            return saved == subject
        }
        var map = loadMap()
        let key = "\(server)/\(series)#\(season)"
        if map[key] == subject { return true }
        map[key] = subject
        mapCache = map
        mapGeneration &+= 1
        // Only written for an actual binding, never during a grid render.
        CommunityFiles.write(map, "bangumi_map.json")
        if replacing { detailRevision &+= 1 }
        return true
    }

    /// Use a season-specific mapping or provider match first. Search may return nil:
    /// a same-title result for another season must not receive a playback mark.
    func subject(_ s: BangumiSeriesRef, episode: Int?) async -> Int? {
        guard s.season > 0 else { return nil }
        if let id = mappedSubject(server: s.serverId, series: s.seriesId, season: s.season) { return id }
        if s.season == 1 || s.seasonProvider == true, let b = s.bangumiId, let id = Int(b), id > 0 { return id }
        guard let id = await api.searchSubject(series: s.series, original: s.original, season: s.season,
                                               year: s.year, episode: episode), !Task.isCancelled else { return nil }
        guard bind(server: s.serverId, series: s.seriesId, season: s.season, subject: id) else { return nil }
        return id
    }

    func info(_ s: BangumiSeriesRef) async -> BangumiSeriesInfo? {
        guard let sid = await subject(s, episode: nil) else { return nil }
        if token != nil, user == nil { await refreshUser() }
        if let info = await api.info(subject: sid, user: user) { return info }
        guard let cached = watching.first(where: { $0.id == sid }) else { return nil }
        return BangumiSeriesInfo(subject: sid, title: cached.display, score: cached.score, rank: nil,
                                 eps: cached.eps, watched: cached.watched, status: "在看 · 缓存")
    }

    // MARK: Marking 看过 (with a retry queue)

    struct PendingMark: Codable, Hashable, Identifiable, Sendable {
        var ref: BangumiSeriesRef
        var episode: Int
        var added: Date
        var attempts: Int
        var owner: String? = nil
        var submittedEpisodeId: Int? = nil
        var id: String { "\(ref.serverId)/\(ref.seriesId)#\(ref.season)#\(episode)" }
    }

    private nonisolated static let pendingFile = "bangumi_pending_marks.json"
    private func savePending() { CommunityFiles.write(pending, Self.pendingFile) }

    private func loadPending(_ marks: [PendingMark]) {
        pending = marks
        guard let user, pending.contains(where: { $0.owner == nil }) else { return }
        // Preserve legacy queues but don't replay them into another account on reconnect.
        for i in pending.indices where pending[i].owner == nil { pending[i].owner = user }
        savePending()
    }

    func markWatched(_ ref: BangumiSeriesRef, episode: Int) async {
        guard token != nil, episode > 0 else { return }
        let mark = PendingMark(ref: ref, episode: episode, added: Date(), attempts: 0, owner: user)
        guard !synced.contains(mark.id) else { return }
        if !pending.contains(where: { $0.id == mark.id && ($0.owner == nil || $0.owner == user) }) {
            pending.append(mark)
            savePending()
        }
        await flushPending()
    }

    /// Drain new arrivals too, but don't spin on a failed mark. Feedback is per mark,
    /// not the last line written by another episode while this request was suspended.
    func flushPending() async {
        guard !flushing, let sessionToken = token, !pending.isEmpty else { return }
        flushing = true
        if user == nil { await refreshUser() }
        var attempted = Set<String>()
        var changed = false
        while !Task.isCancelled, sessionToken == token, let mark = pending.first(where: {
            !attempted.contains($0.id) && ($0.owner == nil || $0.owner == user)
        }) {
            attempted.insert(mark.id)
            let outcome = await send(mark)
            guard !Task.isCancelled, sessionToken == token else { break }
            guard let i = pending.firstIndex(of: mark) else { continue }
            switch outcome {
            case .done:
                synced.insert(mark.id)
                pending.remove(at: i)
                detailRevision &+= 1
                changed = true
            case .drop:
                pending.remove(at: i)
            case .retry, .submitted:
                pending[i].attempts += 1
                if case .submitted(let eid) = outcome { pending[i].submittedEpisodeId = eid }
                if pending[i].owner == nil { pending[i].owner = user }
            }
            if let line = lastSync, mark.attempts == 0 || outcome == .done || outcome == .drop {
                PluginHost.shared.toast = line
            }
            savePending()
        }
        flushing = false
        if changed, sessionToken == token { await loadWatching(silent: true, force: true) }
    }

    private enum SendOutcome: Equatable { case done, drop, retry, submitted(Int) }

    private func send(_ mark: PendingMark) async -> SendOutcome {
        let ref = mark.ref, episode = mark.episode
        let title = "\(ref.series) S\(ref.season)E\(episode)"
        guard let owner = user, let sessionToken = token else {
            lastSync = "\(title) 待同步，请检查 Bangumi 连接"
            return .retry
        }
        guard let sid = await subject(ref, episode: episode) else {
            lastSync = "\(title) 待同步，暂时无法确认条目，请检查网络或校正匹配"
            return .retry
        }
        let client = api
        guard let eid = await client.episodeId(subject: sid, episode: episode) else {
            lastSync = "\(title) 待同步，暂时无法确认对应剧集"
            return .retry
        }
        if mark.attempts > 0, await client.watched(subject: sid, episodeId: eid) == true {
            lastSync = "\(title) 已同步到 Bangumi"
            return .done
        }
        if mark.submittedEpisodeId == eid {
            lastSync = "\(title) 已提交，等待 Bangumi 确认"
            return .retry
        }
        guard !Task.isCancelled, owner == user, sessionToken == token,
              mappedSubject(server: ref.serverId, series: ref.seriesId, season: ref.season).map({ $0 == sid }) ?? true
        else { lastSync = "\(title) 待重新确认匹配"; return .retry }
        switch await client.markEpisode(subject: sid, episodeId: eid, user: owner) {
        case .done:
            lastSync = "\(title) 已同步到 Bangumi"
            Log.info("bangumi", "marked \(sid) ep \(episode)")
            return .done
        case .failed(let code):
            let retry = code == 401 || code == 429 || code >= 500
            lastSync = "\(title) \(retry ? "待同步" : "同步失败")（HTTP \(code)）"
            // 401: token gone — keep it for after reconnecting; 5xx / 429: later. Other 4xx won't get better.
            return retry ? .retry : .drop
        case .offline:
            lastSync = "\(title) 待同步，连上 Bangumi 后自动重试"
            return .retry
        case .unconfirmed:
            lastSync = "\(title) 已提交，等待 Bangumi 确认"
            return .submitted(eid)
        }
    }

    /// Marks one episode directly (detail page grid).
    func toggleEpisode(subject sid: Int, episode: BangumiEpisode, ref: BangumiSeriesRef) async -> Bool {
        guard mappedSubject(server: ref.serverId, series: ref.seriesId, season: ref.season).map({ $0 == sid }) ?? true
        else { return false }
        let type = episode.watched ? 0 : 2
        guard let (_, code) = try? await api.request("/v0/users/-/collections/-/episodes/\(episode.id)", method: "PUT", body: ["type": type])
        else { return false }
        guard (200..<300).contains(code) else { return false }
        let tag = PendingMark(ref: ref, episode: episode.ep, added: Date(), attempts: 0).id
        pending.removeAll { $0.id == tag && ($0.owner == nil || $0.owner == user) }
        savePending()
        if episode.watched { synced.remove(tag) } else { synced.insert(tag) }
        detailRevision &+= 1
        await loadWatching(silent: true, force: true)
        return true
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
    // Absent for older persisted marks, which carried only a series-level ID.
    var seasonProvider: Bool? = nil
}
