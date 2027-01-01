import Foundation

// Bangumi (bgm.tv) API v0, ported from v1 `ArohaBangumi` (logic and wording unchanged). Foundation only: the net check
// compiles it standalone against the real API with the stored token.

/// A subject on the user's 在看 list.
public struct BangumiSubject: Identifiable, Hashable, Sendable, Codable {
    public var id: Int
    var name: String
    var nameCN: String
    public var image: String?
    public var eps: Int
    public var watched: Int
    var score: Double?
    /// First air date, "2024-04-08".
    var date: String? = nil
    public var display: String { nameCN.isEmpty ? name : nameCN }
}

extension BangumiSubject {
    /// A v0 subject object. The score is `score` inside a collection row, `rating.score` in a full subject.
    init?(json s: [String: Any], watched: Int = 0) {
        guard let id = s["id"] as? Int else { return nil }
        let img = (s["images"] as? [String: Any]).flatMap { $0["large"] as? String ?? $0["common"] as? String }
        let score = s["score"] ?? (s["rating"] as? [String: Any])?["score"]
        self.init(id: id, name: s["name"] as? String ?? "", nameCN: s["name_cn"] as? String ?? "", image: img,
                  eps: s["eps"] as? Int ?? 0, watched: watched,
                  score: (score as? Double) ?? (score as? Int).map(Double.init), date: s["date"] as? String)
    }
}

/// The series' state on Bangumi as the detail page shows it.
public struct BangumiSeriesInfo: Equatable, Sendable {
    public var subject: Int
    public var title: String
    public var score: Double?
    public var rank: Int?
    public var eps: Int
    public var watched: Int?
    public var status: String?
    var year: Int? = nil
}

/// How a subject stands in the user's collection, with Bangumi's numbers.
public enum BangumiCollection: Int, CaseIterable, Sendable {
    case wish = 1, done, doing, onHold, dropped

    public var title: String {
        switch self {
        case .wish: "想看"
        case .done: "看过"
        case .doing: "在看"
        case .onHold: "搁置"
        case .dropped: "抛弃"
        }
    }
}

/// One main-story episode of a subject and whether the user has it 看过.
public struct BangumiEpisode: Identifiable, Hashable, Sendable {
    public var id: Int
    /// Number shown: within the subject, or the series-wide one when Bangumi has no other.
    public var ep: Int
    /// The number within the subject as Bangumi sends it.
    var number: Int?
    /// The number across the whole series (a second season can start at 29).
    var sort: Double?
    public var name: String
    public var watched: Bool
    var aired: Date? = nil
}

enum BangumiResult<T: Sendable>: Sendable {
    case ok(T)
    /// 401: the token is bad.
    case unauthorized
    case http(Int)
    case offline(String, timedOut: Bool)
}

public struct BangumiAPI: Sendable {
    static let base = "https://api.bgm.tv"
    static let ua = "aroha/0.2 (https://aroha.win)"
    var token: String?
    var web = URLSession.shared

