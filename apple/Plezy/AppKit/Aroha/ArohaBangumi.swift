#if os(macOS)
import AppKit
@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Observation
import os
import VideoToolbox

/// Aroha's files under `~/Library/Application Support/Aroha` (secrets 0600).
enum ArohaFiles {
    static var dir: URL { URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/Aroha") }

    static func readSecret(_ name: String) -> String? {
        guard let s = try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8) else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    static func writeSecret(_ name: String, _ value: String?) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        guard let value, !value.isEmpty else { try? FileManager.default.removeItem(at: url); return }
        try Data(value.utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

/// The owner's Emby server as an earlier Aroha build signed in to it (`servers.json`, token in `credentials/`): the
/// watching page looks series up there by name.
enum ArohaEmby {
    struct Server: Decodable { let id: String; let url: String; let name: String?; let userId: String; let userName: String?; let tokenRef: String? }

    static func server() -> (Server, String)? {
        guard let data = try? Data(contentsOf: ArohaFiles.dir.appendingPathComponent("servers.json")),
              let list = try? JSONDecoder().decode([Server].self, from: data), let s = list.first else { return nil }
        let name = s.tokenRef ?? "\(s.id)_"
        let creds = ArohaFiles.dir.appendingPathComponent("credentials")
        let file = (try? FileManager.default.contentsOfDirectory(atPath: creds.path))?.first { $0 == name || $0.hasPrefix(s.id) }
        guard let file, let token = try? String(contentsOf: creds.appendingPathComponent(file), encoding: .utf8) else { return nil }
        return (s, token.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    struct Series: Sendable, Hashable { let id: String; let name: String; let year: Int?; let bangumi: String? }

    /// The owner's server sometimes leaves a connection hanging: short timeouts, three tries.
    static func fetch(_ request: URLRequest) async -> Data? {
        var r = request
        r.timeoutInterval = 6
        for _ in 0..<3 {
            if let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 { return d }
        }
        return nil
    }

    /// The series' season (its number and id) whose first air date is nearest `airDate` ("2024-04-08"), within a year: a
    /// Bangumi entry with its own long title (无职转生 III …) is still one season of the library's series.
    static func season(series: String, airDate: String) async -> (number: Int, id: String)? {
        guard let (s, token) = server(), let when = day(airDate),
              let url = URL(string: s.url + "/emby/Shows/\(series)/Seasons?UserId=\(s.userId)&Fields=PremiereDate,ProductionYear") else { return nil }
        var r = URLRequest(url: url)
        r.setValue(token, forHTTPHeaderField: "X-Emby-Token")
        guard let d = await fetch(r), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let items = j["Items"] as? [[String: Any]] else { return nil }
        var best: (Int, String, TimeInterval)?
        for i in items {
            guard let n = i["IndexNumber"] as? Int, n > 0, let id = i["Id"] as? String else { continue }
            let start = (i["PremiereDate"] as? String).flatMap { day(String($0.prefix(10))) }
                ?? (i["ProductionYear"] as? Int).flatMap { day("\($0)-07-01") }
            guard let start else { continue }
            let gap = abs(start.timeIntervalSince(when))
            if gap < 400 * 86400, gap < (best?.2 ?? .infinity) { best = (n, id, gap) }
        }
        return best.map { ($0.0, $0.1) }
    }

    private static func day(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: String(s.prefix(10)))
    }

    /// The id of a series' season with that number, for opening the series on it.
    static func seasonId(series: String, season: Int) async -> String? {
        guard season > 1, let (s, token) = server(),
              let url = URL(string: s.url + "/emby/Shows/\(series)/Seasons?UserId=\(s.userId)") else { return nil }
        var r = URLRequest(url: url)
        r.setValue(token, forHTTPHeaderField: "X-Emby-Token")
        guard let d = await fetch(r), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let items = j["Items"] as? [[String: Any]] else { return nil }
        return items.first { $0["IndexNumber"] as? Int == season }?["Id"] as? String
    }

    struct ItemMeta: Sendable { let type: String; let seriesId: String?; let seriesName: String?; let season: Int?; let original: String?; let bangumi: String? }

    /// An item's original title and Bangumi id (Emby's provider ids), for matching it on Bangumi.
    static func item(_ id: String) async -> ItemMeta? {
        guard let (s, token) = server(), let url = URL(string: s.url + "/emby/Users/\(s.userId)/Items/\(id)") else { return nil }
        var r = URLRequest(url: url)
        r.timeoutInterval = 15
        r.setValue(token, forHTTPHeaderField: "X-Emby-Token")
        guard let d = await fetch(r),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        let ids = j["ProviderIds"] as? [String: Any]
        let bgm = (ids?.first { $0.key.lowercased() == "bangumi" }?.value).map { "\($0)" }
        return ItemMeta(type: j["Type"] as? String ?? "", seriesId: j["SeriesId"] as? String, seriesName: j["SeriesName"] as? String,
                        season: j["ParentIndexNumber"] as? Int ?? j["IndexNumber"].flatMap { (j["Type"] as? String) == "Season" ? $0 as? Int : nil },
                        original: j["OriginalTitle"] as? String, bangumi: bgm)
    }

    static func searchSeries(_ name: String) async -> [Series] {
        guard let (s, token) = server(), var c = URLComponents(string: s.url + "/emby/Users/\(s.userId)/Items") else { return [] }
        c.queryItems = [
            URLQueryItem(name: "SearchTerm", value: name), URLQueryItem(name: "IncludeItemTypes", value: "Series,Movie"),
            URLQueryItem(name: "Recursive", value: "true"), URLQueryItem(name: "Fields", value: "ProviderIds,ProductionYear,OriginalTitle"),
            URLQueryItem(name: "Limit", value: "20"),
        ]
        var r = URLRequest(url: c.url!)
        r.timeoutInterval = 20
        r.setValue(token, forHTTPHeaderField: "X-Emby-Token")
        guard let d = await fetch(r),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let items = j["Items"] as? [[String: Any]] else { return [] }
        return items.compactMap { i in
            guard let id = i["Id"] as? String else { return nil }
            let ids = i["ProviderIds"] as? [String: Any]
            let bgm = (ids?.first { $0.key.lowercased() == "bangumi" }?.value).map { "\($0)" }
            return Series(id: id, name: i["Name"] as? String ?? "", year: i["ProductionYear"] as? Int, bangumi: bgm)
        }
    }
}

/// Bangumi (bgm.tv): the personal access token in `bangumi_token` (0600), the 在看 list, the score and progress of a
/// series, and an episode marked 看过 once it is watched (ported from Aroha's azure branch, logic only).
@MainActor @Observable
final class ArohaBangumi {
    static let shared = ArohaBangumi()

    struct Subject: Identifiable, Hashable, Sendable, Codable {
        var id: Int
        var name: String
        var nameCN: String
        var image: String?
        var eps: Int
        var watched: Int
        var score: Double?
        /// First air date, "2024-04-08".
        var date: String? = nil
        var display: String { nameCN.isEmpty ? name : nameCN }
    }

    /// The series' state on Bangumi as the detail page shows it.
    struct SeriesInfo: Equatable, Sendable {
        var subject: Int
        var title: String
        var score: Double?
        var rank: Int?
        var eps: Int
        var watched: Int?
        var status: String?
    }

    /// Last account that checked out, from disk (`bangumi_user.json`), so a Bangumi outage doesn't read as signed out.
    var user: String? = ArohaBangumi.cachedUser()?.user
    var nickname: String? = ArohaBangumi.cachedUser()?.nickname
    var userError: String?
    var checking = false
    /// The 在看 list, from disk at once (`watching_cache.json`, fallback `bangumi_watching.json`) until a fresh one comes.
    var watching: [Subject] = ArohaBangumi.cachedWatching()
    var loadingWatching = false
    var watchingError: String?
    var lastSync: String?
    var opening: Int?

    static let api = "https://api.bgm.tv"
    static let ua = "aroha/0.2 (https://aroha.win)"
    var token: String? { ArohaFiles.readSecret("bangumi_token") }
    var connected: Bool { user != nil }

    private init() {
        // Silently refresh Watching + Emby series index in the background after cached snapshots load on init.
        Task { @MainActor [weak self] in
            await self?.silentRefreshOnInit()
        }
    }

    private func request(_ path: String, method: String = "GET", body: Any? = nil) async throws -> (Data, Int) {
        var r = URLRequest(url: URL(string: Self.api + path)!)
        r.httpMethod = method
        r.timeoutInterval = 15
        r.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let t = token { r.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (d, resp) = try await URLSession.shared.data(for: r)
        return (d, (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private func json(_ path: String) async -> [String: Any]? {
        guard let (d, code) = try? await request(path), code == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }

    func refreshUser() async {
        guard token != nil else { user = nil; userError = nil; return }
        checking = true
        defer { checking = false }
        do {
            let (d, code) = try await request("/v0/me")
            if code == 200, let j = try JSONSerialization.jsonObject(with: d) as? [String: Any] {
                user = j["username"] as? String
                nickname = j["nickname"] as? String
                userError = nil
                Self.saveUser(user, nickname)
            } else if code == 401 {
                user = nil
                userError = "令牌无效或已过期，请重新生成"
                Self.saveUser(nil, nil)
            } else {
                // 5xx (Cloudflare 502/520/522/523/524 when bgm.tv's own server is down): keep the account as it was.
                userError = code >= 500 ? "Bangumi 服务器暂时故障（HTTP \(code)），不是本机网络问题，稍后再试" : "Bangumi 返回 HTTP \(code)"
            }
        } catch {
            // Timeout / offline: also keep the account; the token is not the problem.
            let timedOut = (error as? URLError)?.code == .timedOut
            userError = timedOut ? "Bangumi 服务器无响应（多为其源站故障），稍后再试" : "连不上 Bangumi：\(error.localizedDescription)"
        }
    }

    private struct SavedUser: Codable { var user: String?; var nickname: String? }
    private static var userURL: URL { ArohaFiles.dir.appendingPathComponent("bangumi_user.json") }
    private static func cachedUser() -> SavedUser? {
        guard ArohaFiles.readSecret("bangumi_token") != nil else { return nil }
        return try? JSONDecoder().decode(SavedUser.self, from: Data(contentsOf: userURL))
    }
    private static func saveUser(_ u: String?, _ n: String?) {
        if let u { try? JSONEncoder().encode(SavedUser(user: u, nickname: n)).write(to: userURL, options: .atomic) }
        else { try? FileManager.default.removeItem(at: userURL) }
    }

    /// Saves the token and checks it; nil on success, else what went wrong.
    func updateToken(_ t: String) async -> String? {
        do { try ArohaFiles.writeSecret("bangumi_token", t.trimmingCharacters(in: .whitespacesAndNewlines)) } catch {
            return error.localizedDescription
        }
        user = nil  // a new token must check out itself, not ride on the cached account
        nickname = nil
        await refreshUser()
        if user != nil { await loadWatching() }
        return userError
    }

    func disconnect() {
        try? ArohaFiles.writeSecret("bangumi_token", nil)
        Self.saveUser(nil, nil)
        user = nil
        nickname = nil
        watching = []
        try? FileManager.default.removeItem(at: Self.watchingCacheURL)
        try? FileManager.default.removeItem(at: Self.legacyWatchingURL)
    }

    private struct WatchingCacheEnvelope: Codable {
        var updatedAt: Date
        var subjects: [Subject]
    }

    private static var watchingCacheURL: URL { ArohaFiles.dir.appendingPathComponent("watching_cache.json") }
    private static var legacyWatchingURL: URL { ArohaFiles.dir.appendingPathComponent("bangumi_watching.json") }
    private static let maxCachedWatching = 500

    private static func cachedWatching() -> [Subject] {
        if let data = try? Data(contentsOf: watchingCacheURL) {
            if let env = try? JSONDecoder().decode(WatchingCacheEnvelope.self, from: data) {
                return Array(env.subjects.prefix(maxCachedWatching))
            }
            if let list = try? JSONDecoder().decode([Subject].self, from: data) {
                return Array(list.prefix(maxCachedWatching))
            }
        }
        if let data = try? Data(contentsOf: legacyWatchingURL),
           let list = try? JSONDecoder().decode([Subject].self, from: data) {
            let bounded = Array(list.prefix(maxCachedWatching))
            saveWatchingCache(bounded)
            return bounded
        }
        return []
    }

    private static func saveWatchingCache(_ subjects: [Subject]) {
        try? FileManager.default.createDirectory(at: ArohaFiles.dir, withIntermediateDirectories: true)
        let bounded = Array(subjects.prefix(maxCachedWatching))
        let env = WatchingCacheEnvelope(updatedAt: Date(), subjects: bounded)
        try? JSONEncoder().encode(env).write(to: watchingCacheURL, options: .atomic)
    }

    private func silentRefreshOnInit() async {
        guard token != nil else { return }
        if user == nil { await refreshUser() }
        guard connected else { return }
        async let w: Void = loadWatching(silent: !watching.isEmpty)
        async let idx: Void = ArohaEmbyIndex.shared.silentRefreshAndCache()
        _ = await (w, idx)
    }

    /// 在看 (type 3) anime: three tries; a failure keeps the list shown and says why.
    func loadWatching() async {
        await loadWatching(silent: false)
    }

    private func loadWatching(silent: Bool) async {
        guard !loadingWatching else { return }
        loadingWatching = true
        defer { loadingWatching = false }
        if user == nil { await refreshUser() }
        guard let u = user else {
            if !silent || watching.isEmpty { watchingError = userError ?? "还没有连接 Bangumi" }
            return
        }
        var list: [[String: Any]]?
        for attempt in 0..<3 {
            if let j = await json("/v0/users/\(u)/collections?subject_type=2&type=3&limit=100"), let l = j["data"] as? [[String: Any]] {
                list = l
                break
            }
            try? await Task.sleep(for: .seconds(attempt + 1))
        }
        guard let list else {
            if !silent || watching.isEmpty { watchingError = "Bangumi 暂时连不上，显示的是上次的列表" }
            return
        }
        watchingError = nil
        watching = list.compactMap { c in
            guard let s = c["subject"] as? [String: Any], let id = s["id"] as? Int else { return nil }
            let img = (s["images"] as? [String: Any]).flatMap { $0["large"] as? String ?? $0["common"] as? String }
            return Subject(id: id, name: s["name"] as? String ?? "", nameCN: s["name_cn"] as? String ?? "", image: img,
                           eps: s["eps"] as? Int ?? 0, watched: c["ep_status"] as? Int ?? 0, score: s["score"] as? Double,
                           date: s["date"] as? String)
        }
        Self.saveWatchingCache(watching)
    }

    // MARK: Series ↔ subject

    private var mapURL: URL { ArohaFiles.dir.appendingPathComponent("bangumi_map.json") }
    func loadMap() -> [String: Int] { (try? JSONDecoder().decode([String: Int].self, from: Data(contentsOf: mapURL))) ?? [:] }
    func saveMap(_ m: [String: Int]) { try? JSONEncoder().encode(m).write(to: mapURL, options: .atomic) }
    private var synced = Set<String>()

    static func cnNumber(_ n: Int) -> String { n < 11 ? ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十"][n] : String(n) }

    /// Emby series (+ season) → Bangumi subject: a saved match, Emby's own Bangumi id, else a scored search.
    func subject(seriesId: String, series: String, original: String?, season: Int, year: Int?, episode: Int?, bangumiId: String? = nil) async -> Int? {
        let key = "\(seriesId)#\(season)"
        if let id = loadMap()[key] { return id }
        if season <= 1, let b = bangumiId, let id = Int(b) { return id }
        var keys = season > 1 ? ["\(series) 第\(Self.cnNumber(season))季", "\(series) \(season)", "\(series) Season \(season)"] : [series]
        if let o = original, !o.isEmpty, o != series { keys.append(season > 1 ? "\(o) \(season)" : o) }
        let idx = episode ?? 1
        for k in keys where !k.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let (d, code) = try? await request("/v0/search/subjects?limit=10", method: "POST",
                                                      body: ["keyword": k, "filter": ["type": [2]]]), code == 200,
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let list = j["data"] as? [[String: Any]], !list.isEmpty else { continue }
            func score(_ x: [String: Any]) -> Int {
                let cn = x["name_cn"] as? String ?? "", jp = x["name"] as? String ?? ""
                let plat = x["platform"] as? String ?? "", eps = x["eps"] as? Int ?? x["total_episodes"] as? Int ?? 0
                var sc = 0
                if cn == k || jp == k { sc += 10 } else if cn.contains(series) || jp.contains(series) { sc += 3 }
                if ["TV", "WEB"].contains(plat) { sc += 5 } else if plat == "OVA" || plat == "剧场版" { sc += 1 } else { sc -= 4 }
                if eps >= idx { sc += 3 }
                if ["CM", "PV", "特典", "SP"].contains(where: { cn.contains($0) || jp.contains($0) }) { sc -= 8 }
                if let y = year, let date = x["date"] as? String, date.hasPrefix(String(y)) { sc += 2 }
                return sc
            }
            guard let best = list.max(by: { score($0) < score($1) }), score(best) >= 5, let id = best["id"] as? Int else { continue }
            var m = loadMap()
            m[key] = id
            saveMap(m)
            return id
        }
        return nil
    }

    /// Score, rank and the user's progress for the detail page.
    func info(seriesId: String, series: String, original: String?, season: Int, year: Int?, bangumiId: String?) async -> SeriesInfo? {
        guard let sid = await subject(seriesId: seriesId, series: series, original: original, season: season, year: year,
                                      episode: nil, bangumiId: bangumiId),
              let s = await json("/v0/subjects/\(sid)") else { return nil }
        let rating = s["rating"] as? [String: Any]
        var out = SeriesInfo(subject: sid, title: (s["name_cn"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? s["name"] as? String ?? "",
                             score: rating?["score"] as? Double, rank: rating?["rank"] as? Int,
                             eps: s["eps"] as? Int ?? s["total_episodes"] as? Int ?? 0)
        if token != nil, user == nil { await refreshUser() }
        if let u = user, let c = await json("/v0/users/\(u)/collections/\(sid)") {
            out.watched = c["ep_status"] as? Int
            out.status = [1: "想看", 2: "看过", 3: "在看", 4: "搁置", 5: "抛弃"][c["type"] as? Int ?? 0]
        }
        return out
    }

    /// Marks one episode 看过 (and collects the subject as 在看 when it isn't yet; never downgrades 看过).
    @discardableResult
    func markWatched(seriesId: String, series: String, original: String?, season: Int, episode: Int, year: Int?) async -> String {
        guard token != nil else { return "没有 Bangumi 令牌" }
        let tag = "\(seriesId)#\(season)#\(episode)"
        if synced.contains(tag) { return "已同步过" }
        let title = "\(series) 第 \(episode) 话"
        guard let sid = await subject(seriesId: seriesId, series: series, original: original, season: season, year: year, episode: episode) else {
            lastSync = "Bangumi 上没找到「\(series)」"
            return lastSync!
        }
        guard let j = await json("/v0/episodes?subject_id=\(sid)&type=0&limit=200"), let eps = j["data"] as? [[String: Any]],
              let e = eps.first(where: { ($0["ep"] as? Double).map { Int($0) } == episode || ($0["ep"] as? Int) == episode })
                ?? eps.first(where: { ($0["sort"] as? Double).map { Int($0) } == episode || ($0["sort"] as? Int) == episode }),
              let eid = e["id"] as? Int else {
            lastSync = "\(title)：Bangumi 上没有对应剧集"
            return lastSync!
        }
        if user == nil { await refreshUser() }
        if let u = user, let (_, c) = try? await request("/v0/users/\(u)/collections/\(sid)"), c == 404 {
            _ = try? await request("/v0/users/-/collections/\(sid)", method: "POST", body: ["type": 3])
        }
        let r = try? await request("/v0/users/-/collections/-/episodes/\(eid)", method: "PUT", body: ["type": 2])
        if let r, (200..<300).contains(r.1) {
            synced.insert(tag)
            lastSync = "\(title) 已同步到 Bangumi"
            await loadWatching()
        } else {
            lastSync = "\(title) 同步失败（HTTP \(r?.1 ?? 0)）"
        }
        return lastSync ?? ""
    }

    /// The Emby series of a Bangumi subject: the saved match first, else the library searched by its names.
    /// A Bangumi title split into the series' name and its season: 「幼女战记 第二季」→ (幼女战记, 2), 「… 2nd Season」,
    /// 「…Ⅱ」, 「… Season 3」; anything else is season 1.
    static func splitSeason(_ title: String) -> (String, Int) {
        let cn = ["一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9, "十": 10]
        let roman = ["Ⅱ": 2, "Ⅲ": 3, "Ⅳ": 4, "Ⅴ": 5, "II": 2, "III": 3, "IV": 4]
        let t = title.trimmingCharacters(in: .whitespaces)
        let patterns: [(String, (String) -> Int?)] = [
            (#"\s*第([一二三四五六七八九十]|\d+)(季|期|部)$"#, { Int($0) ?? cn[$0] }),
            (#"\s*(\d+)(st|nd|rd|th)\s*Season$"#, { Int($0) }),
            (#"\s*Season\s*(\d+)$"#, { Int($0) }),
            (#"\s*(Ⅱ|Ⅲ|Ⅳ|Ⅴ|III|II|IV)$"#, { roman[$0] }),
        ]
        for (p, f) in patterns {
            guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
                  let r = Range(m.range(at: 1), in: t), let n = f(String(t[r])),
                  let whole = Range(m.range, in: t) else { continue }
            let base = String(t[..<whole.lowerBound]).trimmingCharacters(in: .whitespaces)
            if !base.isEmpty { return (base, n) }
        }
        return (t, 1)
    }

    /// The Emby series (and its season's id) of a Bangumi subject: the saved match first, else the library searched by
    /// its names, with the season taken off the title.
    func embySeries(for s: Subject) async -> (series: String, season: Int, seasonId: String?)? {
        if let key = loadMap().first(where: { $0.value == s.id })?.key {
            let parts = key.split(separator: "#")
            let season = parts.count > 1 ? Int(parts[1]) ?? 1 : 1
            return (String(parts[0]), season, await ArohaEmby.seasonId(series: String(parts[0]), season: season))
        }
        var tried = Set<String>()
        for title in [s.nameCN, s.name] where !title.isEmpty {
            let (base, season) = Self.splitSeason(title)
            for name in [title, base] where tried.insert(name).inserted {
                let found = await ArohaEmby.searchSeries(name)
                guard let hit = found.first(where: { $0.bangumi == String(s.id) }) ?? found.first(where: { $0.name == name })
                    ?? found.first(where: { $0.name == base }) ?? found.first else { continue }
                var m = loadMap()
                m["\(hit.id)#\(season)"] = m["\(hit.id)#\(season)"] ?? s.id
                saveMap(m)
                return (hit.id, season, await ArohaEmby.seasonId(series: hit.id, season: season))
            }
        }
        return nil
    }
}

// MARK: - Bounded Series Index Disk Cache

extension ArohaEmbyIndex {
    private struct IndexCacheSnapshot: Codable {
        var updatedAt: Date
        var entries: [Entry]
    }

    static var embyIndexCacheURL: URL {
        ArohaFiles.dir.appendingPathComponent("emby_index_cache.json")
    }

    private static let maxCachedSeries = 20_000

    func persistBoundedIndexCache() {
        guard !entries.isEmpty else { return }
        try? FileManager.default.createDirectory(at: ArohaFiles.dir, withIntermediateDirectories: true)
        let bounded = Array(entries.prefix(Self.maxCachedSeries))
        let snapshot = IndexCacheSnapshot(updatedAt: Date(), entries: bounded)
        try? JSONEncoder().encode(snapshot).write(to: Self.embyIndexCacheURL, options: .atomic)
    }

    func silentRefreshAndCache(force: Bool = false) async {
        persistBoundedIndexCache()
        await refresh(force: force)
        persistBoundedIndexCache()
    }
}

// MARK: - Offline VideoToolbox Frame-Interpolation Pre-Processor

/// Offline VideoToolbox frame-interpolation pre-processor (`48`/`60 fps`) with bounded LRU disk cache under
/// `~/Library/Caches/Aroha/PreInterp/`.
@MainActor @Observable
final class ArohaPreInterp {
    nonisolated static let shared = ArohaPreInterp()

    enum JobState: Equatable, Sendable {
        case idle
        case queued
        case working(progress: Double, stage: String)
        case ready(URL)
        case failed(String)
    }

    struct CachedEntry: Codable, Identifiable, Equatable, Sendable {
        var id: String
        var title: String
        var episodeLabel: String
        var fileName: String
        var targetFps: Int
        var byteSize: Int64
        var createdAt: Date
    }

    private struct IndexFile: Codable {
        var entries: [CachedEntry]
        var itemIds: [String: String]?
        var lastUsedAt: [String: Date]?
    }

    private struct LookupSnapshot: Sendable {
        var cacheDirPrefix: String
        var byKey: [String: URL]
        var byItemId: [String: URL]
    }

    private struct QueuedJob {
        let key: String
        let title: String
        let episodeLabel: String
        let itemId: String
        let fps: Int
    }

    nonisolated private static let fpsKey = "aroha.preinterp.fps"
    nonisolated private static let maxGBKey = "aroha.preinterp.maxGB"

    nonisolated static var cacheDir: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches/Aroha/PreInterp", isDirectory: true)
    }
    nonisolated private static var tmpDir: URL { cacheDir.appendingPathComponent("tmp", isDirectory: true) }
    nonisolated private static var indexURL: URL { cacheDir.appendingPathComponent("index.json") }

    var entries: [CachedEntry] = []
    var totalBytes: Int64 = 0
    var targetFps: Int = {
        let saved = UserDefaults.standard.integer(forKey: ArohaPreInterp.fpsKey)
        return (saved == 48 || saved == 60) ? saved : 60
    }() {
        didSet {
            let valid = (targetFps == 48 || targetFps == 60) ? targetFps : 60
            if valid != targetFps { targetFps = valid; return }
            UserDefaults.standard.set(targetFps, forKey: Self.fpsKey)
        }
    }
    var maxCacheGB: Double = {
        let obj = UserDefaults.standard.object(forKey: ArohaPreInterp.maxGBKey) as? Double
        return max(1.0, obj ?? 15.0)
    }() {
        didSet {
            let clamped = max(1.0, maxCacheGB)
            if clamped != maxCacheGB { maxCacheGB = clamped; return }
            UserDefaults.standard.set(maxCacheGB, forKey: Self.maxGBKey)
            enforceLRUCap()
        }
    }

    private var states: [String: JobState] = [:]
    private var itemIds: [String: String] = [:]
    private var lastUsedAt: [String: Date] = [:]
    private var pendingQueue: [QueuedJob] = []
    private var activeKey: String?
    private var activeTask: Task<Void, Never>?

    private let lookupLock = OSAllocatedUnfairLock(initialState: LookupSnapshot(
        cacheDirPrefix: ArohaPreInterp.normalizedDirPrefix(ArohaPreInterp.cacheDir),
        byKey: [:],
        byItemId: [:]
    ))

    nonisolated private init() {
        try? FileManager.default.createDirectory(at: Self.cacheDir, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: Self.tmpDir)
        let snapshot = Self.readDiskIndex()
        let prefix = Self.normalizedDirPrefix(Self.cacheDir)
        lookupLock.withLock { state in
            state.cacheDirPrefix = prefix
            state.byKey = snapshot.byKey
            state.byItemId = snapshot.byItemId
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                self.applyLoadedIndex(snapshot.entries, itemIds: snapshot.itemIds, lastUsedAt: snapshot.lastUsedAt)
            }
        } else {
            Task { @MainActor [self] in
                self.applyLoadedIndex(snapshot.entries, itemIds: snapshot.itemIds, lastUsedAt: snapshot.lastUsedAt)
            }
        }
    }

    func state(for key: String) -> JobState {
        if let s = states[key] { return s }
        if let entry = entries.first(where: { $0.id == key }), !entry.fileName.isEmpty {
            let url = Self.cacheDir.appendingPathComponent(entry.fileName)
            if FileManager.default.fileExists(atPath: url.path) {
                return .ready(url)
            }
        }
        return .idle
    }

    func enqueue(key: String, title: String, episodeLabel: String, itemId: String?) {
        let current = state(for: key)
        if case .queued = current { return }
        if case .working = current { return }
        if case .ready(let url) = current,
           FileManager.default.fileExists(atPath: url.path),
           entries.first(where: { $0.id == key })?.targetFps == targetFps {
            return
        }

        let resolvedId = Self.cleanItemId(itemId)
        guard let resolvedId, !resolvedId.isEmpty else {
            states[key] = .failed("无法解析影片直链（缺少媒体 ID）")
            return
        }
        guard ArohaEmby.server() != nil else {
            states[key] = .failed("无法解析影片直链（未配置 Emby 服务器或登录令牌）")
            return
        }

        let fps = (targetFps == 48 || targetFps == 60) ? targetFps : 60
        itemIds[key] = resolvedId
        states[key] = .queued
        if !entries.contains(where: { $0.id == key }) {
            entries.insert(
                CachedEntry(
                    id: key,
                    title: title,
                    episodeLabel: episodeLabel,
                    fileName: "",
                    targetFps: fps,
                    byteSize: 0,
                    createdAt: Date()
                ),
                at: 0
            )
        }
        pendingQueue.removeAll { $0.key == key }
        pendingQueue.append(QueuedJob(key: key, title: title, episodeLabel: episodeLabel, itemId: resolvedId, fps: fps))
        pumpQueue()
    }

    func cancel(key: String) {
        pendingQueue.removeAll { $0.key == key }
        if activeKey == key {
            activeTask?.cancel()
            activeTask = nil
            activeKey = nil
        }
        if let existing = entries.first(where: { $0.id == key }), !existing.fileName.isEmpty {
            let url = Self.cacheDir.appendingPathComponent(existing.fileName)
            if FileManager.default.fileExists(atPath: url.path) {
                states[key] = .ready(url)
                pumpQueue()
                return
            }
        }
        entries.removeAll { $0.id == key }
        states.removeValue(forKey: key)
        recomputeAndSaveIndex()
        pumpQueue()
    }

    func remove(key: String) {
        pendingQueue.removeAll { $0.key == key }
        if activeKey == key {
            activeTask?.cancel()
            activeTask = nil
            activeKey = nil
        }
        if let idx = entries.firstIndex(where: { $0.id == key }) {
            let fileName = entries[idx].fileName
            if !fileName.isEmpty {
                try? FileManager.default.removeItem(at: Self.cacheDir.appendingPathComponent(fileName))
            }
            entries.remove(at: idx)
        }
        itemIds.removeValue(forKey: key)
        lastUsedAt.removeValue(forKey: key)
        states.removeValue(forKey: key)
        recomputeAndSaveIndex()
        pumpQueue()
    }

    func clearAll() {
        pendingQueue.removeAll()
        activeTask?.cancel()
        activeTask = nil
        activeKey = nil
        for entry in entries where !entry.fileName.isEmpty {
            try? FileManager.default.removeItem(at: Self.cacheDir.appendingPathComponent(entry.fileName))
        }
        try? FileManager.default.removeItem(at: Self.tmpDir)
        entries = []
        totalBytes = 0
        itemIds = [:]
        lastUsedAt = [:]
        states = [:]
        recomputeAndSaveIndex()
    }

    nonisolated func localURL(forMediaKey key: String) -> URL? {
        let extracted = Self.extractItemId(from: key)
        let candidate: URL? = lookupLock.withLock { snap in
            if let direct = snap.byKey[key] { return direct }
            if let byId = snap.byItemId[key] { return byId }
            if let extracted {
                if let u = snap.byKey[extracted] { return u }
                if let u = snap.byItemId[extracted] { return u }
            }
            return nil
        }
        guard let url = candidate, FileManager.default.fileExists(atPath: url.path) else { return nil }
        Task { @MainActor in
            self.touchLRU(fileName: url.lastPathComponent)
        }
        return url
    }

    nonisolated func isPlayingPreInterpolated(path: String) -> Bool {
        let rawPath: String
        if path.hasPrefix("file://"), let parsed = URL(string: path) {
            rawPath = parsed.path
        } else {
            rawPath = path
        }
        guard !rawPath.isEmpty else { return false }
        let normalized = URL(fileURLWithPath: rawPath).standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = lookupLock.withLock { $0.cacheDirPrefix }
        return normalized.hasPrefix(prefix) && FileManager.default.fileExists(atPath: normalized)
    }

    // MARK: Queue & Persistence

    private func pumpQueue() {
        guard activeTask == nil, !pendingQueue.isEmpty else { return }
        let job = pendingQueue.removeFirst()
        activeKey = job.key
        states[job.key] = .working(progress: 0.0, stage: "准备下载")

        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runJob(job)
        }
    }

    private func runJob(_ job: QueuedJob) async {
        defer {
            if activeKey == job.key {
                activeKey = nil
                activeTask = nil
            }
            pumpQueue()
        }

        guard let (server, token) = ArohaEmby.server() else {
            states[job.key] = .failed("无法解析影片直链（未配置 Emby 服务器或登录令牌）")
            return
        }

        let safeBaseName = Self.sanitizedFileStem("\(job.key)_\(job.fps)fps")
        let workDir = Self.tmpDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            let finalURL = try await PreInterpWorker.process(
                serverURL: server.url,
                token: token,
                itemId: job.itemId,
                targetFps: job.fps,
                workDir: workDir,
                outputDir: Self.cacheDir,
                fileStem: safeBaseName
            ) { [weak self] progress, stage in
                Task { @MainActor [weak self] in
                    guard let self, self.activeKey == job.key else { return }
                    self.states[job.key] = .working(progress: min(1.0, max(0.0, progress)), stage: stage)
                }
            }

            let attrs = try? FileManager.default.attributesOfItem(atPath: finalURL.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let now = Date()
            let newEntry = CachedEntry(
                id: job.key,
                title: job.title,
                episodeLabel: job.episodeLabel,
                fileName: finalURL.lastPathComponent,
                targetFps: job.fps,
                byteSize: size,
                createdAt: now
            )

            if let old = entries.first(where: { $0.id == job.key }), !old.fileName.isEmpty, old.fileName != finalURL.lastPathComponent {
                try? FileManager.default.removeItem(at: Self.cacheDir.appendingPathComponent(old.fileName))
            }
            entries.removeAll { $0.id == job.key }
            entries.insert(newEntry, at: 0)
            itemIds[job.key] = job.itemId
            lastUsedAt[job.key] = now
            states[job.key] = .ready(finalURL)
            enforceLRUCap(protectKey: job.key)
            recomputeAndSaveIndex()
        } catch is CancellationError {
            try? FileManager.default.removeItem(at: workDir)
        } catch {
            try? FileManager.default.removeItem(at: workDir)
            if let existing = entries.first(where: { $0.id == job.key }), existing.fileName.isEmpty {
                entries.removeAll { $0.id == job.key }
            }
            states[job.key] = .failed(error.localizedDescription)
            recomputeAndSaveIndex()
        }
    }

    private func touchLRU(fileName: String) {
        guard let entry = entries.first(where: { $0.fileName == fileName }) else { return }
        lastUsedAt[entry.id] = Date()
        recomputeAndSaveIndex()
    }

    private func enforceLRUCap(protectKey: String? = nil) {
        let capBytes = Int64(maxCacheGB * 1024.0 * 1024.0 * 1024.0)
        var currentTotal = entries.reduce(Int64(0)) { $0 + $1.byteSize }
        guard currentTotal > capBytes else { return }

        let sortedVictims = entries
            .filter { !$0.fileName.isEmpty && $0.id != protectKey && $0.id != activeKey }
            .sorted {
                let d0 = lastUsedAt[$0.id] ?? $0.createdAt
                let d1 = lastUsedAt[$1.id] ?? $1.createdAt
                return d0 < d1
            }

        for victim in sortedVictims where currentTotal > capBytes {
            try? FileManager.default.removeItem(at: Self.cacheDir.appendingPathComponent(victim.fileName))
            entries.removeAll { $0.id == victim.id }
            itemIds.removeValue(forKey: victim.id)
            lastUsedAt.removeValue(forKey: victim.id)
            states.removeValue(forKey: victim.id)
            currentTotal -= victim.byteSize
        }
        recomputeAndSaveIndex()
    }

    private struct DiskSnapshot: Sendable {
        let entries: [CachedEntry]
        let itemIds: [String: String]
        let lastUsedAt: [String: Date]
        let byKey: [String: URL]
        let byItemId: [String: URL]
    }

    nonisolated private static func readDiskIndex() -> DiskSnapshot {
        var loaded: [CachedEntry] = []
        var loadedItemIds: [String: String] = [:]
        var loadedLastUsed: [String: Date] = [:]
        if let data = try? Data(contentsOf: indexURL) {
            if let idx = try? JSONDecoder().decode(IndexFile.self, from: data) {
                loaded = idx.entries
                loadedItemIds = idx.itemIds ?? [:]
                loadedLastUsed = idx.lastUsedAt ?? [:]
            } else if let plain = try? JSONDecoder().decode([CachedEntry].self, from: data) {
                loaded = plain
            }
        }

        var valid: [CachedEntry] = []
        var byKey: [String: URL] = [:]
        var byItemId: [String: URL] = [:]
        for var entry in loaded where !entry.fileName.isEmpty {
            let url = cacheDir.appendingPathComponent(entry.fileName)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            if let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value {
                entry.byteSize = size
            }
            valid.append(entry)
            byKey[entry.id] = url
            if let iid = loadedItemIds[entry.id] {
                byItemId[iid] = url
            }
            if loadedLastUsed[entry.id] == nil {
                loadedLastUsed[entry.id] = entry.createdAt
            }
        }
        return DiskSnapshot(entries: valid, itemIds: loadedItemIds, lastUsedAt: loadedLastUsed, byKey: byKey, byItemId: byItemId)
    }

    private func applyLoadedIndex(_ valid: [CachedEntry], itemIds loadedItemIds: [String: String], lastUsedAt loadedLastUsed: [String: Date]) {
        entries = valid
        itemIds = loadedItemIds
        lastUsedAt = loadedLastUsed
        for entry in valid {
            states[entry.id] = .ready(Self.cacheDir.appendingPathComponent(entry.fileName))
        }
        enforceLRUCap()
        recomputeAndSaveIndex()
    }

    private func recomputeAndSaveIndex() {
        let readyEntries = entries.filter { !$0.fileName.isEmpty }
        totalBytes = readyEntries.reduce(Int64(0)) { $0 + $1.byteSize }

        var byKey: [String: URL] = [:]
        var byItemId: [String: URL] = [:]
        for entry in readyEntries {
            let url = Self.cacheDir.appendingPathComponent(entry.fileName)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            byKey[entry.id] = url
            if let itemId = itemIds[entry.id] {
                byItemId[itemId] = url
            }
        }
        let prefix = Self.normalizedDirPrefix(Self.cacheDir)
        let snapshotByKey = byKey
        let snapshotByItemId = byItemId
        lookupLock.withLock { snap in
            snap.cacheDirPrefix = prefix
            snap.byKey = snapshotByKey
            snap.byItemId = snapshotByItemId
        }

        try? FileManager.default.createDirectory(at: Self.cacheDir, withIntermediateDirectories: true)
        let payload = IndexFile(entries: readyEntries, itemIds: itemIds, lastUsedAt: lastUsedAt)
        try? JSONEncoder().encode(payload).write(to: Self.indexURL, options: .atomic)
    }

    nonisolated private static func normalizedDirPrefix(_ dir: URL) -> String {
        let path = dir.standardizedFileURL.resolvingSymlinksInPath().path
        return path.hasSuffix("/") ? path : path + "/"
    }

    nonisolated private static func cleanItemId(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let idx = trimmed.lastIndex(of: ":") {
            let tail = String(trimmed[trimmed.index(after: idx)...])
            return tail.isEmpty ? nil : tail
        }
        return trimmed
    }

    nonisolated private static func extractItemId(from keyOrURL: String) -> String? {
        if let url = URL(string: keyOrURL), url.scheme != nil {
            let parts = url.pathComponents
            if let vIdx = parts.firstIndex(where: { $0.caseInsensitiveCompare("Videos") == .orderedSame }),
               vIdx + 2 < parts.count,
               parts[vIdx + 2].lowercased().hasPrefix("stream") {
                return parts[vIdx + 1]
            }
        }
        if let idx = keyOrURL.lastIndex(of: ":") {
            let tail = String(keyOrURL[keyOrURL.index(after: idx)...])
            if !tail.isEmpty { return tail }
        }
        return nil
    }

    nonisolated private static func sanitizedFileStem(_ s: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let mapped = s.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let res = String(mapped)
        return res.isEmpty ? UUID().uuidString : String(res.prefix(80))
    }
}

// MARK: - Offline Pre-Interpolation Pipeline Worker

private enum PreInterpWorker {
    private static let ffmpegPaths = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
    private static let ffprobePaths = ["/opt/homebrew/bin/ffprobe", "/usr/local/bin/ffprobe"]

    private enum PipelineError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            if case .message(let m) = self { return m }
            return nil
        }
    }

    private final class ProgressThrottle: @unchecked Sendable {
        private let lock = OSAllocatedUnfairLock(initialState: (time: CFAbsoluteTime(0), progress: -1.0, stage: ""))
        private let handler: @Sendable (Double, String) -> Void

        init(_ handler: @escaping @Sendable (Double, String) -> Void) {
            self.handler = handler
        }

        func report(_ progress: Double, _ stage: String, force: Bool = false) {
            let now = CFAbsoluteTimeGetCurrent()
            let shouldSend = lock.withLock { st -> Bool in
                if !force && stage == st.stage && abs(progress - st.progress) < 0.01 && (now - st.time) < 0.2 {
                    return false
                }
                st = (now, progress, stage)
                return true
            }
            if shouldSend { handler(progress, stage) }
        }
    }

    static func process(
        serverURL: String,
        token: String,
        itemId: String,
        targetFps: Int,
        workDir: URL,
        outputDir: URL,
        fileStem: String,
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let throttle = ProgressThrottle(onProgress)
        throttle.report(0.01, "下载片源", force: true)

        // 1. Download Emby direct stream (0.0 – 0.25)
        let (downloadedURL, extHint) = try await downloadEmbyStream(
            serverURL: serverURL,
            token: token,
            itemId: itemId,
            workDir: workDir
        ) { frac in
            throttle.report(frac * 0.25, "下载片源")
        }
        try Task.checkCancellation()
        throttle.report(0.25, "检查封装格式", force: true)

        let ffmpeg = ffmpegPaths.first { fm.isExecutableFile(atPath: $0) }
        let ffprobe = ffprobePaths.first { fm.isExecutableFile(atPath: $0) }
        let hasSubtitles = ffmpeg != nil && detectSubtitles(src: downloadedURL, ffprobe: ffprobe, ffmpeg: ffmpeg)
        let isMP4 = isMP4Container(url: downloadedURL, extHint: extHint)

        let readerSourceURL: URL
        var remuxAudioFromSrc = false
        if !isMP4 {
            guard let ffmpeg else {
                throw PipelineError.message("片源为非 MP4 封装，且未找到 /opt/homebrew/bin/ffmpeg 进行无损转封装")
            }
            throttle.report(0.25, "转封装为临时 MP4", force: true)
            let tmpMP4 = workDir.appendingPathComponent("input.mp4")
            do {
                try await runProcess(
                    executable: ffmpeg,
                    arguments: ["-y", "-i", downloadedURL.path, "-map", "0:v:0", "-map", "0:a:0?", "-c", "copy", tmpMP4.path]
                )
            } catch {
                try Task.checkCancellation()
                // Fallback when audio stream codec cannot be muxed into MP4 container (e.g. FLAC/PCM); remux audio from original in Stage D.
                try? fm.removeItem(at: tmpMP4)
                try await runProcess(
                    executable: ffmpeg,
                    arguments: ["-y", "-i", downloadedURL.path, "-map", "0:v:0", "-an", "-c:v", "copy", tmpMP4.path]
                )
                remuxAudioFromSrc = true
            }
            readerSourceURL = tmpMP4
        } else {
            readerSourceURL = downloadedURL
        }

        try Task.checkCancellation()

        // 2. Decode -> VTFrameProcessor -> HEVC Encode (0.25 – 0.92)
        let stageMP4 = workDir.appendingPathComponent("interp.mp4")
        let audioExcludedInStageC = try await interpolateAndEncode(
            sourceURL: readerSourceURL,
            outputURL: stageMP4,
            targetFps: targetFps
        ) { frac in
            throttle.report(0.25 + frac * 0.67, "VideoToolbox 补帧编码")
        }
        if audioExcludedInStageC { remuxAudioFromSrc = true }

        try Task.checkCancellation()

        // 3. Final remux with original subtitles/audio if ffmpeg is available (0.92 – 1.0)
        let finalURL: URL
        if let ffmpeg, hasSubtitles || remuxAudioFromSrc {
            throttle.report(0.92, "封装字幕与音轨", force: true)
            let destMKV = outputDir.appendingPathComponent("\(fileStem).mkv")
            let tmpMKV = workDir.appendingPathComponent("final.mkv")
            var args = ["-y", "-i", stageMP4.path, "-i", downloadedURL.path, "-map", "0:v:0"]
            if remuxAudioFromSrc {
                args += ["-map", "1:a?"]
            } else {
                args += ["-map", "0:a?"]
            }
            if hasSubtitles {
                args += ["-map", "1:s?"]
            }
            args += ["-c", "copy", tmpMKV.path]
            try await runProcess(executable: ffmpeg, arguments: args)
            try? fm.removeItem(at: destMKV)
            try fm.moveItem(at: tmpMKV, to: destMKV)
            finalURL = destMKV
        } else {
            throttle.report(0.96, "写入缓存", force: true)
            let destMP4 = outputDir.appendingPathComponent("\(fileStem).mp4")
            try? fm.removeItem(at: destMP4)
            try fm.moveItem(at: stageMP4, to: destMP4)
            finalURL = destMP4
        }

        throttle.report(1.0, "完成", force: true)
        return finalURL
    }

    // MARK: Step 1 — Emby Stream Download

    private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let destURL: URL
        let onProgress: @Sendable (Double) -> Void
        private let lock = NSLock()
        private var continuation: CheckedContinuation<(URL, String?), Error>?
        private var finished = false

        init(destURL: URL, onProgress: @escaping @Sendable (Double) -> Void, continuation: CheckedContinuation<(URL, String?), Error>) {
            self.destURL = destURL
            self.onProgress = onProgress
            self.continuation = continuation
        }

        private func finish(_ result: Result<(URL, String?), Error>) {
            lock.lock()
            guard !finished, let cont = continuation else { lock.unlock(); return }
            finished = true
            continuation = nil
            lock.unlock()
            cont.resume(with: result)
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didWriteData bytesWritten: Int64,
            totalBytesWritten: Int64,
            totalBytesExpectedToWrite: Int64
        ) {
            if totalBytesExpectedToWrite > 0 {
                onProgress(min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))))
            }
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                finish(.failure(PipelineError.message("下载失败（HTTP \(status)）")))
                return
            }
            do {
                try? FileManager.default.removeItem(at: destURL)
                try FileManager.default.moveItem(at: location, to: destURL)
                let hint = downloadTask.response?.suggestedFilename
                    ?? (downloadTask.response as? HTTPURLResponse)?.mimeType
                finish(.success((destURL, hint)))
            } catch {
                finish(.failure(error))
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            session.finishTasksAndInvalidate()
            if let error {
                finish(.failure(error))
            }
        }
    }

    private static func downloadEmbyStream(
        serverURL: String,
        token: String,
        itemId: String,
        workDir: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> (URL, String?) {
        let trimmedBase = serverURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encodedId = itemId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? itemId
        let encodedToken = token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? token

        var candidates = ["\(trimmedBase)/Videos/\(encodedId)/stream?static=true&api_key=\(encodedToken)"]
        if !trimmedBase.lowercased().hasSuffix("/emby") {
            candidates.append("\(trimmedBase)/emby/Videos/\(encodedId)/stream?static=true&api_key=\(encodedToken)")
        }

        let destURL = workDir.appendingPathComponent("source.bin")
        var lastError: Error = PipelineError.message("无法构建 Emby 下载地址")
        for urlString in candidates {
            guard let url = URL(string: urlString) else { continue }
            try Task.checkCancellation()
            do {
                return try await downloadOnce(url: url, token: token, destURL: destURL, onProgress: onProgress)
            } catch {
                if Task.isCancelled || error is CancellationError { throw CancellationError() }
                lastError = error
            }
        }
        throw lastError
    }

    private static func downloadOnce(
        url: URL,
        token: String,
        destURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> (URL, String?) {
        var req = URLRequest(url: url)
        req.timeoutInterval = 60
        req.setValue(token, forHTTPHeaderField: "X-Emby-Token")

        final class Box: @unchecked Sendable {
            var session: URLSession?
            var task: URLSessionDownloadTask?
        }
        let box = Box()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(URL, String?), Error>) in
                let delegate = DownloadDelegate(destURL: destURL, onProgress: onProgress, continuation: cont)
                let cfg = URLSessionConfiguration.default
                cfg.timeoutIntervalForRequest = 60
                cfg.timeoutIntervalForResource = 60 * 60 * 6
                let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
                let task = session.downloadTask(with: req)
                box.session = session
                box.task = task
                task.resume()
            }
        } onCancel: {
            box.task?.cancel()
            box.session?.invalidateAndCancel()
        }
    }

    private static func isMP4Container(url: URL, extHint: String?) -> Bool {
        if let hint = extHint?.lowercased() {
            if hint.contains("matroska") || hint.hasSuffix(".mkv") || hint.hasSuffix(".webm") { return false }
            if hint.hasSuffix(".mp4") || hint.hasSuffix(".m4v") || hint.hasSuffix(".mov") || hint.contains("video/mp4") {
                return true
            }
        }
        guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        let header = (try? fh.read(upToCount: 16)) ?? Data()
        if header.count >= 4 && header[0] == 0x1A && header[1] == 0x45 && header[2] == 0xDF && header[3] == 0xA3 {
            return false // EBML / MKV
        }
        if header.count >= 8, String(data: header.subdata(in: 4..<8), encoding: .ascii) == "ftyp" {
            return true
        }
        return false
    }

    private static func detectSubtitles(src: URL, ffprobe: String?, ffmpeg: String?) -> Bool {
        if let ffprobe {
            let out = runSyncOutput(executable: ffprobe, arguments: [
                "-v", "error", "-select_streams", "s", "-show_entries", "stream=index", "-of", "csv=p=0", src.path
            ])
            return !out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if let ffmpeg {
            let out = runSyncOutput(executable: ffmpeg, arguments: ["-i", src.path])
            return out.contains(": Subtitle:")
        }
        return false
    }

    private static func runSyncOutput(executable: String, arguments: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
            p.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }

    private static func runProcess(executable: String, arguments: [String]) async throws {
        final class ProcBox: @unchecked Sendable {
            let lock = NSLock()
            var process: Process?
            var cancelled = false
        }
        let box = ProcBox()

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments
                let errPipe = Pipe()
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = errPipe

                box.lock.lock()
                if box.cancelled {
                    box.lock.unlock()
                    cont.resume(throwing: CancellationError())
                    return
                }
                box.process = proc
                box.lock.unlock()

                proc.terminationHandler = { finishedProc in
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    box.lock.lock()
                    let wasCancelled = box.cancelled
                    box.process = nil
                    box.lock.unlock()
                    if wasCancelled {
                        cont.resume(throwing: CancellationError())
                    } else if finishedProc.terminationStatus == 0 {
                        cont.resume()
                    } else {
                        let tail = (String(data: errData, encoding: .utf8) ?? "")
                            .split(separator: "\n").suffix(4).joined(separator: " ")
                        cont.resume(throwing: PipelineError.message("ffmpeg 处理失败：\(tail)"))
                    }
                }

                do {
                    try proc.run()
                } catch {
                    box.lock.lock()
                    box.process = nil
                    box.lock.unlock()
                    cont.resume(throwing: error)
                }
            }
        } onCancel: {
            box.lock.lock()
            box.cancelled = true
            let proc = box.process
            box.lock.unlock()
            proc?.terminate()
        }
    }

    // MARK: Step 2 — AVAssetReader + VTFrameProcessor + AVAssetWriter

    private static func interpolateAndEncode(
        sourceURL: URL,
        outputURL: URL,
        targetFps: Int,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> Bool {
        guard #available(macOS 26.0, *) else {
            throw PipelineError.message("VideoToolbox 离线补帧需要 macOS 26 或更新系统")
        }

        let asset = AVURLAsset(url: sourceURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            throw PipelineError.message("未在视频文件中找到有效视频轨道")
        }
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let duration = try await asset.load(.duration)
        let naturalSize = try await videoTrack.load(.naturalSize)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let audioFormatHints: [CMFormatDescription] = if let audioTrack = audioTracks.first {
            try await audioTrack.load(.formatDescriptions)
        } else {
            []
        }

        let width = Int(naturalSize.width.rounded())
        let height = Int(naturalSize.height.rounded())
        guard width > 0, height > 0 else {
            throw PipelineError.message("视频分辨率无效（\(width)×\(height)）")
        }

        let durationSeconds = CMTimeGetSeconds(duration)
        let cancelFlag = OSAllocatedUnfairLock(initialState: false)
        let audioTrack = audioTracks.first
        let audioHint = audioFormatHints.first
        let assetBox = UncheckedBox(asset)
        let videoTrackBox = UncheckedBox(videoTrack)
        let audioTrackBox = UncheckedBox(audioTrack)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Bool, Error>) in
                DispatchQueue(label: "com.aroha.preinterp.vt", qos: .utility).async {
                    do {
                        let excludedAudio = try runSyncInterpolation(
                            asset: assetBox.value,
                            videoTrack: videoTrackBox.value,
                            audioTrack: audioTrackBox.value,
                            audioHint: audioHint,
                            width: width,
                            height: height,
                            transform: preferredTransform,
                            durationSeconds: durationSeconds.isFinite ? max(0.1, durationSeconds) : 0,
                            outputURL: outputURL,
                            targetFps: targetFps,
                            isCancelled: { cancelFlag.withLock { $0 } },
                            onProgress: onProgress
                        )
                        cont.resume(returning: excludedAudio)
                    } catch {
                        cont.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancelFlag.withLock { $0 = true }
        }
    }

    private struct UncheckedBox<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    @available(macOS 26.0, *)
    private static func runSyncInterpolation(
        asset: AVAsset,
        videoTrack: AVAssetTrack,
        audioTrack: AVAssetTrack?,
        audioHint: CMFormatDescription?,
        width: Int,
        height: Int,
        transform: CGAffineTransform,
        durationSeconds: Double,
        outputURL: URL,
        targetFps: Int,
        isCancelled: @escaping @Sendable () -> Bool,
        onProgress: @escaping @Sendable (Double) -> Void
    ) throws -> Bool {
        let reader = try AVAssetReader(asset: asset)
        let readerSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        let videoOut = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: readerSettings)
        videoOut.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOut) else {
            throw PipelineError.message("无法初始化 AVAssetReader 视频输出")
        }
        reader.add(videoOut)

        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 16_000_000,
                AVVideoExpectedSourceFrameRateKey: targetFps
            ]
        ]
        let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoIn.expectsMediaDataInRealTime = false
        videoIn.transform = transform
        guard writer.canAdd(videoIn) else {
            throw PipelineError.message("无法初始化 HEVC 硬件编码器")
        }
        writer.add(videoIn)

        let adaptorAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoIn, sourcePixelBufferAttributes: adaptorAttrs)

