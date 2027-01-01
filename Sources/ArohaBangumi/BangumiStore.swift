import Foundation
import Observation
import ArohaCore
import ArohaPlayer
import ArohaPluginSDK

/// Bangumi (bgm.tv), v1 `ArohaBangumi`: the personal access token in `bangumi_token` (0600), the 在看 list, the score and
/// progress of a series, and episodes marked 看过 (or cleared) as they are in Aroha — through a persisted retry queue, so
/// a mark made while offline or while bgm.tv is down still lands later. Which subject a season is lives in `WorkStore`.
@MainActor @Observable
public final class BangumiStore {
    public static let pluginId = "aroha.bangumi"
    public static let shared = BangumiStore()

    /// Last account that checked out, from disk (`bangumi_user.json`), so a Bangumi outage doesn't read as signed out.
    public private(set) var user: String?
    public private(set) var nickname: String?
    /// The last account confirmed. Unlike `user` it outlives an expired token and a disconnect, so marks waiting for it
    /// never reach another account. nil: none ever was.
    private var lastUser: String?
    /// The token was replaced and hasn't been confirmed since: it can be anyone's.
    private var isTokenNew = false
    /// Whom new marks are for; nil until that is known.
    private var account: String? { isTokenNew ? nil : lastUser }
    public private(set) var userError: String?
    public private(set) var checking = false
    /// The 在看 list, from disk at once (`watching_cache.json`, fallback `bangumi_watching.json`) until a fresh one comes.
    public private(set) var watching: [BangumiSubject] = []
    /// `watching` is something Bangumi answered, now or earlier, so an empty one means nothing is being watched.
    public private(set) var hasWatching = false
    public private(set) var loadingWatching = false
    public private(set) var watchingError: String?
    public private(set) var lastSync: String?
    /// Marks waiting to be sent (offline, bgm.tv down).
    private(set) var pending: [PendingMark] = []
    public var pendingCount: Int { token == nil ? 0 : pending.filter(isMine).count }

    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var flushing = false
    /// Marks tried in the running flush; emptied by a correction so they get another try at once.
    @ObservationIgnored private var attempted = Set<String>()
    @ObservationIgnored private var watchingRequest = 0
    /// The load under way. It belongs to no view, and everyone who asks meanwhile waits for it.
    @ObservationIgnored private var watchingLoad: Task<Void, Never>?
    public private(set) var detailRevision = 0
    /// v1 links that name no server ("<seriesId>#<season>", "<seriesId>"); `WorkStore` reads the others itself.
    @ObservationIgnored private var legacyMap: [String: Int] = [:]
    @ObservationIgnored private(set) var legacyPlaces: [Int: [(series: String, season: Int)]] = [:]
    @ObservationIgnored private(set) var legacyGeneration = 0
    @ObservationIgnored private(set) var lastWatchingFetch: Date = .distantPast

    /// The token file, read once (rewritten only by `updateToken` / `disconnect`).
    @ObservationIgnored private var tokenCache: String??
    public var token: String? {
        if let t = tokenCache { return t }
        let t = CommunityFiles.readSecret("bangumi_token")
        tokenCache = .some(t)
        return t
    }
    public var connected: Bool { user != nil }
    public var api: BangumiAPI { BangumiAPI(token: token, web: web) }

    @ObservationIgnored private let works: WorkStore
    @ObservationIgnored private let web: URLSession
    /// A test's store leaves the files alone.
    @ObservationIgnored private let isOnDisk: Bool

    private init() { (works, web, isOnDisk) = (.shared, .shared, true) }

    /// Signed in, with these marks as if they came from the file.
    init(works: WorkStore, web: URLSession, account: String, waiting: Data) throws {
        (self.works, self.web, isOnDisk) = (works, web, false)
        loaded = true
        (tokenCache, user, lastUser) = (.some("test"), account, account)
        loadPending(try JSONDecoder().decode([PendingMark].self, from: waiting))
    }

    /// Reads the disk caches once synchronously (lightweight fallback).
    func loadFromDisk() {
        guard !loaded else { return }
        loaded = true
        restore(CommunityFiles.read(SavedUser.self, "bangumi_user.json"))
        restoreWatching(Self.cachedWatching())
        loadPending(CommunityFiles.read([PendingMark].self, Self.pendingFile) ?? [])
        setLegacy(Self.readLegacyMap())
    }

    /// Reads disk caches off `@MainActor` so opening 追番 never stalls the UI thread.
    public func loadFromDiskAsync() async {
        guard !loaded else { return }
        let snap = await Task.detached(priority: .userInitiated) { () -> (String?, SavedUser?, [BangumiSubject]?, [PendingMark], [String: Int]) in
            let tok = CommunityFiles.readSecret("bangumi_token")
            let u = CommunityFiles.read(SavedUser.self, "bangumi_user.json")
            let w = Self.cachedWatchingOffMain()
            let p = CommunityFiles.read([PendingMark].self, Self.pendingFile) ?? []
            let m = Self.readLegacyMap()
            return (tok, u, w, p, m)
        }.value
        guard !loaded else { return }
        loaded = true
        tokenCache = .some(snap.0)
        restore(snap.1)
        restoreWatching(snap.2)
        loadPending(snap.3)
        setLegacy(snap.4)
    }

    // MARK: Account

    private static let refusedToken = "令牌无效或已过期，请重新生成"

    public func refreshUser() async {
        await loadFromDiskAsync()
        guard let sessionToken = token else { user = nil; userError = nil; return }
        checking = true
        defer { checking = false }
        let result = await api.me()
        guard token == sessionToken else { return }
        switch result {
        case .ok(let me):
            user = me.username
            lastUser = me.username
            isTokenNew = false
            nickname = me.nickname
            userError = nil
            saveUser()
            claimPending()
        case .unauthorized:
            user = nil
            userError = Self.refusedToken
            saveUser()
        case .http(let code):
            // 5xx (Cloudflare 502/520/522/523/524 when bgm.tv's own server is down): keep the account as it was.
            userError = code >= 500 ? "Bangumi 服务器暂时故障（HTTP \(code)），不是本机网络问题，稍后再试" : "Bangumi 返回 HTTP \(code)"
        case .offline(let message, let timedOut):
            // Timeout / offline: also keep the account; the token is not the problem.
            userError = timedOut ? "Bangumi 服务器无响应（多为其源站故障），稍后再试" : "连不上 Bangumi：\(message)"
        }
    }

