#if os(macOS)
import AppKit
import Foundation
import Observation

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

    struct Subject: Identifiable, Hashable, Sendable {
        var id: Int
        var name: String
        var nameCN: String
        var image: String?
        var eps: Int
        var watched: Int
        var score: Double?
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

    var user: String?
    var nickname: String?
    var userError: String?
    var checking = false
    var watching: [Subject] = []
    var loadingWatching = false
    var lastSync: String?
    var opening: Int?

    static let api = "https://api.bgm.tv"
    static let ua = "aroha/0.2 (https://aroha.win)"
    var token: String? { ArohaFiles.readSecret("bangumi_token") }
    var connected: Bool { user != nil }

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
            } else {
                user = nil
                userError = code == 401 ? "令牌无效或已过期，请重新生成" : "Bangumi 返回 HTTP \(code)"
            }
        } catch {
            user = nil
            userError = "连不上 Bangumi：\(error.localizedDescription)"
        }
    }

    /// Saves the token and checks it; nil on success, else what went wrong.
    func updateToken(_ t: String) async -> String? {
        do { try ArohaFiles.writeSecret("bangumi_token", t.trimmingCharacters(in: .whitespacesAndNewlines)) } catch {
            return error.localizedDescription
        }
        await refreshUser()
        if user != nil { await loadWatching() }
        return userError
    }

    func disconnect() {
        try? ArohaFiles.writeSecret("bangumi_token", nil)
        user = nil
        nickname = nil
        watching = []
    }

    /// 在看 (type 3) anime.
    func loadWatching() async {
        if user == nil { await refreshUser() }
        guard let u = user else { return }
        loadingWatching = true
        defer { loadingWatching = false }
        guard let j = await json("/v0/users/\(u)/collections?subject_type=2&type=3&limit=100"),
              let list = j["data"] as? [[String: Any]] else { return }
        watching = list.compactMap { c in
            guard let s = c["subject"] as? [String: Any], let id = s["id"] as? Int else { return nil }
            let img = (s["images"] as? [String: Any]).flatMap { $0["large"] as? String ?? $0["common"] as? String }
            return Subject(id: id, name: s["name"] as? String ?? "", nameCN: s["name_cn"] as? String ?? "", image: img,
                           eps: s["eps"] as? Int ?? 0, watched: c["ep_status"] as? Int ?? 0, score: s["score"] as? Double)
        }
    }

    // MARK: Series ↔ subject

    private var mapURL: URL { ArohaFiles.dir.appendingPathComponent("bangumi_map.json") }
    private func loadMap() -> [String: Int] { (try? JSONDecoder().decode([String: Int].self, from: Data(contentsOf: mapURL))) ?? [:] }
    private func saveMap(_ m: [String: Int]) { try? JSONEncoder().encode(m).write(to: mapURL, options: .atomic) }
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
#endif