        // Optional audio passthrough
        var audioOut: AVAssetReaderTrackOutput?
        var audioIn: AVAssetWriterInput?
        var audioExcluded = false
        if let audioTrack {
            let aOut = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
            aOut.alwaysCopiesSampleData = false
            let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: audioHint)
            aIn.expectsMediaDataInRealTime = false
            if reader.canAdd(aOut) && writer.canAdd(aIn) {
                reader.add(aOut)
                writer.add(aIn)
                audioOut = aOut
                audioIn = aIn
            } else {
                audioExcluded = true
            }
        }

        // Configure VTFrameProcessor
        let useLowLatency = (targetFps == 48)
            && VTLowLatencyFrameInterpolationConfiguration.isSupported
            && width <= 1920 && height <= 1080
        let processor = VTFrameProcessor()
        let srcFormats: [OSType]
        let srcPool: CVPixelBufferPool?
        let dstPool: CVPixelBufferPool
        let out420vPool: CVPixelBufferPool
        var dstIs420v = false

        if useLowLatency {
            guard let cfg = VTLowLatencyFrameInterpolationConfiguration(
                frameWidth: width,
                frameHeight: height,
                numberOfInterpolatedFrames: 1
            ) else {
                throw PipelineError.message("无法初始化 VTLowLatencyFrameInterpolationConfiguration")
            }
            try processor.startSession(configuration: cfg)
            srcFormats = cfg.supportedPixelFormats
            srcPool = try makePool(from: cfg.sourcePixelBufferAttributes, width: width, height: height)
            dstPool = try makePool(from: cfg.destinationPixelBufferAttributes, width: width, height: height)
            dstIs420v = firstPixelFormat(cfg.destinationPixelBufferAttributes) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        } else {
            guard VTFrameRateConversionConfiguration.isSupported,
                  let cfg = VTFrameRateConversionConfiguration(
                      frameWidth: width,
                      frameHeight: height,
                      usePrecomputedFlow: false,
                      qualityPrioritization: .normal,
                      revision: VTFrameRateConversionConfiguration.defaultRevision
                  ) else {
                throw PipelineError.message("当前硬件不支持 VTFrameRateConversionConfiguration")
            }
            try processor.startSession(configuration: cfg)
            srcFormats = cfg.supportedPixelFormats
            srcPool = try makePool(from: cfg.sourcePixelBufferAttributes, width: width, height: height)
            dstPool = try makePool(from: cfg.destinationPixelBufferAttributes, width: width, height: height)
            dstIs420v = firstPixelFormat(cfg.destinationPixelBufferAttributes) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        }
        defer { processor.endSession() }

        out420vPool = try makePool(
            from: [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)],
            width: width,
            height: height
        )

        var xferSession: VTPixelTransferSession?
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &xferSession)
        defer {
            if let xferSession { VTPixelTransferSessionInvalidate(xferSession) }
        }

        guard reader.startReading() else {
            throw reader.error ?? PipelineError.message("AVAssetReader 启动失败")
        }
        guard writer.startWriting() else {
            throw writer.error ?? PipelineError.message("AVAssetWriter 启动失败")
        }
        writer.startSession(atSourceTime: .zero)

        // Pump audio concurrently if present
        let audioGroup = DispatchGroup()
        if let aOut = audioOut, let aIn = audioIn {
            audioGroup.enter()
            let audioQueue = DispatchQueue(label: "com.aroha.preinterp.audio", qos: .utility)
            let outBox = UncheckedBox(aOut)
            let inBox = UncheckedBox(aIn)
            let finishedBox = OSAllocatedUnfairLock(initialState: false)
            aIn.requestMediaDataWhenReady(on: audioQueue) {
                let aOut = outBox.value
                let aIn = inBox.value
                while aIn.isReadyForMoreMediaData {
                    if finishedBox.withLock({ $0 }) { return }
                    if isCancelled() {
                        if finishedBox.withLock({ let was = $0; $0 = true; return !was }) {
                            aIn.markAsFinished()
                            audioGroup.leave()
                        }
                        return
                    }
                    if let sample = aOut.copyNextSampleBuffer() {
                        aIn.append(sample)
                    } else {
                        if finishedBox.withLock({ let was = $0; $0 = true; return !was }) {
                            aIn.markAsFinished()
                            audioGroup.leave()
                        }
                        return
                    }
                }
            }
        }

        // Video interpolation loop
        var prevBuffer: CVPixelBuffer?
        var prevPTS: Double = 0
        var anchorPTS: Double = 0
        var nextGridIndex: Int64 = 0
        var lastWrittenPTS = CMTime(value: -1, timescale: 90000)
        let frameInterval = 1.0 / Double(targetFps)

        func writeFrame(_ buffer: CVPixelBuffer, ptsSeconds: Double) throws {
            while !videoIn.isReadyForMoreMediaData {
                if isCancelled() { throw CancellationError() }
                if writer.status == .failed {
                    throw writer.error ?? PipelineError.message("HEVC 编码写入失败")
                }
                Thread.sleep(forTimeInterval: 0.002)
            }
            var pts = CMTimeMakeWithSeconds(max(0.0, ptsSeconds), preferredTimescale: 90000)
            if CMTimeCompare(pts, lastWrittenPTS) <= 0 {
                pts = CMTimeAdd(lastWrittenPTS, CMTime(value: 1, timescale: 90000))
            }
            guard adaptor.append(buffer, withPresentationTime: pts) else {
                throw writer.error ?? PipelineError.message("HEVC 帧追加失败")
            }
            lastWrittenPTS = pts
        }

        func convertIfNeeded(_ src: CVPixelBuffer, acceptedFormats: [OSType], fallbackPool: CVPixelBufferPool?) -> CVPixelBuffer? {
            let fmt = CVPixelBufferGetPixelFormatType(src)
            if acceptedFormats.contains(fmt) { return src }
            guard let fallbackPool, let xferSession else { return nil }
            var conv: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, fallbackPool, &conv) == kCVReturnSuccess, let conv else { return nil }
            CVBufferPropagateAttachments(src, conv)
            guard VTPixelTransferSessionTransferImage(xferSession, from: src, to: conv) == noErr else { return nil }
            return conv
        }

        func synthesizePair(a: CVPixelBuffer, b: CVPixelBuffer, ta: Double, tb: Double, phases: [Float]) -> [CVPixelBuffer]? {
            guard let sa = convertIfNeeded(a, acceptedFormats: srcFormats, fallbackPool: srcPool),
                  let sb = convertIfNeeded(b, acceptedFormats: srcFormats, fallbackPool: srcPool) else { return nil }
            guard let fa = VTFrameProcessorFrame(buffer: sa, presentationTimeStamp: CMTimeMakeWithSeconds(ta, preferredTimescale: 90000)),
                  let fb = VTFrameProcessorFrame(buffer: sb, presentationTimeStamp: CMTimeMakeWithSeconds(tb, preferredTimescale: 90000)) else {
                return nil
            }

            var rawDstBuffers: [CVPixelBuffer] = []
            var dstFrames: [VTFrameProcessorFrame] = []
            for ph in phases {
                var dstPB: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, dstPool, &dstPB) == kCVReturnSuccess, let dstPB else { return nil }
                let t = CMTimeMakeWithSeconds(ta + Double(ph) * (tb - ta), preferredTimescale: 90000)
                guard let df = VTFrameProcessorFrame(buffer: dstPB, presentationTimeStamp: t) else { return nil }
                rawDstBuffers.append(dstPB)
                dstFrames.append(df)
            }

            let params: any VTFrameProcessorParameters
            if useLowLatency {
                guard let p = VTLowLatencyFrameInterpolationParameters(
                    sourceFrame: fb,
                    previousFrame: fa,
                    interpolationPhase: phases,
                    destinationFrames: dstFrames
                ) else { return nil }
                params = p
            } else {
                guard let p = VTFrameRateConversionParameters(
                    sourceFrame: fa,
                    nextFrame: fb,
                    opticalFlow: nil,
                    interpolationPhase: phases,
                    submissionMode: .sequential,
                    destinationFrames: dstFrames
                ) else { return nil }
                params = p
            }

            let sem = DispatchSemaphore(value: 0)
            final class ErrBox: @unchecked Sendable { var error: Error? }
            let errBox = ErrBox()
            processor.process(parameters: params) { _, err in
                errBox.error = err
                sem.signal()
            }
            sem.wait()
            if errBox.error != nil { return nil }

            var results: [CVPixelBuffer] = []
            for pb in rawDstBuffers {
                CVBufferPropagateAttachments(a, pb)
                if dstIs420v {
                    results.append(pb)
                } else if let xferSession {
                    var back: CVPixelBuffer?
                    if CVPixelBufferPoolCreatePixelBuffer(nil, out420vPool, &back) == kCVReturnSuccess,
                       let back,
                       VTPixelTransferSessionTransferImage(xferSession, from: pb, to: back) == noErr {
                        CVBufferPropagateAttachments(a, back)
                        results.append(back)
                    } else {
                        return nil
                    }
                } else {
                    return nil
                }
            }
            return results
        }

        while let sample = videoOut.copyNextSampleBuffer() {
            if isCancelled() {
                reader.cancelReading()
                writer.cancelWriting()
                audioGroup.wait()
                throw CancellationError()
            }
            guard let curBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let curPTS = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
            guard curPTS.isFinite else { continue }

            guard let prev = prevBuffer else {
                prevBuffer = curBuffer
                prevPTS = curPTS
                anchorPTS = curPTS
                nextGridIndex = 0
                continue
            }

            let dt = curPTS - prevPTS
            if !(dt > 0) || dt > 0.5 {
                if anchorPTS + Double(nextGridIndex) * frameInterval <= prevPTS + 1e-6 {
                    try writeFrame(prev, ptsSeconds: prevPTS)
                }
                prevBuffer = curBuffer
                prevPTS = curPTS
                anchorPTS = curPTS
                nextGridIndex = 0
                continue
            }

            let ratio = dt / frameInterval
            if ratio < 1.01 {
                if anchorPTS + Double(nextGridIndex) * frameInterval <= prevPTS + 1e-6 {
                    try writeFrame(prev, ptsSeconds: prevPTS)
                }
                prevBuffer = curBuffer
                prevPTS = curPTS
                anchorPTS = curPTS
                nextGridIndex = 0
                continue
            }

            var slotTimes: [Double] = []
            var slotSource: [CVPixelBuffer?] = []
            var synthPhases: [Float] = []
            var sceneChecked = false
            var isCut = false

            while slotTimes.count < 16 {
                let t = anchorPTS + Double(nextGridIndex) * frameInterval
                let ph = (t - prevPTS) / dt
                if ph >= 0.98 { break }
                nextGridIndex += 1
                if ph < -0.02 { continue }
                if ph <= 0.02 {
                    slotTimes.append(t)
                    slotSource.append(prev)
                    continue
                }
                if !sceneChecked {
                    isCut = detectSceneCut(prev, curBuffer)
                    sceneChecked = true
                }
                if isCut {
                    slotTimes.append(t)
                    slotSource.append(ph < 0.5 ? prev : curBuffer)
                } else {
                    slotTimes.append(t)
                    slotSource.append(nil)
                    synthPhases.append(Float(ph))
                }
            }

            let synthBuffers: [CVPixelBuffer]? = synthPhases.isEmpty ? [] : synthesizePair(
                a: prev,
                b: curBuffer,
                ta: prevPTS,
                tb: curPTS,
                phases: synthPhases
            )

            var synthIdx = 0
            for i in 0..<slotTimes.count {
                if let direct = slotSource[i] {
                    try writeFrame(direct, ptsSeconds: slotTimes[i])
                } else if let synthBuffers, synthIdx < synthBuffers.count {
                    try writeFrame(synthBuffers[synthIdx], ptsSeconds: slotTimes[i])
                    synthIdx += 1
                } else {
                    let ph = synthIdx < synthPhases.count ? synthPhases[synthIdx] : 0.5
                    try writeFrame(ph < 0.5 ? prev : curBuffer, ptsSeconds: slotTimes[i])
                    synthIdx += 1
                }
            }

            prevBuffer = curBuffer
            prevPTS = curPTS
            if durationSeconds > 0 {
                onProgress(min(1.0, max(0.0, curPTS / durationSeconds)))
            }
        }

        if let last = prevBuffer {
            if anchorPTS + Double(nextGridIndex) * frameInterval <= prevPTS + 1e-6 {
                try writeFrame(last, ptsSeconds: prevPTS)
            }
        }

        if reader.status == .failed {
            throw reader.error ?? PipelineError.message("视频解码失败")
        }

        videoIn.markAsFinished()
        audioGroup.wait()
        if isCancelled() {
            writer.cancelWriting()
            throw CancellationError()
        }

        let finishSem = DispatchSemaphore(value: 0)
        writer.finishWriting { finishSem.signal() }
        finishSem.wait()
        if writer.status != .completed {
            throw writer.error ?? PipelineError.message("封装输出文件失败")
        }
        return audioExcluded
    }

    private static func firstPixelFormat(_ attrs: [String: Any]) -> OSType? {
        let v = attrs[kCVPixelBufferPixelFormatTypeKey as String]
        if let arr = v as? [NSNumber], let first = arr.first { return OSType(first.uint32Value) }
        if let num = v as? NSNumber { return OSType(num.uint32Value) }
        return nil
    }

    private static func makePool(from attrs: [String: Any], width: Int, height: Int) throws -> CVPixelBufferPool {
        var dict = attrs
        dict[kCVPixelBufferWidthKey as String] = width
        dict[kCVPixelBufferHeightKey as String] = height
        if dict[kCVPixelBufferIOSurfacePropertiesKey as String] == nil {
            dict[kCVPixelBufferIOSurfacePropertiesKey as String] = [:] as [String: Any]
        }
        var pool: CVPixelBufferPool?
        let status = CVPixelBufferPoolCreate(nil, nil, dict as CFDictionary, &pool)
        guard status == kCVReturnSuccess, let pool else {
            throw PipelineError.message("无法创建 CVPixelBufferPool（\(status)）")
        }
        return pool
    }

    /// Sparse-grid Y + CbCr scene-cut detection on 420YpCbCr8BiPlanarVideoRange buffers.
    private static func detectSceneCut(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Bool {
        guard CVPixelBufferLockBaseAddress(a, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(a, .readOnly) }
        guard CVPixelBufferLockBaseAddress(b, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }

        guard let ya = CVPixelBufferGetBaseAddressOfPlane(a, 0)?.assumingMemoryBound(to: UInt8.self),
              let yb = CVPixelBufferGetBaseAddressOfPlane(b, 0)?.assumingMemoryBound(to: UInt8.self) else {
            return false
        }
        let sa = CVPixelBufferGetBytesPerRowOfPlane(a, 0)
        let sb = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        let w = CVPixelBufferGetWidthOfPlane(a, 0)
        let h = CVPixelBufferGetHeightOfPlane(a, 0)

        var ySum = 0
        var yCount = 0
        var y = 0
        while y < h {
            var x = 0
            while x < w {
                ySum += abs(Int(ya[y * sa + x]) - Int(yb[y * sb + x]))
                yCount += 1
                x += 16
            }
            y += 16
        }
        let meanY = yCount > 0 ? Double(ySum) / Double(yCount) : 0
        if meanY > 36.0 { return true }

        guard CVPixelBufferGetPlaneCount(a) >= 2, CVPixelBufferGetPlaneCount(b) >= 2,
              let ca = CVPixelBufferGetBaseAddressOfPlane(a, 1)?.assumingMemoryBound(to: UInt8.self),
              let cb = CVPixelBufferGetBaseAddressOfPlane(b, 1)?.assumingMemoryBound(to: UInt8.self) else {
            return false
        }
        let csa = CVPixelBufferGetBytesPerRowOfPlane(a, 1)
        let csb = CVPixelBufferGetBytesPerRowOfPlane(b, 1)
        let cw = CVPixelBufferGetWidthOfPlane(a, 1)
        let ch = CVPixelBufferGetHeightOfPlane(a, 1)

        var cSum = 0
        var cCount = 0
        var cy = 0
        while cy < ch {
            var cx = 0
            while cx < cw {
                let offA = cy * csa + cx * 2
                let offB = cy * csb + cx * 2
                cSum += abs(Int(ca[offA]) - Int(cb[offB]))
                cSum += abs(Int(ca[offA + 1]) - Int(cb[offB + 1]))
                cCount += 2
                cx += 8
            }
            cy += 8
        }
        let meanC = cCount > 0 ? Double(cSum) / Double(cCount) : 0
        return meanC > 20.0
    }
}
#endif