    /// `user` is absent while the token isn't confirmed; older versions ignore the last two.
    private struct SavedUser: Codable, Sendable {
        var user: String?
        var nickname: String?
        var lastUser: String?
        var isTokenNew: Bool?
    }

    private func saveUser() {
        CommunityFiles.write(SavedUser(user: user, nickname: user == nil ? nil : nickname, lastUser: lastUser,
                                       isTokenNew: isTokenNew ? true : nil), "bangumi_user.json")
    }

    private func restore(_ saved: SavedUser?) {
        lastUser = saved?.lastUser ?? saved?.user
        isTokenNew = saved?.isTokenNew ?? false
        guard token != nil else { return }
        user = saved?.user
        nickname = saved?.nickname
    }

    /// Saves the token and checks it; nil on success, else what went wrong.
    public func updateToken(_ t: String) async -> String? {
        loadFromDisk()
        let new = t.trimmingCharacters(in: .whitespacesAndNewlines), isSame = new == token
        tokenCache = nil
        do { try CommunityFiles.writeSecret("bangumi_token", new) } catch {
            return error.localizedDescription
        }
        if !isSame { isTokenNew = true }
        clearSession()
        user = nil  // a new token must check out itself, not ride on the cached account, after a relaunch either
        nickname = nil
        saveUser()
        await refreshUser()
        if user != nil {
            await loadWatching()
            await flushPending()
        }
        return userError
    }

    private func clearSession() {
        watchingRequest &+= 1
        watchingLoad?.cancel()
        watchingLoad = nil
        loadingWatching = false
        hasWatching = false
        lastWatchingFetch = .distantPast
        detailRevision &+= 1
        noted = [:]
        works.forgetBangumi()
        watching = []
        lastSync = nil
        watchingError = nil
    }

    public func disconnect() {
        loadFromDisk()
        clearSession()
        try? CommunityFiles.writeSecret("bangumi_token", nil)
        tokenCache = nil
        user = nil
        nickname = nil
        saveUser()
        watching = []
        CommunityFiles.remove("watching_cache.json")
        CommunityFiles.remove("bangumi_watching.json")
    }

    // MARK: 在看

    private struct WatchingCacheEnvelope: Codable, Sendable { var updatedAt: Date; var subjects: [BangumiSubject] }
    private nonisolated static let maxCachedWatching = 500

    private func restoreWatching(_ cached: [BangumiSubject]?) {
        watching = cached ?? []
        hasWatching = cached != nil
    }

    private static func cachedWatching() -> [BangumiSubject]? {
        cachedWatchingOffMain()
    }

    /// nil: no list was ever answered.
    private nonisolated static func cachedWatchingOffMain() -> [BangumiSubject]? {
        if let env = CommunityFiles.read(WatchingCacheEnvelope.self, "watching_cache.json") {
            return Array(env.subjects.prefix(maxCachedWatching))
        }
        // The older bare lists don't say whether an empty one was ever answered.
        if let list = CommunityFiles.read([BangumiSubject].self, "watching_cache.json"), !list.isEmpty {
            return Array(list.prefix(maxCachedWatching))
        }
        if let list = CommunityFiles.read([BangumiSubject].self, "bangumi_watching.json"), !list.isEmpty {
            let bounded = Array(list.prefix(maxCachedWatching))
            CommunityFiles.write(WatchingCacheEnvelope(updatedAt: Date(), subjects: bounded), "watching_cache.json")
            return bounded
        }
        return nil
    }

    private static func saveWatchingCache(_ subjects: [BangumiSubject]) {
        let bounded = Array(subjects.prefix(maxCachedWatching))
        Task.detached(priority: .utility) {
            CommunityFiles.write(WatchingCacheEnvelope(updatedAt: Date(), subjects: bounded), "watching_cache.json")
        }
    }

    /// 在看 (type 3) anime; a failure keeps the list shown and says why. `force` skips the five minutes a fresh list
    /// stands, never the load already under way.
    public func loadWatching(force: Bool = false) async {
        if let running = watchingLoad { return await running.value }
        if !force, Date().timeIntervalSince(lastWatchingFetch) < 300 { return }
        watchingRequest &+= 1
        let request = watchingRequest
        loadingWatching = true
        watchingError = nil
        let load = Task { await fetchWatching(request) }
        watchingLoad = load
        await load.value
    }

    /// After a mark reached Bangumi: a load already under way may have been asked before it, so that one is waited out
    /// and the list is asked for again (or the caller joins a load someone else started since).
    private func reloadWatching() async {
        await watchingLoad?.value
        await loadWatching(force: true)
    }

    private func fetchWatching(_ request: Int) async {
        defer {
            if request == watchingRequest {
                loadingWatching = false
                watchingLoad = nil
            }
        }
        if user == nil { await refreshUser() }
        guard request == watchingRequest else { return }
        guard let u = user else {
            watchingError = userError ?? "还没有连接 Bangumi"
            return
        }
        let result = await api.watching(user: u)
        guard request == watchingRequest else { return }
        switch result {
        case .ok(let list):
            watching = list
            hasWatching = true
            lastWatchingFetch = Date()
            if isOnDisk { Self.saveWatchingCache(list) }
        case .unauthorized:
            watchingError = Self.refusedToken
        case .http, .offline:
            watchingError = hasWatching ? "Bangumi 暂时连不上，显示的是上次的列表" : "加载失败，Bangumi 暂时连不上"
        }
    }

    /// The user's own choice on a detail page; nil on success, else what went wrong.
    public func collect(_ subject: Int, as kind: BangumiCollection) async -> String? {
        guard let session = token, connected else { return "还没有连接 Bangumi" }
        let outcome = await api.collect(subject: subject, as: kind)
        guard session == token else { return nil }
        switch outcome {
        case .sent:
            detailRevision &+= 1
            // The list can take half a minute, which the page doesn't wait for.
            Task { await reloadWatching() }
            return nil
        case .failed(401): return Self.refusedToken
        case .failed(let code): return "没有改成，Bangumi 返回 HTTP \(code)"
        case .unread, .offline, .outdated: return "没有改成，连不上 Bangumi"
        }
    }

