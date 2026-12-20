import Foundation

// Bangumi (bgm.tv) API v0, ported from v1 `ArohaBangumi` (logic and wording unchanged). Foundation only: the net check
// compiles it standalone against the real API with the stored token.

/// A subject on the user's 在看 list.
struct BangumiSubject: Identifiable, Hashable, Sendable, Codable {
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
struct BangumiSeriesInfo: Equatable, Sendable {
    var subject: Int
    var title: String
    var score: Double?
    var rank: Int?
    var eps: Int
    var watched: Int?
    var status: String?
}

/// One main-story episode of a subject and whether the user has it 看过.
struct BangumiEpisode: Identifiable, Hashable, Sendable {
    var id: Int
    var ep: Int
    var name: String
    var watched: Bool
}

enum BangumiResult<T: Sendable>: Sendable {
    case ok(T)
    /// 401: the token is bad.
    case unauthorized
    case http(Int)
    case offline(String, timedOut: Bool)
}

struct BangumiAPI: Sendable {
    static let base = "https://api.bgm.tv"
    static let ua = "aroha/0.2 (https://aroha.win)"
    var token: String?

    func request(_ path: String, method: String = "GET", body: [String: Any]? = nil, timeout: TimeInterval = 15) async throws -> (Data, Int) {
        var r = URLRequest(url: URL(string: Self.base + path)!)
        r.httpMethod = method
        // Progress reads following a successful mark must not reuse a cached GET.
        if path.contains("/collections") { r.cachePolicy = .reloadIgnoringLocalCacheData }
        r.timeoutInterval = timeout
        r.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (d, resp) = try await URLSession.shared.data(for: r)
        return (d, (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }

    func json(_ path: String) async -> [String: Any]? {
        guard let (d, code) = try? await request(path), code == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }

    struct Me: Sendable { var username: String; var nickname: String? }

    func me() async -> BangumiResult<Me> {
        do {
            let (d, code) = try await request("/v0/me")
            if code == 200, let j = try JSONSerialization.jsonObject(with: d) as? [String: Any], let u = j["username"] as? String {
                return .ok(Me(username: u, nickname: j["nickname"] as? String))
            }
            return code == 401 ? .unauthorized : .http(code)
        } catch {
            return .offline(error.localizedDescription, timedOut: (error as? URLError)?.code == .timedOut)
        }
    }

    /// 在看 (type 3) anime of `user`: nil when it couldn't be read.
    func watching(user: String) async -> [BangumiSubject]? {
        guard let j = await json("/v0/users/\(user)/collections?subject_type=2&type=3&limit=100"),
              let list = j["data"] as? [[String: Any]] else { return nil }
        return list.compactMap { c in
            guard let s = c["subject"] as? [String: Any], let id = s["id"] as? Int else { return nil }
            let img = (s["images"] as? [String: Any]).flatMap { $0["large"] as? String ?? $0["common"] as? String }
            return BangumiSubject(id: id, name: s["name"] as? String ?? "", nameCN: s["name_cn"] as? String ?? "", image: img,
                                  eps: s["eps"] as? Int ?? 0, watched: c["ep_status"] as? Int ?? 0,
                                  score: (s["score"] as? Double) ?? (s["score"] as? Int).map(Double.init), date: s["date"] as? String)
        }
    }

    static func cnNumber(_ n: Int) -> String { n < 11 ? ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十"][n] : String(n) }

    /// A scored search for the series' (season's) subject (v1 logic). nil when nothing scores well enough.
    func searchSubject(series: String, original: String?, season: Int, year: Int?, episode: Int?) async -> Int? {
        var keys = season > 1 ? ["\(series) 第\(Self.cnNumber(season))季", "\(series) \(season)", "\(series) Season \(season)"] : [series]
        if let o = original, !o.isEmpty, o != series { keys.append(season > 1 ? "\(o) \(season)" : o) }
        let idx = episode ?? 1
        for k in keys where !k.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let (d, code) = try? await request("/v0/search/subjects?limit=10", method: "POST",
                                                      body: ["keyword": k, "filter": ["type": [2]]]),
                  code == 200,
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
            let candidates = list.filter { row in
                let titles = [row["name_cn"] as? String, row["name"] as? String].compactMap { $0 }
                return titles.contains { title in
                    if title.caseInsensitiveCompare(k) == .orderedSame { return true }
                    let (base, number) = Self.splitSeason(title)
                    return number == season && (base == series || base == original)
                }
            }.sorted { score($0) > score($1) }
            guard let best = candidates.first, score(best) >= 5, let id = best["id"] as? Int else { continue }
            guard candidates.dropFirst().first.map({ score($0) < score(best) }) ?? true else { return nil }
            return id
        }
        return nil
    }

    /// Score, rank, episode count; the user's progress and status when `user` is given.
    func info(subject sid: Int, user: String?) async -> BangumiSeriesInfo? {
        guard let s = await json("/v0/subjects/\(sid)") else { return nil }
        let rating = s["rating"] as? [String: Any]
        var out = BangumiSeriesInfo(subject: sid, title: (s["name_cn"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? s["name"] as? String ?? "",
                                    score: (rating?["score"] as? Double) ?? (rating?["score"] as? Int).map(Double.init),
                                    rank: rating?["rank"] as? Int,
                                    eps: s["eps"] as? Int ?? s["total_episodes"] as? Int ?? 0)
        if let u = user, let c = await json("/v0/users/\(u)/collections/\(sid)") {
            out.watched = c["ep_status"] as? Int
            out.status = [1: "想看", 2: "看过", 3: "在看", 4: "搁置", 5: "抛弃"][c["type"] as? Int ?? 0]
        }
        return out
    }

    /// Main-story episodes, with the user's 看过 marks when signed in.
    func episodes(subject sid: Int, signedIn: Bool) async -> [BangumiEpisode]? {
        if signedIn, let j = await json("/v0/users/-/collections/\(sid)/episodes?episode_type=0&limit=200"),
           let list = j["data"] as? [[String: Any]] {
            return list.compactMap { c in
                guard let e = c["episode"] as? [String: Any], let id = e["id"] as? Int else { return nil }
                let n = Self.int(e["ep"]) ?? Self.int(e["sort"]) ?? 0
                let name = (e["name_cn"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? e["name"] as? String ?? ""
                return BangumiEpisode(id: id, ep: n, name: name, watched: c["type"] as? Int == 2)
            }
        }
        guard let j = await json("/v0/episodes?subject_id=\(sid)&type=0&limit=200"), let list = j["data"] as? [[String: Any]] else { return nil }
        return list.compactMap { e in
            guard let id = e["id"] as? Int else { return nil }
            let name = (e["name_cn"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? e["name"] as? String ?? ""
            return BangumiEpisode(id: id, ep: Self.int(e["ep"]) ?? Self.int(e["sort"]) ?? 0, name: name, watched: false)
        }
    }

    /// The episode id of number `episode` in a subject (by `ep`, else by `sort`).
    func episodeId(subject sid: Int, episode: Int) async -> Int? {
        guard let j = await json("/v0/episodes?subject_id=\(sid)&type=0&limit=200"), let eps = j["data"] as? [[String: Any]] else { return nil }
        let e = eps.first { Self.int($0["ep"]) == episode } ?? eps.first { Self.int($0["sort"]) == episode }
        return e?["id"] as? Int
    }

    /// Only an authenticated collection can confirm a write. The public episode list has
    /// no per-user state, so it can't be a fallback here.
    func watched(subject sid: Int, episodeId eid: Int) async -> Bool? {
        guard let j = await json("/v0/users/-/collections/\(sid)/episodes?episode_type=0&limit=200"),
              let list = j["data"] as? [[String: Any]],
              let row = list.first(where: { ($0["episode"] as? [String: Any])?["id"] as? Int == eid }),
              let type = row["type"] as? Int else { return nil }
        return type == 2
    }

    enum MarkOutcome: Sendable { case done, failed(Int), offline, unconfirmed }

    /// Collects the subject as 在看 when it isn't collected yet (never downgrades 看过), then marks the episode 看过.
    func markEpisode(subject sid: Int, episodeId eid: Int, user: String?) async -> MarkOutcome {
        if let u = user, let (_, c) = try? await request("/v0/users/\(u)/collections/\(sid)"), c == 404 {
            _ = try? await request("/v0/users/-/collections/\(sid)", method: "POST", body: ["type": 3])
        }
        do {
            let (_, code) = try await request("/v0/users/-/collections/-/episodes/\(eid)", method: "PUT", body: ["type": 2])
            guard (200..<300).contains(code) else { return .failed(code) }
            return await watched(subject: sid, episodeId: eid) == true ? .done : .unconfirmed
        } catch {
            return .offline
        }
    }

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

    static func int(_ v: Any?) -> Int? {
        if let i = v as? Int { return i }
        if let d = v as? Double { return Int(d) }
        return nil
    }
}