    /// `fresh`: skip the URL cache for this one request.
    func request(_ path: String, method: String = "GET", body: [String: Any]? = nil, timeout: TimeInterval = 15,
                 fresh: Bool = false) async throws -> (Data, Int) {
        var r = URLRequest(url: URL(string: Self.base + path)!)
        r.httpMethod = method
        // Progress reads following a successful mark must not reuse a cached GET.
        if fresh || path.contains("/collections") { r.cachePolicy = .reloadIgnoringLocalCacheData }
        r.timeoutInterval = timeout
        r.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (d, resp) = try await web.data(for: r)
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

    /// 在看 (type 3) anime of `user`. Some networks need about 24 s for this one request, so it waits 30 s; it is sent
    /// once more only when another try could be answered differently.
    func watching(user: String) async -> BangumiResult<[BangumiSubject]> {
        var failure = BangumiResult<[BangumiSubject]>.offline("", timedOut: false)
        for attempt in 1...2 {
            do {
                let (d, code) = try await request("/v0/users/\(user)/collections?subject_type=2&type=3&limit=100", timeout: 30)
                if code == 200, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   let list = j["data"] as? [[String: Any]] {
                    return .ok(list.compactMap { c in
                        (c["subject"] as? [String: Any]).flatMap { BangumiSubject(json: $0, watched: c["ep_status"] as? Int ?? 0) }
                    })
                }
                failure = code == 401 ? .unauthorized : .http(code)
                // 401, 403, 404, an unreadable answer and the like stay as they are however often they are asked.
                guard code >= 500 || code == 408 || code == 429 else { break }
            } catch {
                failure = .offline(error.localizedDescription, timedOut: (error as? URLError)?.code == .timedOut)
            }
            guard attempt == 1, (try? await Task.sleep(for: .seconds(1))) != nil else { break }
        }
        return failure
    }

    /// Anime only, like the 在看 list: a novel or live-action entry of the same title must not be linked to a season.
    public func subject(_ sid: Int) async -> BangumiSubject? {
        guard let j = await json("/v0/subjects/\(sid)"), j["type"] as? Int == 2 else { return nil }
        return BangumiSubject(json: j)
    }

    static func cnNumber(_ n: Int) -> String { n < 11 ? ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十"][n] : String(n) }

    /// A scored search for the series' (season's) subject (v1 logic). nil when nothing scores well enough.
    func searchSubject(series: String, original: String?, season: Int, year: Int?, episode: Int?) async -> (id: Int, title: String)? {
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
            return (id, Self.title(best))
        }
        return nil
    }

    /// Score, rank, episode count; the user's progress and status when `user` is given.
    public func info(subject sid: Int, user: String?) async -> BangumiSeriesInfo? {
        guard let s = await json("/v0/subjects/\(sid)") else { return nil }
        let rating = s["rating"] as? [String: Any]
        var out = BangumiSeriesInfo(subject: sid, title: Self.title(s),
                                    score: (rating?["score"] as? Double) ?? (rating?["score"] as? Int).map(Double.init),
                                    rank: rating?["rank"] as? Int,
                                    eps: s["eps"] as? Int ?? s["total_episodes"] as? Int ?? 0,
                                    year: (s["date"] as? String).flatMap { Int($0.prefix(4)) })
        if let u = user, let c = await json("/v0/users/\(u)/collections/\(sid)") {
            out.watched = c["ep_status"] as? Int
            out.status = (c["type"] as? Int).flatMap(BangumiCollection.init)?.title
        }
        return out
    }

    /// The subject's number of episodes as Bangumi has it now (0: unknown); nil when it couldn't be read.
    func freshEpisodeTotal(subject sid: Int) async -> Int? {
        guard let (d, code) = try? await request("/v0/subjects/\(sid)", fresh: true), code == 200,
              let s = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
        return s["eps"] as? Int ?? s["total_episodes"] as? Int ?? 0
    }

    /// The Chinese name, else the original one.
    private static func title(_ j: [String: Any]) -> String {
        (j["name_cn"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? j["name"] as? String ?? ""
    }

    // MARK: Episodes

    private struct Failure: Error { let code: Int }

    /// Every row of a paged list. One missing page fails the read: part of a list must not decide which chapter is meant.
    private func rows(_ path: String) async throws -> [[String: Any]] {
        var out: [[String: Any]] = []
        while true {
            let (d, code) = try await request("\(path)&limit=200&offset=\(out.count)")
            guard code == 200, let j = try JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let page = j["data"] as? [[String: Any]] else { throw Failure(code: code) }
            out += page
            guard !page.isEmpty, out.count < (j["total"] as? Int ?? 0) else { return out }
        }
    }

    private static func episode(_ e: [String: Any], watched: Bool) -> BangumiEpisode? {
        guard let id = e["id"] as? Int else { return nil }
        return BangumiEpisode(id: id, ep: int(e["ep"]) ?? int(e["sort"]) ?? 0, number: int(e["ep"]), sort: e["sort"] as? Double,
                              name: title(e), watched: watched,
                              aired: (e["airdate"] as? String).flatMap { try? Date($0, strategy: .iso8601.year().month().day()) })
    }

    /// `notCollected`: Bangumi has no list for this user. `failed(nil)`: no answer.
    enum UserEpisodes: Sendable { case ok([BangumiEpisode]), notCollected, failed(Int?) }

    /// Main-story episodes with the user's 看过 marks. Only this list can confirm a write: the public one has no user state.
    func userEpisodes(subject sid: Int) async -> UserEpisodes {
        do {
            let list = try await rows("/v0/users/-/collections/\(sid)/episodes?episode_type=0")
            guard !list.isEmpty else { return .notCollected }
            return .ok(list.compactMap { c in
                (c["episode"] as? [String: Any]).flatMap { Self.episode($0, watched: c["type"] as? Int == 2) }
            })
        } catch let failure as Failure {
            return failure.code == 404 ? .notCollected : .failed(failure.code)
        } catch {
            return .failed(nil)
        }
    }

    /// Main-story episodes without any user state.
    public func publicEpisodes(subject sid: Int) async -> [BangumiEpisode]? {
        guard let list = try? await rows("/v0/episodes?subject_id=\(sid)&type=0") else { return nil }
        return list.compactMap { Self.episode($0, watched: false) }
    }

    struct Sequel: Sendable { var id: Int; var title: String }

    /// The anime Bangumi names as this subject's 续集; nil when it couldn't be read.
    func sequels(of sid: Int) async -> [Sequel]? {
        guard let (d, code) = try? await request("/v0/subjects/\(sid)/subjects"), code == 200,
              let list = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] else { return nil }
        return list.compactMap { s in
            guard s["relation"] as? String == "续集", s["type"] as? Int == 2, let id = s["id"] as? Int else { return nil }
            return Sequel(id: id, title: Self.title(s))
        }
    }

    /// `unread`: whether the subject is collected couldn't be read, which says nothing about the episodes. `outdated`: they
    /// aren't these any more.
    enum WriteOutcome: Sendable { case sent, failed(Int), unread(Int), offline, outdated }

    /// Collects the subject, or changes how it is collected.
    func collect(subject sid: Int, as kind: BangumiCollection) async -> WriteOutcome {
        guard let (_, code) = try? await request("/v0/users/-/collections/\(sid)", method: "POST", body: ["type": kind.rawValue])
        else { return .offline }
        return (200..<300).contains(code) ? .sent : .failed(code)
    }

    /// Marks episodes of one subject 看过, or clears the mark. Marking first collects the subject as 在看 when it isn't
    /// collected yet (never downgrades 看过); clearing never collects. `isStill` is asked right before anything is changed.
    func setEpisodes(subject sid: Int, ids: [Int], watched: Bool, user: String, isStill: @MainActor () -> Bool = { true }) async -> WriteOutcome {
        if watched {
            guard let (_, state) = try? await request("/v0/users/\(user)/collections/\(sid)") else { return .offline }
            guard await isStill() else { return .outdated }
            if state == 404 {
                guard let (_, made) = try? await request("/v0/users/-/collections/\(sid)", method: "POST", body: ["type": 3])
                else { return .offline }
                guard (200..<300).contains(made) else { return .failed(made) }
                guard await isStill() else { return .outdated }
            } else if !(200..<300).contains(state) {
                return .unread(state)
            }
        }
        let type = watched ? 2 : 0
        do {
            let code: Int
            if ids.count == 1 {
                code = try await request("/v0/users/-/collections/-/episodes/\(ids[0])", method: "PUT", body: ["type": type]).1
            } else {
                code = try await request("/v0/users/-/collections/\(sid)/episodes", method: "PATCH",
                                         body: ["episode_id": ids, "type": type]).1
            }
            return (200..<300).contains(code) ? .sent : .failed(code)
        } catch {
            return .offline
        }
    }

    /// A Bangumi title split into the series' name and its season: 「幼女战记 第二季」→ (幼女战记, 2), 「… 2nd Season」,
    /// 「…Ⅱ」, 「… Season 3」; anything else is season 1.
    public static func splitSeason(_ title: String) -> (String, Int) {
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