    /// On activation: account check, 在看 list, the library index and queued marks, quietly.
    func silentRefresh() async {
        guard token != nil else { return }
        if user == nil { await refreshUser() }
        guard connected else { return }
        async let w: Void = loadWatching()
        async let idx: Void = BangumiLibraryIndex.shared.refresh()
        _ = await (w, idx)
        await flushPending()
    }

    // MARK: For other modules (`Watchlist`)

    var followed: [FollowedWork] {
        guard connected, token != nil else { return [] }
        return watching.map { FollowedWork(subject: $0.id, title: $0.display) }
    }

    /// Asked once per subject and launch, whatever came of it.
    @ObservationIgnored private var episodeCounts: [Int: Task<Int?, Never>] = [:]

    func episodeCount(_ subject: Int) async -> Int? {
        if let known = watching.first(where: { $0.id == subject })?.eps, known > 0 { return known }
        if let asked = episodeCounts[subject] { return await asked.value }
        let api = api
        let task = Task { await api.info(subject: subject, user: nil)?.eps }
        episodeCounts[subject] = task
        return await task.value
    }

    /// A subject off the list is fetched for its names and date.
    func locate(_ subject: Int) async -> LibraryLocation? {
        let index = BangumiLibraryIndex.shared
        // Its own task: the caller's cancellation must not cut a refresh short. The next call finds the index.
        if index.entries.isEmpty { Task { await index.refresh() } }
        var known = watching.first { $0.id == subject }
        if known == nil { known = await api.subject(subject) }
        guard let known, let copy = await copy(of: known) else { return nil }
        return LibraryLocation(serverId: copy.hit.serverId, itemId: copy.hit.series, seasonId: copy.season)
    }

    /// The first copy whose season is certain.
    func copy(of subject: BangumiSubject) async -> (hit: BangumiLibraryIndex.Hit, season: String)? {
        let index = BangumiLibraryIndex.shared
        for hit in BangumiLibraryIndex.certain(index.matches(subject)) {
            if let season = await index.season(for: hit, subject: subject) { return (hit, season.id) }
            if Task.isCancelled { break }
        }
        return nil
    }

    // MARK: Series ↔ subject (`WorkStore`; `bangumi_map.json` is only read)

    private nonisolated static func readLegacyMap() -> [String: Int] {
        (CommunityFiles.read([String: Int].self, "bangumi_map.json") ?? [:]).filter { !$0.key.contains("/") }
    }

    private func setLegacy(_ map: [String: Int]) {
        legacyMap = map
        legacyPlaces = [:]
        for (key, subject) in map {
            let parts = key.split(separator: "#")
            guard let series = parts.first.map(String.init) else { continue }
            legacyPlaces[subject, default: []].append((series, parts.count > 1 ? Int(parts[1]) ?? 1 : 1))
        }
        legacyGeneration &+= 1
    }

    /// Never apply an ambiguous legacy id to a second library whose item numbers happen to be the same.
    func legacySubject(_ place: WorkPlace) -> Int? {
        guard ItemRef.isServer(place.server), let season = place.season,
              let id = legacyMap["\(place.series)#\(season)"] ?? (season == 1 ? legacyMap[place.series] : nil) else { return nil }
        if ServerManager.shared.accounts.count(where: { !$0.kind.isLibrary }) > 1 {
            let owners = Set(BangumiLibraryIndex.shared.entries.filter { $0.id == place.series }.compactMap(\.serverId))
            guard owners == [place.server] else { return nil }
        }
        return id
    }

    private func match(_ ref: BangumiSeriesRef, episode: Int? = nil) -> WorkMatch? {
        works.match(ref.item(episode: episode))
    }

    /// The subject already linked to this season, without asking anyone.
    func savedSubject(_ ref: BangumiSeriesRef) -> Int? {
        if works.hasCorrection(ref.place) { return match(ref)?.subject }
        return match(ref)?.subject ?? legacySubject(ref.place)
    }

    @discardableResult
    private func link(_ ref: BangumiSeriesRef, subject: Int, origin: LinkOrigin, title: String? = nil,
                      episodes: ClosedRange<Int>? = nil, offset: Int = 0) -> Bool {
        works.link(ref.place, subject: subject, origin: origin, title: title, seriesTitle: ref.series,
                              seriesIDs: ref.seriesIDs ?? [:], episodes: episodes, offset: offset)
    }

    /// Opening a card from the watching list: no better than a title match, so whatever is linked already stands.
    func adopt(_ ref: BangumiSeriesRef, subject: BangumiSubject) -> Bool {
        guard ref.season > 0 else { return false }
        if let saved = savedSubject(ref) { return saved == subject.id }
        // A library leaves open what it isn't sure of, and that is for the user to decide.
        guard ItemRef.isServer(ref.serverId), !works.hasCorrection(ref.place) else { return false }
        return link(ref, subject: subject.id, origin: .title, title: subject.display)
    }

    /// The user's own choice for this season.
    public func correct(_ ref: BangumiSeriesRef, to info: BangumiSeriesInfo) async {
        guard link(ref, subject: info.subject, origin: .manual, title: info.title) else { return }
        await relinked()
    }

    public func undoCorrection(_ ref: BangumiSeriesRef) async {
        guard works.undoCorrection(ref.place) else { return }
        await relinked()
    }

    /// 不是这部: the season becomes its own work, without a subject, until corrected or undone.
    public func split(_ ref: BangumiSeriesRef) async {
        guard works.split(ref.place) != nil else { return }
        await relinked()
    }

    private func relinked() async {
        detailRevision &+= 1
        attempted.removeAll()
        await flushPending()
    }

    /// An entry that names no server is taken over once. After an undo it must not come back.
    private func takeOverLegacy(_ s: BangumiSeriesRef) {
        let store = works, place = s.place
        guard let id = legacySubject(place) else { return }
        let rows = store.work(subject: id).map { store.aliases(of: $0.id) } ?? []
        let value = "\(place.server)/\(place.series)"
        guard !rows.contains(where: { $0.namespace == .server && $0.value == value && $0.season == place.season }) else { return }
        link(s, subject: id, origin: .saved)
    }

