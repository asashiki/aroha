import Foundation
import ArohaKit

public struct EmbyError: Error, LocalizedError, Sendable {
    public var message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

/// Collapses identical failures into one log line per minute ("x N"), instead of flooding the log
/// the way Tigerest's web shell did (≈1M `Failed to fetch` in 6 minutes).
public final class ErrorAggregator: @unchecked Sendable {
    public static let shared = ErrorAggregator()
    private let lock = NSLock()
    private var counts: [String: (n: Int, first: Date)] = [:]
    private var lastFlush = Date()

    public func record(_ raw: String) {
        let key = raw.replacingOccurrences(of: "[0-9a-f]{32}", with: "<id>", options: .regularExpression)
        lock.lock(); defer { lock.unlock() }
        let c = counts[key] ?? (0, Date()); counts[key] = (c.n + 1, c.first)
        if c.n == 0 { Log.fmt("[aroha.emby] %@", key) }
        if Date().timeIntervalSince(lastFlush) > 60 {
            for (k, v) in counts where v.n > 1 { Log.fmt("[aroha.emby] %@ ×%d (近 1 分钟)", k, v.n) }
            counts.removeAll(); lastFlush = Date()
        }
    }
}

/// Native Emby API client — no WebView. Exponential backoff on transient failures, request de-dup.
public final class EmbyClient: @unchecked Sendable {
    public let server: EmbyServer
    let token: String
    /// One UA for API calls, the PlaybackInfo → 302 hop and mpv: the CDN link is bound to it.
    public static let userAgent = "Aroha/0.1 (Macintosh; mpv)"
    static var deviceId: String {
        let k = "aroha.deviceId"
        if let v = UserDefaults.standard.string(forKey: k) { return v }
        let v = UUID().uuidString.lowercased(); UserDefaults.standard.set(v, forKey: k); return v
    }
    static func authHeader(token: String?) -> String {
        var s = "MediaBrowser Client=\"Aroha\", Device=\"Mac\", DeviceId=\"\(deviceId)\", Version=\"0.1.0\""
        if let t = token { s += ", Token=\"\(t)\"" }
        return s
    }

    let session: URLSession
    private let inflightLock = NSLock()
    private var inflight: [String: Task<Data, Error>] = [:]

    public init(server: EmbyServer, token: String) {
        self.server = server; self.token = token
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.httpAdditionalHeaders = ["User-Agent": Self.userAgent]
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)
    }

    // MARK: login

    public static func login(url raw: String, user: String, password: String) async throws -> (EmbyServer, String) {
        var base = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !base.hasPrefix("http") { base = "https://" + base }
        while base.hasSuffix("/") { base.removeLast() }
        guard let u = URL(string: base + "/Users/AuthenticateByName") else { throw EmbyError("服务器地址无效") }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(authHeader(token: nil), forHTTPHeaderField: "X-Emby-Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["Username": user, "Pw": password])
        let (d, resp) = try await retrying("login") { try await URLSession.shared.data(for: req) }
        guard let http = resp as? HTTPURLResponse else { throw EmbyError("无响应") }
        if http.statusCode == 401 { throw EmbyError("用户名或密码错误") }
        guard http.statusCode == 200, let j = try JSONSerialization.jsonObject(with: d) as? [String: Any],
              let tok = j["AccessToken"] as? String, let usr = j["User"] as? [String: Any],
              let uid = usr["Id"] as? String else { throw EmbyError("登录失败（HTTP \(http.statusCode)）") }
        let sid = (j["ServerId"] as? String) ?? base
        var name = (usr["Name"] as? String) ?? user
        var serverName = URL(string: base)?.host ?? base
        // Server display name (public endpoint, no token).
        if let info = URL(string: base + "/System/Info/Public"),
           let (id, _) = try? await URLSession.shared.data(from: info),
           let ij = try? JSONSerialization.jsonObject(with: id) as? [String: Any], let n = ij["ServerName"] as? String { serverName = n }
        if name.isEmpty { name = user }
        return (EmbyServer(id: sid, name: serverName, url: base, userId: uid, userName: name), tok)
    }

    /// Adopt an existing access token (dev/agent path): verifies it against the server first.
    public static func adopt(url raw: String, token: String, userId: String) async throws -> EmbyServer {
        var base = raw; while base.hasSuffix("/") { base.removeLast() }
        guard let info = URL(string: base + "/System/Info/Public") else { throw EmbyError("服务器地址无效") }
        let (id, _) = try await retrying("info") { try await URLSession.shared.data(from: info) }
        let ij = (try? JSONSerialization.jsonObject(with: id) as? [String: Any]) ?? [:]
        var req = URLRequest(url: URL(string: base + "/Users/\(userId)")!)
        req.setValue(token, forHTTPHeaderField: "X-Emby-Token")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (ud, ur) = try await retrying("user") { try await URLSession.shared.data(for: req) }
        guard (ur as? HTTPURLResponse)?.statusCode == 200, let uj = try JSONSerialization.jsonObject(with: ud) as? [String: Any] else {
            throw EmbyError("令牌无效或已过期")
        }
        return EmbyServer(id: (ij["Id"] as? String) ?? base, name: (ij["ServerName"] as? String) ?? (URL(string: base)?.host ?? base),
                          url: base, userId: userId, userName: (uj["Name"] as? String) ?? "")
    }

    // MARK: transport

    static func retrying<T>(_ what: String, attempts: Int = 4, _ op: () async throws -> (T, URLResponse)) async throws -> (T, URLResponse) {
        var delay: UInt64 = 400_000_000
        var lastError: Error = EmbyError("请求失败")
        for i in 0..<attempts {
            do {
                let (v, r) = try await op()
                if let h = r as? HTTPURLResponse, (500...599).contains(h.statusCode), i < attempts - 1 {
                    ErrorAggregator.shared.record("\(what): HTTP \(h.statusCode)")
                } else { return (v, r) }
            } catch {
                lastError = error
                let ns = error as NSError
                ErrorAggregator.shared.record("\(what): \(ns.domain) \(ns.code)")
                if ns.code == NSURLErrorCancelled { throw error }
            }
            try? await Task.sleep(nanoseconds: delay)
            delay = min(delay * 2, 6_000_000_000)
        }
        throw lastError
    }

    func url(_ path: String, _ q: [String: String] = [:]) -> URL {
        var c = URLComponents(string: server.url + path)!
        if !q.isEmpty { c.queryItems = q.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return c.url!
    }

    func request(_ path: String, _ q: [String: String] = [:], method: String = "GET", body: Any? = nil) -> URLRequest {
        var r = URLRequest(url: url(path, q))
        r.httpMethod = method
        r.setValue(token, forHTTPHeaderField: "X-Emby-Token")
        r.setValue(Self.authHeader(token: token), forHTTPHeaderField: "X-Emby-Authorization")
        if let b = body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: b)
        }
        return r
    }