    /// A correction, the server's own id, a saved link, a link of the same show elsewhere, the offline data, and only
    /// then a search. Search may return nil: a same-title result for another season must not receive a playback mark.
    func subject(_ s: BangumiSeriesRef, episode: Int?) async -> Int? {
        guard s.season > 0 else { return nil }
        let store = works, place = s.place
        if store.hasCorrection(place) { return match(s, episode: episode)?.subject }
        // A library has matched its files by stricter rules, and what it left open is the user's to decide.
        guard ItemRef.isServer(s.serverId) else { return match(s, episode: episode)?.subject }
        // Saved links first: when the server's id differs from one, the store keeps the saved one as a correction.
        takeOverLegacy(s)
        if s.season == 1 || s.seasonProvider == true, let id = s.bangumiId.flatMap({ Int($0) }), id > 0 {
            link(s, subject: id, origin: .server)
        }
        // A film is only ever what its server says it is.
        if s.isFilm == true { return match(s)?.subject }
        if let id = match(s, episode: episode)?.subject { return id }
        if let crosswalk = store.crosswalk, let query = WorkQuery(s.item(episode: episode)),
           let entry = await crosswalk.entry(for: query), !Task.isCancelled, !store.hasCorrection(place),
           link(s, subject: entry.subject, origin: .external, episodes: entry.episodes, offset: entry.offset),
           let id = match(s, episode: episode)?.subject { return id }
        guard let found = await api.searchSubject(series: s.series, original: s.original, season: s.season,
                                                  year: s.year, episode: episode),
              !Task.isCancelled, !store.hasCorrection(place) else { return match(s, episode: episode)?.subject }
        // Refused when that subject already belongs to a different show of the same name.
        guard link(s, subject: found.id, origin: .title, title: found.title) else { return nil }
        return match(s, episode: episode)?.subject
    }

    public func info(_ s: BangumiSeriesRef) async -> BangumiSeriesInfo? {
        guard let sid = await subject(s, episode: nil) else { return nil }
        if token != nil, user == nil { await refreshUser() }
        if let info = await api.info(subject: sid, user: user) {
            works.rename(subject: sid, title: info.title, year: info.year)
            return info
        }
        guard let cached = watching.first(where: { $0.id == sid }) else { return nil }
        return BangumiSeriesInfo(subject: sid, title: cached.display, score: cached.score, rank: nil,
                                 eps: cached.eps, watched: cached.watched, status: "在看 · 缓存")
    }

    // MARK: Chapters

    /// What one round of requests has read, so many marks of a season don't repeat them.
    private final class Pass {
        let session: String
        var listings: [Int: Listing] = [:]
        var sequels: [Int: [BangumiAPI.Sequel]] = [:]
        var refs: [WorkPlace: BangumiSeriesRef] = [:]
        var seasons: [WorkPlace: Season] = [:]
        /// Lowest episode a search found nothing for; a higher one can't do better.
        var unresolved: [WorkPlace: Int] = [:]
        init(session: String) { self.session = session }
    }

    /// What the library has of a season: its episode numbers, and when they aired.
    private struct Season {
        var numbers: [Int] = []
        var dates: [Int: Date] = [:]

        init(_ number: Int, of episodes: [MediaItem]) {
            for item in episodes where item.parentIndex == number {
                guard let index = item.index, index > 0 else { continue }
                numbers.append(index)
                dates[index] = dates[index] ?? item.premiereDate
            }
        }
    }

    /// `episodes` nil: couldn't be read (`code` nil: no answer). `isUser` false: not collected, so nothing is 看过.
    private struct Listing { var episodes: [BangumiEpisode]?; var isUser = false; var code: Int? = nil }

    private func listing(_ subject: Int, _ pass: Pass) async -> Listing {
        if let known = pass.listings[subject] { return known }
        let out: Listing
        switch await api.userEpisodes(subject: subject) {
        case .ok(let list): out = Listing(episodes: list, isUser: true)
        case .notCollected: out = Listing(episodes: await api.publicEpisodes(subject: subject))
        case .failed(let code): out = Listing(episodes: nil, code: code)
        }
        pass.listings[subject] = out
        if let list = out.episodes, pass.session == token {
            works.noteBangumi(subject: subject, watched: Set(list.filter(\.watched).map(\.ep)), known: Set(list.map(\.ep)))
        }
        return out
    }

    /// The subject's episodes for the detail page.
    public func episodes(subject: Int) async -> [BangumiEpisode] {
        if connected, let session = token, let list = await listing(subject, Pass(session: session)).episodes { return list }
        return await api.publicEpisodes(subject: subject) ?? []
    }

    /// Feeds the account's 看过 marks of a season into the shared watched state. A library season can hold several
    /// subjects (TMDB often joins them), so follow on for as long as it has later episodes.
    public func noteWatched(_ ref: BangumiSeriesRef, subject: Int) async {
        guard connected, ref.isFilm != true, let session = token else { return }
        let pass = Pass(session: session)
        guard var last = await listing(subject, pass).episodes?.compactMap(\.sort).max(),
              let high = await library(ref, pass).numbers.max() else { return }
        for _ in 0..<3 {
            let next = Int(last) + 1
            guard next <= high, !Task.isCancelled, let from = match(ref, episode: next)?.subject,
                  case .chapter(let following, _, _) = await chapter(ref, number: next, hint: nil, subject: from, pass),
                  let end = await listing(following, pass).episodes?.compactMap(\.sort).max(), end > last else { return }
            last = end
        }
    }

    /// When a subject's marks were last asked for.
    @ObservationIgnored private var noted: [Int: Date] = [:]

    /// Feeds the account's 看过 marks of these subjects into the shared watched state. An open page asks again and again,
    /// so each is only read every five minutes, and after a failure a minute later.
    func noteWatched(_ subjects: [Int]) async {
        guard connected, let session = token else { return }
        let due = subjects.filter { noted[$0].map { $0.timeIntervalSinceNow < -300 } ?? true }
        for subject in due { noted[subject] = Date() }
        await fourAtATime(due) { [self] subject in
            guard session == token else { return }
            let read = await listing(subject, Pass(session: session))
            if read.episodes == nil, session == token { noted[subject] = Date(timeIntervalSinceNow: -240) }
        }
    }

    private func fourAtATime(_ subjects: [Int], _ work: @escaping @MainActor (Int) async -> Void) async {
        let workers = (0..<min(4, subjects.count)).map { first in
            Task { for i in stride(from: first, to: subjects.count, by: 4) { await work(subjects[i]) } }
        }
        for worker in workers { await worker.value }
    }

    /// When the copies of a subject were last looked for, and what Bangumi says it is.
    @ObservationIgnored private var looked: [Int: Date] = [:]
    @ObservationIgnored private var named: [Int: BangumiSubject] = [:]

    /// A season on a media server gets its subject when its page is opened or a mark is sent, and without an account no
    /// mark ever is. Until then what was watched there is another show than the download. Needs no account.
    func linkCopies(of subjects: [Int]) async {
        guard !ServerManager.shared.accounts.isEmpty else { return }
        let due = subjects.filter { looked[$0].map { $0.timeIntervalSinceNow < -300 } ?? true }
        for subject in due { looked[subject] = Date() }
        await fourAtATime(due) { [self] subject in
            if named[subject] == nil { named[subject] = await api.subject(subject) }
            guard let known = named[subject] else { return looked[subject] = Date(timeIntervalSinceNow: -240) }
            let places = Set([known.nameCN, known.name].filter { !$0.isEmpty }.flatMap { name in
                let (title, season) = BangumiAPI.splitSeason(name)
                return works.unlinked(title: title, season: season)
            })
            guard !places.isEmpty else { return }
            guard let chapters = await api.publicEpisodes(subject: subject)?.map(\.chapter) else {
                return looked[subject] = Date(timeIntervalSinceNow: -240)
            }
            for place in places { await link(place, to: known, chapters) }
        }
    }

    /// Two works are better than a wrong one: anything less than the whole season, episode by episode, stays unlinked.
    private func link(_ place: WorkPlace, to known: BangumiSubject, _ chapters: [BangumiChapter]) async {
        guard let client = ServerManager.shared.client(place.server),
              let season = try? await client.seasons(seriesId: place.series).first(where: { $0.index == place.season }),
              let all = try? await client.episodes(seriesId: place.series, seasonId: season.ref.itemId),
              BangumiChapters.isSame(season: all.filter { $0.parentIndex == place.season }.map { ($0.index ?? 0, $0.premiereDate) }, in: chapters),
              let ref = await BangumiRefs.ref(for: season) else { return }
        // The server has an id of its own, which may be another one.
        if let id = ref.bangumiId { if id == String(known.id) { link(ref, subject: known.id, origin: .server) } } else { _ = adopt(ref, subject: known) }
    }

    /// Empty when the library can't be asked; that is not asked again in the same round either.
    private func library(_ ref: BangumiSeriesRef, _ pass: Pass) async -> Season {
        if let known = pass.seasons[ref.place] { return known }
        let client = ServerManager.shared.client(ref.serverId)
        let found = Season(ref.season, of: (try? await client?.episodes(seriesId: ref.seriesId, seasonId: nil)) ?? [])
        pass.seasons[ref.place] = found
        return found
    }

    /// `absent`: the number is certain, but the subject has only these.
    private enum Found { case chapter(Int, BangumiEpisode, isUser: Bool), unsure, absent([Int]), failed(Int?) }

    /// The chapter a library episode is. Unsure is an answer: nothing gets written then.
    private func chapter(_ ref: BangumiSeriesRef, number: Int, hint: Int?, subject: Int, _ pass: Pass) async -> Found {
        let read = await listing(subject, pass)
        guard let list = read.episodes else { return .failed(read.code) }
        let linked = match(ref, episode: number)
        // Files without a server were tied to their chapters when they were found. Which of them are there says nothing.
        if !ItemRef.isServer(ref.serverId) {
            // The link has changed while the list was read.
            guard linked?.subject == subject else { return .unsure }
            let ep = linked?.episode ?? number
            guard let episode = list.first(where: { $0.ep == ep }) else { return list.isEmpty ? .unsure : .absent(list.map(\.ep)) }
            return .chapter(subject, episode, isUser: read.isUser)
        }
        // The link already says which chapter this number is, unless it comes from a library that counts differently.
        if linked?.subject == subject, let ep = linked?.episode, ep != number {
            guard let episode = list.first(where: { $0.ep == ep }) else { return .unsure }
            if let aired = episode.aired,
               BangumiChapters.datesAgree(await library(ref, pass).dates[number], aired) == false { return .unsure }
            return .chapter(subject, episode, isUser: read.isUser)
        }
        let chapters = list.map(\.chapter)
        let listed = chapters.contains { $0.ep == number || $0.sort == Double(number) }
        var found = BangumiChapters.match(number: number, seasonStart: nil, hint: hint, in: chapters)
        if found == nil, listed,
           let start = BangumiChapters.seasonStart(for: number, season: await library(ref, pass).numbers, in: chapters) {
            var proof: Proof = (nil, nil)
            if BangumiChapters.isRunning(seasonStart: start, in: chapters),
               let hit = chapters.first(where: { $0.sort == Double(number) }) {
                proof = await self.proof(ref, number: number, hit: hit, subject: subject, pass)
            }
            found = BangumiChapters.match(number: number, seasonStart: start, hint: hint, premiere: proof.premiere,
                                          reachable: proof.reachable, in: chapters)
        }
        if let found, let episode = list.first(where: { $0.id == found.id }) {
            // Counted on from the season before: remember by how much. The server naming one chapter doesn't settle the
            // others when its date says otherwise.
            if let ep = found.ep, ep != number, let range = BangumiChapters.continuation(number: number, in: chapters),
               number - range.offset == ep,
               BangumiChapters.datesAgree(await library(ref, pass).dates[number], found.aired) != false {
                link(ref, subject: subject, origin: linked?.origin ?? .title, episodes: range.episodes, offset: range.offset)
            }
            return .chapter(subject, episode, isUser: read.isUser)
        }
        guard !listed else { return .unsure }
        return await sequel(ref, number: number, after: subject, in: chapters, origin: linked?.origin ?? .title, pass)
    }

    private typealias Proof = (premiere: Date?, reachable: Int?)