    /// GET with de-duplication of identical concurrent requests.
    func get(_ path: String, _ q: [String: String] = [:]) async throws -> Data {
        let key = url(path, q).absoluteString
        let req = request(path, q)
        let t: Task<Data, Error> = inflightLock.withLock {
            if let t = inflight[key] { return t }
            let t = Task<Data, Error> { [session] in
                let (d, r) = try await Self.retrying(path.split(separator: "/").prefix(3).joined(separator: "/")) { try await session.data(for: req) }
                guard let h = r as? HTTPURLResponse, h.statusCode == 200 else {
                    throw EmbyError("HTTP \((r as? HTTPURLResponse)?.statusCode ?? 0)")
                }
                return d
            }
            inflight[key] = t
            return t
        }
        defer { inflightLock.withLock { inflight[key] = nil } }
        return try await t.value
    }

    static let fields = "PrimaryImageAspectRatio,Overview,ProductionYear,ParentId,BasicSyncInfo"
    static let imageQ = ["EnableImageTypes": "Primary,Backdrop,Thumb", "ImageTypeLimit": "1"]

    // MARK: library

    public func home() async throws -> HomeSnapshot {
        async let r = get("/Users/\(server.userId)/Items/Resume",
                          ["Limit": "16", "MediaTypes": "Video", "Fields": Self.fields, "Recursive": "true"].merging(Self.imageQ) { a, _ in a })
        async let l = get("/Users/\(server.userId)/Items/Latest",
                          ["Limit": "24", "Fields": Self.fields, "GroupItems": "true"].merging(Self.imageQ) { a, _ in a })
        var s = HomeSnapshot()
        s.resume = try JSONDecoder().decode(ItemsPage.self, from: try await r).Items
        s.latest = try JSONDecoder().decode([EmbyItem].self, from: try await l)
        s.views = try? await views()
        s.updated = Date()
        return s
    }

    public func views() async throws -> [EmbyItem] {
        try JSONDecoder().decode(ItemsPage.self, from: try await get("/Users/\(server.userId)/Views")).Items
    }

    public func libraryItems(_ parentId: String, start: Int = 0, limit: Int = 200) async throws -> ItemsPage {
        try JSONDecoder().decode(ItemsPage.self, from: try await get("/Users/\(server.userId)/Items",
            ["ParentId": parentId, "Recursive": "true", "IncludeItemTypes": "Series,Movie",
             "SortBy": "SortName", "SortOrder": "Ascending", "StartIndex": "\(start)", "Limit": "\(limit)", "Fields": Self.fields]
                .merging(Self.imageQ) { a, _ in a }))
    }

    public func search(_ term: String, limit: Int = 40) async throws -> [EmbyItem] {
        try JSONDecoder().decode(ItemsPage.self, from: try await get("/Users/\(server.userId)/Items",
            ["SearchTerm": term, "Recursive": "true", "IncludeItemTypes": "Series,Movie",
             "Limit": "\(limit)", "Fields": Self.fields].merging(Self.imageQ) { a, _ in a })).Items
    }