    /// What `BangumiChapters.isConfirmed` needs. The sequels are only read where a date is missing.
    private func proof(_ ref: BangumiSeriesRef, number: Int, hit: BangumiChapter, subject: Int, _ pass: Pass) async -> Proof {
        let premiere = await library(ref, pass).dates[number]
        if premiere != nil, hit.aired != nil { return (premiere, nil) }
        guard var count = await listing(subject, pass).episodes?.count else { return (premiere, nil) }
        let failure = await follow(subject, pass) { _, list, _ in
            count += list.count
            return false
        }
        return (premiere, failure == nil ? count : nil)
    }

    /// A library season that runs on into Bangumi's next subject. Only one that counts on exactly is accepted.
    private func sequel(_ ref: BangumiSeriesRef, number: Int, after subject: Int, in chapters: [BangumiChapter],
                        origin: LinkOrigin, _ pass: Pass) async -> Found {
        guard let last = chapters.compactMap(\.sort).max(), Double(number) > last else { return .unsure }
        // The next subject is found by `sort` too, so the library has to count that way.
        let isAlike = BangumiChapters.isRunning(seasonStart: nil, in: chapters)
        if !isAlike {
            let start = await library(ref, pass).numbers.min()
            guard BangumiChapters.isRunning(seasonStart: start, in: chapters) else { return .unsure }
        }
        var found = Found.unsure
        let failure = await follow(subject, pass) { candidate, list, isUser in
            guard let range = BangumiChapters.continuation(number: number, in: list.map(\.chapter)),
                  Double(range.episodes.lowerBound) > last,
                  let episode = list.first(where: { $0.sort == Double(number) }), episode.ep == number - range.offset
            else { return false }
            if !isAlike {
                let proof = await self.proof(ref, number: number, hit: episode.chapter, subject: subject, pass)
                guard BangumiChapters.isConfirmed(number: number, as: episode.chapter, premiere: proof.premiere,
                                                  reachable: proof.reachable, in: chapters) else { return true }
            }
            if self.link(ref, subject: candidate.id, origin: origin, title: candidate.title, episodes: range.episodes,
                         offset: range.offset) {
                found = .chapter(candidate.id, episode, isUser: isUser)
            }
            return true
        }
        return failure ?? found
    }

    /// Goes through a subject's 续集, nearest first and three at most, until `visit` returns true. Returns the failure
    /// when one couldn't be read.
    private func follow(_ subject: Int, _ pass: Pass,
                        visit: (BangumiAPI.Sequel, [BangumiEpisode], _ isUser: Bool) async -> Bool) async -> Found? {
        var queue = [subject], seen: Set = [subject], looked = 0
        while !queue.isEmpty, looked < 3 {
            let current = queue.removeFirst()
            if pass.sequels[current] == nil { pass.sequels[current] = await api.sequels(of: current) }
            guard let next = pass.sequels[current] else { return .failed(nil) }
            for candidate in next {
                guard looked < 3, seen.insert(candidate.id).inserted else { continue }
                looked += 1
                let read = await listing(candidate.id, pass)
                guard let list = read.episodes else { return .failed(read.code) }
                if await visit(candidate, list, read.isUser) { return nil }
                queue.append(candidate.id)
            }
        }
        return nil
    }

    // MARK: Marking 看过 (with a retry queue)

    /// One decision about one library episode. It keeps the library's own place and number; which chapter that is gets
    /// worked out when it is sent, so a correction made meanwhile applies.
    struct PendingMark: Codable, Hashable, Identifiable, Sendable {
        var ref: BangumiSeriesRef
        var episode: Int
        var added: Date
        var attempts: Int
        /// `account` when it was queued.
        var owner: String? = nil
        var submittedEpisodeId: Int? = nil
        // Absent in older files, which only queued 看过.
        var watched: Bool? = nil
        /// The chapter id the server has for the episode.
        var chapter: Int? = nil
        var id: String { "\(ref.serverId)/\(ref.seriesId)#\(ref.season)#\(episode)" }
        var wantsWatched: Bool { watched ?? true }
        /// Differs once a newer decision takes this one's place.
        var attempt: String { "\(id)@\(added.timeIntervalSinceReferenceDate)" }
    }

    private nonisolated static let pendingFile = "bangumi_pending_marks.json"
    private func savePending() { if isOnDisk { CommunityFiles.write(pending, Self.pendingFile) } }

    private func loadPending(_ marks: [PendingMark]) {
        pending = marks
        claimPending()
    }

    /// Marks queued before their account was known belong to the one confirmed next.
    private func claimPending() {
        guard let account, pending.contains(where: { $0.owner == nil }) else { return }
        for i in pending.indices where pending[i].owner == nil { pending[i].owner = account }
        savePending()
    }

    private func isMine(_ mark: PendingMark) -> Bool { mark.owner == account }

    /// Queues episodes finished or marked in Aroha; on disk before any request. A newer decision about an episode
    /// replaces the one still waiting.
    func queue(_ change: WatchChange) async {
        await loadFromDiskAsync()
        guard token != nil else { return }
        var changed = false
        for item in change.items where item.kind == .episode {
            guard let episode = item.index, episode > 0 else { continue }
            var known = BangumiSeriesRef(episode: item)
            if known == nil, item.parentIndex == nil { known = await BangumiRefs.ref(for: item) }
            guard let ref = known, ref.season > 0 else { continue }
            // 不是这部, or files nobody could name: nothing on Bangumi to mark.
            if match(ref, episode: episode)?.subject == nil,
               !ItemRef.isServer(ref.serverId) || works.hasCorrection(ref.place) { continue }
            let mark = PendingMark(ref: ref, episode: episode, added: change.date, attempts: 0, owner: account,
                                   watched: change.watched, chapter: BangumiRefs.bangumiId(item).flatMap { Int($0) })
            if let i = pending.firstIndex(where: { $0.id == mark.id && isMine($0) }) {
                if pending[i].wantsWatched == mark.wantsWatched { continue }
                pending[i] = mark
            } else {
                pending.append(mark)
            }
            changed = true
        }
        if changed { savePending() }
    }

    /// Drain new arrivals too, but don't spin on a failed mark.
    public func flushPending() async {
        guard !flushing, let session = token, !pending.isEmpty else { return }
        flushing = true
        attempted.removeAll()
        if user == nil { await refreshUser() }
        var changed = false
        while !Task.isCancelled, session == token {
            let batch = pending.filter { isMine($0) && !attempted.contains($0.attempt) }
            guard !batch.isEmpty else { break }
            attempted.formUnion(batch.map(\.attempt))
            if await send(batch, session: session) { changed = true }
        }
        flushing = false
        if changed, session == token { await reloadWatching() }
    }

    /// `superseded`: decided the other way since; dropped without a word.
    private enum SendOutcome: Hashable { case done, drop, superseded, retry, submitted(Int) }
    private struct Settlement: Hashable { let place: WorkPlace; let outcome: SendOutcome; let note: String? }
    private struct Write: Hashable { let subject: Int; let watched: Bool }
    /// `ep`: the number of the chapter there.
    private struct Ready { let mark: PendingMark; let ref: BangumiSeriesRef; let chapter: Int; let ep: Int }
    private enum Plan { case settled(SendOutcome, String?), write(Int, Ready) }

    private static func doneNote(_ watched: Bool) -> String { watched ? "已同步到 Bangumi" : "已在 Bangumi 取消看过" }

    /// True when Bangumi was changed.
    private func send(_ batch: [PendingMark], session: String) async -> Bool {
        guard let owner = user else {
            for (_, marks) in Dictionary(grouping: batch, by: \.ref.place) { settle(marks, .retry, "待同步，请检查 Bangumi 连接") }
            return false
        }
        let pass = Pass(session: session)
        var settled: [Settlement: [PendingMark]] = [:]
        var writes: [Write: [Ready]] = [:]
        for mark in batch {
            let step = await plan(mark, pass)
            guard !Task.isCancelled, session == token, owner == user else { return false }
            switch step {
            case .settled(let outcome, let note):
                settled[Settlement(place: mark.ref.place, outcome: outcome, note: note), default: []].append(mark)
            case .write(let subject, let ready):
                writes[Write(subject: subject, watched: mark.wantsWatched), default: []].append(ready)
            }
        }
        for (key, marks) in settled { settle(marks, key.outcome, key.note) }

        var changed = false
        for (write, entries) in writes {
            // Replaced or corrected while the lists were read: the next round sends it.
            let live = entries.filter { holds($0, write.subject) }
            again(entries.filter { !holds($0, write.subject) })
            guard !live.isEmpty else { continue }
            guard !Task.isCancelled, session == token, owner == user else { return changed }
            // Copies on two servers are one chapter here.
            let chapters = Set(live.map(\.chapter)).sorted()
            let outcome = await api.setEpisodes(subject: write.subject, ids: chapters, watched: write.watched, user: owner) { [self] in
                live.allSatisfy { holds($0, write.subject) }
            }
            if case .sent = outcome { changed = true }
            guard session == token else { return changed }
            switch outcome {
            case .sent:
                Log.info("bangumi", "set \(chapters.count) episode(s) of \(write.subject) watched=\(write.watched)")
                pass.listings[write.subject] = nil
                let after = await listing(write.subject, pass)
                guard session == token else { return changed }
                let now = after.isUser ? Set((after.episodes ?? []).filter { $0.watched == write.watched }.map(\.id)) : []
                settle(live.filter { now.contains($0.chapter) }.map(\.mark), .done, Self.doneNote(write.watched))
                for entry in live where !now.contains(entry.chapter) {
                    settle([entry.mark], .submitted(entry.chapter), "已提交，等待 Bangumi 确认")
                }
                detailRevision &+= 1
            case .outdated:
                again(live)
            case .failed(let code):
                // 401: token gone — keep it for after reconnecting; 5xx / 429: later. Other 4xx won't get better.
                let retry = code == 401 || code == 429 || code >= 500
                settle(live.map(\.mark), retry ? .retry : .drop, "\(retry ? "待同步" : "同步失败")（HTTP \(code)）")
            case .unread(let code):
                settle(live.map(\.mark), .retry, "待同步（HTTP \(code)）")
            case .offline:
                settle(live.map(\.mark), .retry, "待同步，连上 Bangumi 后自动重试")
            }
        }
        return changed
    }

    /// The library still says that this episode is that chapter.
    private func holds(_ entry: Ready, _ subject: Int) -> Bool {
        guard pending.contains(entry.mark), let now = match(entry.ref, episode: entry.mark.episode), now.subject == subject else { return false }
        return ItemRef.isServer(entry.ref.serverId) || (now.episode ?? entry.mark.episode) == entry.ep
    }

    /// Files without a server have another subject or none as soon as their link changes, and nobody has to be asked.
    private func again(_ entries: [Ready]) {
        for entry in entries where !ItemRef.isServer(entry.ref.serverId) { attempted.remove(entry.mark.attempt) }
    }

    private func plan(_ mark: PendingMark, _ pass: Pass) async -> Plan {
        let place = mark.ref.place, episode = mark.episode
        // Specials have no place in the main story.
        guard mark.ref.season > 0 else { return .settled(.superseded, nil) }
        if let latest = works.isWatched(at: place, episode: episode), latest != mark.wantsWatched {
            return .settled(.superseded, nil)
        }
        let ref = await completed(mark.ref, episode: episode, pass)
        guard episode < pass.unresolved[place] ?? .max, let sid = await subject(ref, episode: episode) else {
            // No longer tied to anything since.
            if !ItemRef.isServer(ref.serverId) { return .settled(.drop, nil) }
            pass.unresolved[place] = min(episode, pass.unresolved[place] ?? .max)
            return .settled(.retry, "待同步，暂时无法确认条目，请检查网络或校正匹配")
        }
        switch await chapter(ref, number: episode, hint: mark.chapter, subject: sid, pass) {
        case .unsure:
            return .settled(.retry, "待同步，暂时无法确认对应剧集")
        case .absent(let known):
            // There is nothing the user could correct, so it must not wait for ever. Asked anew: a show can get longer,
            // and a mark that is dropped is lost.
            guard let total = await api.freshEpisodeTotal(subject: sid) else { return .settled(.retry, "待同步，连上 Bangumi 后自动重试") }
            let ep = ItemRef.isServer(ref.serverId) ? episode : match(ref, episode: episode)?.episode ?? episode
            if BangumiChapters.isOutOfReach(ep: ep, known: known, total: total, waited: -mark.added.timeIntervalSinceNow) {
                return .settled(.drop, nil)
            }
            return .settled(.retry, "待同步，Bangumi 还没有这一集")
        case .failed(let code):
            return .settled(.retry, code.map { "待同步（HTTP \($0)）" } ?? "待同步，连上 Bangumi 后自动重试")
        case .chapter(let subject, let found, let isUser):
            // Already so, marked elsewhere or by an earlier try. A subject not collected has nothing to clear.
            let isSo = isUser ? found.watched == mark.wantsWatched : !mark.wantsWatched
            if isSo { return .settled(.done, Self.doneNote(mark.wantsWatched)) }
            if mark.submittedEpisodeId == found.id { return .settled(.retry, "已提交，等待 Bangumi 确认") }
            return .write(subject, Ready(mark: mark, ref: ref, chapter: found.id, ep: found.ep))
        }
    }