    public func item(_ id: String) async throws -> EmbyItem {
        try JSONDecoder().decode(EmbyItem.self, from: try await get("/Users/\(server.userId)/Items/\(id)", ["Fields": Self.fields]))
    }

    public func seriesDetail(_ seriesId: String) async throws -> SeriesDetail {
        let series = try await item(seriesId)
        let seasons = try JSONDecoder().decode(ItemsPage.self, from: try await get("/Shows/\(seriesId)/Seasons",
            ["UserId": server.userId, "Fields": Self.fields].merging(Self.imageQ) { a, _ in a })).Items
        let eps = try JSONDecoder().decode(ItemsPage.self, from: try await get("/Shows/\(seriesId)/Episodes",
            ["UserId": server.userId, "Fields": Self.fields].merging(Self.imageQ) { a, _ in a })).Items
        var by: [String: [EmbyItem]] = [:]
        for e in eps { by[e.SeasonId ?? "_", default: []].append(e) }
        return SeriesDetail(series: series, seasons: seasons, episodes: by, updated: Date())
    }

    public func imageData(_ ref: ImageRef) async throws -> Data {
        var r = URLRequest(url: URL(string: server.url + ref.path())!)
        r.setValue(token, forHTTPHeaderField: "X-Emby-Token")
        let (d, resp) = try await Self.retrying("image", attempts: 3) { try await session.data(for: r) }
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw EmbyError("image") }
        return d
    }

    // MARK: playback — PlaybackInfo → DirectStreamUrl → 302 → same UA to mpv

    public struct Playback: Sendable {
        public var url: String          // final (CDN) URL handed to mpv — contains signed query, never log it
        public var userAgent: String
        public var playSessionId: String?
        public var mediaSourceId: String?
    }

    final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse,
                        newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    public func playback(itemId: String) async throws -> Playback {
        let profile: [String: Any] = ["DeviceProfile": ["MaxStreamingBitrate": 200_000_000, "DirectPlayProfiles": [["Type": "Video"]]]]
        let req = request("/Items/\(itemId)/PlaybackInfo",
                          ["UserId": server.userId, "IsPlayback": "true", "AutoOpenLiveStream": "true"], method: "POST", body: profile)
        let (d, r) = try await Self.retrying("PlaybackInfo") { try await session.data(for: req) }
        guard (r as? HTTPURLResponse)?.statusCode == 200,
              let j = try JSONSerialization.jsonObject(with: d) as? [String: Any],
              let sources = j["MediaSources"] as? [[String: Any]], let ms = sources.first else { throw EmbyError("PlaybackInfo 没有返回可播放的片源") }
        let sess = j["PlaySessionId"] as? String
        var stream: String
        if let ds = ms["DirectStreamUrl"] as? String, !ds.isEmpty {
            stream = ds.hasPrefix("http") ? ds : server.url + (ds.hasPrefix("/") ? ds : "/" + ds)
        } else if let path = ms["Path"] as? String, path.hasPrefix("http") {
            stream = path
        } else {
            throw EmbyError("服务器没有给出直链（DirectStreamUrl 为空）")
        }
        if !stream.contains("api_key=") { stream += (stream.contains("?") ? "&" : "?") + "api_key=\(token)" }

        // Resolve the 302 ourselves (retry/backoff around flaky TLS), keep the same UA for mpv.
        var final = stream
        let ns = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        defer { ns.finishTasksAndInvalidate() }
        var hop = URLRequest(url: URL(string: stream)!)
        hop.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        hop.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        if let (_, hr) = try? await Self.retrying("stream-302", { try await ns.data(for: hop) }),
           let h = hr as? HTTPURLResponse, (300...399).contains(h.statusCode),
           let loc = h.value(forHTTPHeaderField: "Location") {
            final = loc.hasPrefix("http") ? loc : server.url + loc
        }
        return Playback(url: final, userAgent: Self.userAgent, playSessionId: sess, mediaSourceId: ms["Id"] as? String)
    }

    // MARK: progress reporting

    public func report(_ kind: String, itemId: String, ticks: Int64, playSession: String?, paused: Bool = false) async -> Bool {
        let path = kind == "start" ? "/Sessions/Playing" : (kind == "stop" ? "/Sessions/Playing/Stopped" : "/Sessions/Playing/Progress")
        var body: [String: Any] = ["ItemId": itemId, "PositionTicks": ticks, "IsPaused": paused, "CanSeek": true, "PlayMethod": "DirectStream"]
        if let s = playSession { body["PlaySessionId"] = s }
        let req = request(path, [:], method: "POST", body: body)
        guard let (_, r) = try? await Self.retrying("progress", attempts: 2, { try await session.data(for: req) }) else { return false }
        return ((r as? HTTPURLResponse)?.statusCode ?? 0) / 100 == 2
    }
}