    /// Adds what only the library knows (ids, other names), unless the season is settled without it.
    private func completed(_ ref: BangumiSeriesRef, episode: Int, _ pass: Pass) async -> BangumiSeriesRef {
        if works.hasCorrection(ref.place) { return ref }
        if let linked = match(ref, episode: episode), linked.subject != nil, linked.origin <= .server { return ref }
        if let known = pass.refs[ref.place] { return known }
        let full = await BangumiRefs.completed(ref)
        pass.refs[ref.place] = full
        return full
    }

    /// Records the result of marks of one season and says it once.
    private func settle(_ marks: [PendingMark], _ outcome: SendOutcome, _ note: String?) {
        guard let first = marks.first else { return }
        for mark in marks {
            guard let i = pending.firstIndex(of: mark) else { continue }
            switch outcome {
            case .done, .drop, .superseded:
                pending.remove(at: i)
            case .retry, .submitted:
                pending[i].attempts += 1
                if case .submitted(let chapter) = outcome { pending[i].submittedEpisodeId = chapter }
            }
        }
        savePending()
        guard let note else { return }
        let name = marks.count == 1 ? "S\(first.ref.season)E\(first.episode)" : "\(marks.count) 集"
        let line = "\(first.ref.series) \(name) \(note)"
        lastSync = line
        if outcome == .done || outcome == .drop || marks.contains(where: { $0.attempts == 0 }) { PluginHost.shared.toast = line }
    }

    /// Marks one episode directly (detail page grid): on Bangumi, in Aroha, and on the server the page is about.
    public func toggleEpisode(subject sid: Int, episode: BangumiEpisode, ref: BangumiSeriesRef) async -> Bool {
        guard let owner = user, let session = token, savedSubject(ref).map({ $0 == sid }) ?? true else { return false }
        let watched = !episode.watched
        guard case .sent = await api.setEpisodes(subject: sid, ids: [episode.id], watched: watched, user: owner),
              session == token else { return false }
        let now = Date()
        works.setWatched(subject: sid, episode: episode.ep, watched, at: now)
        detailRevision &+= 1
        await setOnServer(ref, subject: sid, chapter: episode.id, watched, at: now, Pass(session: session))
        await flushPending()
        await reloadWatching()
        return true
    }

    /// The same decision for this library's copy, only when its number is certain.
    private func setOnServer(_ ref: BangumiSeriesRef, subject: Int, chapter id: Int, _ watched: Bool, at date: Date,
                             _ pass: Pass) async {
        guard let client = ServerManager.shared.client(ref.serverId),
              let all = try? await client.episodes(seriesId: ref.seriesId, seasonId: nil) else { return }
        let season = all.filter { $0.parentIndex == ref.season && ($0.index ?? 0) > 0 }
        pass.seasons[ref.place] = Season(ref.season, of: all)
        var copies: [MediaItem] = []
        for item in season {
            guard let number = item.index, match(ref, episode: number)?.subject == subject,
                  case .chapter(let owner, let found, _) = await chapter(ref, number: number,
                                                                         hint: BangumiRefs.bangumiId(item).flatMap { Int($0) },
                                                                         subject: subject, pass),
                  owner == subject, found.id == id else { continue }
            copies.append(item)
        }
        guard !copies.isEmpty else { return }
        works.setWatched(copies, watched, at: date)
        await PlaybackLauncher.shared.syncWatched(server: ref.serverId)
    }
}

extension BangumiEpisode {
    public var chapter: BangumiChapter { BangumiChapter(id: id, ep: number, sort: sort, isMain: true, aired: aired) }
}

/// What Bangumi matching needs to know about a library series (and season).
public struct BangumiSeriesRef: Codable, Hashable, Sendable {
    var serverId: String
    var seriesId: String
    var series: String
    var original: String?
    public var season: Int
    var year: Int?
    /// The server's Bangumi provider id of the series, when it has one.
    var bangumiId: String?
    // Absent for older persisted marks, which carried only a series-level ID.
    var seasonProvider: Bool? = nil
    /// The series' provider ids (TMDB, TVDB …).
    var seriesIDs: [String: String]? = nil
    /// A film: `seriesId` is the film itself and `season` means nothing.
    var isFilm: Bool? = nil

    public var place: WorkPlace { WorkPlace(server: serverId, series: seriesId, season: isFilm == true ? nil : season) }

    /// The library item `WorkStore` looks up, with only what identifies it.
    func item(episode: Int? = nil) -> MediaItem {
        if isFilm == true {
            var film = MediaItem(ref: ItemRef(serverId: serverId, itemId: seriesId), kind: .movie, title: series)
            film.year = year
            film.providerIds = seriesIDs ?? [:]
            return film
        }
        var item = MediaItem(ref: ItemRef(serverId: serverId, itemId: ""), kind: .episode, title: "")
        item.seriesId = seriesId
        item.seriesTitle = series
        item.parentIndex = season
        item.index = episode
        item.seriesProviderIds = seriesIDs
        return item
    }
}

extension BangumiSeriesRef {
    /// What an episode says about itself, without asking its server.
    init?(episode item: MediaItem) {
        guard item.kind == .episode, let series = item.seriesId, !series.isEmpty, let season = item.parentIndex else { return nil }
        self.init(serverId: item.ref.serverId, seriesId: series, series: item.seriesTitle ?? item.title, original: nil,
                  season: season, year: item.year, bangumiId: nil, seriesIDs: item.seriesProviderIds)
    }
}
