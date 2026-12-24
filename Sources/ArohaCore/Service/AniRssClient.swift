import Foundation

/// What a module may ask of ani-rss, and in which words. Everything else is refused before a request is made.
struct AniRssRequest: Sendable {
    let name: String
    let isGet: Bool
    let query: [String: String]
    let body: Data?

    private struct Rule {
        var isGet = false
        /// Sent like this. Nothing else that is given reaches ani-rss.
        var fixed: [String: String] = [:]
        /// The script must choose.
        var choices: [String: Set<String>] = [:]
        var body = Body.none
    }
    private enum Body { case none, plain, ids, subscription }

    /// `config` is missing on purpose: it returns the keys.
    private static let rules: [String: Rule] = [
        "listAni": Rule(), "torrentsInfos": Rule(), "refreshAll": Rule(), "rssStatus": Rule(isGet: true),
        "rssSource/list": Rule(body: .plain), "rssSource/groups": Rule(body: .plain), "rssToAni": Rule(body: .plain),
        "refreshAni": Rule(body: .plain),
        "previewAni": Rule(body: .subscription),
        // Files are never replaced, moved or deleted, whatever the script asks for.
        "addAni": Rule(fixed: ["override": "false"], body: .subscription),
        "setAni": Rule(fixed: ["move": "false"], body: .subscription),
        "deleteAni": Rule(fixed: ["deleteFiles": "false"], body: .ids),
        "batchEnable": Rule(choices: ["value": ["true", "false"]], body: .ids),
    ]

    init(_ name: String, query: [String: String], body: Data?) throws {
        guard let rule = Self.rules[name] else { throw AniRssProblem("不能调用 \(name.prefix(40))") }
        var sent = rule.fixed
        for (key, values) in rule.choices {
            guard let value = query[key], values.contains(value) else { throw AniRssProblem("\(name) 的 \(key) 要是 \(values.sorted().joined(separator: " 或 "))") }
            sent[key] = value
        }
        self.name = name
        isGet = rule.isGet
        self.query = sent
        // What is sent is written anew from what was understood here, so a key given twice can't hide a second value.
        self.body = try Self.clean(body, rule.body, name)
    }

    private static func clean(_ body: Data?, _ kind: Body, _ name: String) throws -> Data? {
        guard kind != .none else { return nil }
        guard let body, let value = try? JSONSerialization.jsonObject(with: body, options: .fragmentsAllowed) else {
            throw AniRssProblem("\(name) 的内容读不懂")
        }
        switch kind {
        case .none:
            return nil
        case .plain:
            guard value is [String: Any] else { throw AniRssProblem("\(name) 要一个对象") }
            return try JSONSerialization.data(withJSONObject: value)
        case .ids:
            // null stands for the broken entry that `addAni` can leave behind.
            guard let ids = value as? [Any], ids.allSatisfy({ $0 is NSNull || ($0 as? String).map(isId) == true }) else {
                throw AniRssProblem("\(name) 要一组订阅编号")
            }
            return try JSONSerialization.data(withJSONObject: ids)
        case .subscription:
            guard let given = value as? [String: Any] else { throw AniRssProblem("\(name) 要完整的订阅") }
            return try JSONSerialization.data(withJSONObject: try subscription(given))
        }
    }

    /// The id becomes the name of a folder that `deleteAni` deletes.
    private static func isId(_ id: String) -> Bool {
        (1...64).contains(id.utf8.count) && id.utf8.allSatisfy { ($0 | 0x20 >= 0x61 && $0 | 0x20 <= 0x7A) || (0x30...0x39).contains($0) || $0 == 0x2D }
    }

    /// Without these fields ani-rss fails half way, and the broken entry then hides the whole list. Title and season also
    /// name the folder of the files.
    private static func subscription(_ given: [String: Any]) throws -> [String: Any] {
        guard let id = given["id"] as? String, isId(id) else { throw AniRssProblem("订阅编号不对") }
        guard let title = given["title"] as? String, isFolderName(title) else { throw AniRssProblem("订阅的番名不对") }
        guard let season = given["season"] as? NSNumber, CFGetTypeID(season) != CFBooleanGetTypeID(),
              let number = Int(exactly: season.doubleValue), (0...999).contains(number) else { throw AniRssProblem("订阅的季号不对") }
        guard let url = given["url"] as? String, !url.isEmpty, given["releaseDate"].map({ !($0 is NSNull) }) == true else {
            throw AniRssProblem("订阅不完整")
        }
        var subscription = given
        // ani-rss also reads these older names, and takes the text "true" for true. So the switches are set here,
        // whatever was given.
        for old in ["downloadPath", "customAlistPath", "alistPath"] { subscription[old] = nil }
        for path in ["customDownloadPathTemplate", "customCompletedPathTemplate", "customUploadPathTarget"] { subscription[path] = "" }
        for on in ["customDownloadPath", "customCompleted", "customUploadEnable", "customRenameTemplateEnable"] { subscription[on] = false }
        return subscription
    }

    /// ani-rss cleans the titles it makes itself, but not one that it is given.
    private static func isFolderName(_ title: String) -> Bool {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.utf8.count <= 240 && name != "." && name != ".." && !name.contains("${")
            && !name.unicodeScalars.contains { $0 == "/" || $0 == "\\" || $0.properties.generalCategory == .control }
    }
}

/// Talks to one ani-rss. Never follows a redirect and never uses a proxy: the key must not go anywhere else.
struct AniRssClient: Sendable, Equatable {
    enum Failure: Error, Equatable {
        /// The key is wrong. Asking again would lock out the user's own browser after 30 tries.
        case forbidden
        case unreachable
        case refused(String)
    }

    let base: URL
    let key: String?
    private let session: URLSession
    private static let limit = 32 << 20

    init(_ base: URL, key: String?, protocols: [AnyClass] = []) {
        self.base = base; self.key = key
        session = protocols.isEmpty ? Self.direct : Self.session(protocols)
    }

    /// One for all: a session with a delegate stays for good.
    static let direct = session([])

    /// Fits into a header.
    static func isKey(_ key: String) -> Bool { (1...512).contains(key.utf8.count) && key.utf8.allSatisfy { (0x21...0x7E).contains($0) } }

    private static func session(_ protocols: [AnyClass]) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.connectionProxyDictionary = [:]
        configuration.protocolClasses = protocols + (configuration.protocolClasses ?? [])
        return URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    /// `data` of the answer as JSON, "null" when there is none.
    func call(_ request: AniRssRequest, timeout: Double = 30) async throws -> Data {
        let answer = try await send(request.name, isGet: request.isGet, query: request.query, body: request.body, timeout: timeout)
        return try JSONSerialization.data(withJSONObject: answer["data"] ?? NSNull(), options: .fragmentsAllowed)
    }

    private func send(_ name: String, isGet: Bool, query: [String: String] = [:], body: Data? = nil, isKeyed: Bool = true,
                      timeout: Double) async throws -> [String: Any] {
        var parts = URLComponents(url: base.appendingPathComponent("api/" + name), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: parts.url!, timeoutInterval: timeout)
        request.httpMethod = isGet ? "GET" : "POST"
        if isKeyed { request.setValue(key, forHTTPHeaderField: "api-key") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch {
            try Task.checkCancellation()
            throw Failure.unreachable
        }
        // The status is 200 even for errors. A reverse proxy may add its own.
        if (response as? HTTPURLResponse)?.statusCode == 403 { throw Failure.forbidden }
        guard data.count <= Self.limit, let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = answer["code"] as? Int else { throw Failure.unreachable }
        switch code {
        case 200: return answer
        case 403: throw Failure.forbidden
        default:
            var message = answer["message"] as? String ?? ""
            if let key, !key.isEmpty { message = message.replacingOccurrences(of: key, with: "•••") }
            throw Failure.refused(message.isEmpty ? "ani-rss 没有说明原因" : String(message.prefix(300)))
        }
    }

    /// Is this an ani-rss? Needs no key, so it can be asked as often as one likes.
    func ping(timeout: Double = 3) async -> Bool {
        guard let answer = try? await send("ping", isGet: true, isKeyed: false, timeout: timeout) else { return false }
        return (answer["message"] as? String).flatMap(UUID.init) != nil
    }

    /// Does the key work? Returns the number of subscriptions.
    @discardableResult func check(timeout: Double = 10) async throws -> Int {
        let answer = try await send("listAni", isGet: false, timeout: timeout)
        return (answer["data"] as? [String: Any])?["total"] as? Int ?? 0
    }

    /// "192.168.1.5:7789" and the like. nil: no address.
    static func address(_ text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "http://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard let parts = URLComponents(string: text), ["http", "https"].contains(parts.scheme?.lowercased()), parts.host?.isEmpty == false,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else { return nil }
        return parts.url
    }
}

/// Tells when a program has read its list from the disk. ani-rss takes requests before it has read its settings, and the
/// key before it has read the subscriptions: one added in between would replace them all. The downloader answers before
/// it has read its tasks.
struct AniRssReadiness {
    enum Answer { case none, refused, count(Int) }
    /// `different`: it answers, but not with what is on the disk. Better to go on than to wait for ever.
    enum Verdict { case wait, loaded, different }

    /// On the disk.
    let count: Int
    private var matches = 0
    private var since: ContinuousClock.Instant?

    init(count: Int) { self.count = count }

    mutating func hear(_ answer: Answer, at now: ContinuousClock.Instant = .now) -> Verdict {
        if case .none = answer {
            (matches, since) = (0, nil)
            return .wait
        }
        if case .count(let found) = answer, found >= count { matches += 1 } else { matches = 0 }
        // Twice, because an empty list looks the same before and after.
        if matches == 2 { return .loaded }
        let start = since ?? now
        since = start
        return start.duration(to: now) >= .seconds(30) ? .different : .wait
    }
}

/// The downloader's own interface, for the little that ani-rss doesn't do.
struct AniRssDownloader: Sendable {
    struct Item: Sendable {
        var hash: String
        var folder: String
        /// 1: finished.
        var progress: Double
        /// Of its file, or of the folder with all of them. nil: a link, and nobody has sent yet what is in it.
        var name: String?
        var labels: [String]
        /// Reading what is there.
        var isChecking: Bool
        /// Stopped by a problem on this Mac, such as a full disk or a finished file that isn't there any more.
        var isStuck: Bool

        /// Will ani-rss find it and give it the name of its episode, unless it has that already? It knows the name for an
        /// hour, `names` tells until when. A link has to wait for what is in it, so there `reserve` seconds must be left.
        /// Its own names end with the episode, many others only contain it.
        func isNameable(_ names: [String: Date], reserve: Double) -> Bool {
            guard labels.contains("ani-rss") else { return false }
            if labels.contains("RENAME") || !(folder as NSString).lastPathComponent.hasPrefix("Season ") { return true }
            if let name, name.contains(#/ S\d+E\d+(\.5)?( \(\d+\))?(\.[^.]+)?$/#) { return true }
            return names[hash].map { $0.timeIntervalSinceNow > (name == nil ? reserve : 0) } ?? false
        }
    }

    private let address: URL
    private let password: String

    init(port: Int, password: String) {
        address = URL(string: "http://127.0.0.1:\(port)/transmission/rpc")!
        self.password = password
    }

    private var session: URLSession { AniRssClient.direct }

    func call(_ method: String, _ parameters: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: address, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("Basic " + Data("aroha:\(password)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": parameters])
        var (data, response) = try await session.data(for: request)
        // The first answer only names the session.
        if let http = response as? HTTPURLResponse, http.statusCode == 409 {
            request.setValue(http.value(forHTTPHeaderField: "X-Transmission-Session-Id"), forHTTPHeaderField: "X-Transmission-Session-Id")
            (data, response) = try await session.data(for: request)
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200, let answer = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              answer["error"] == nil else { throw AniRssClient.Failure.unreachable }
        return answer["result"] as? [String: Any] ?? [:]
    }

    func items() async throws -> [Item] {
        let fields = ["hash_string", "download_dir", "percent_done", "files", "labels", "status", "error"]
        let answer = try await call("torrent_get", ["fields": fields])
        return (answer["torrents"] as? [[String: Any]] ?? []).compactMap { item in
            guard let hash = item["hash_string"] as? String, let folder = item["download_dir"] as? String else { return nil }
            let file = (item["files"] as? [[String: Any]])?.first?["name"] as? String
            let progress = item["percent_done"] as? NSNumber, status = item["status"] as? Int
            return Item(hash: hash.lowercased(), folder: folder, progress: progress?.doubleValue ?? 0,
                        name: file?.split(separator: "/").first.map(String.init), labels: item["labels"] as? [String] ?? [],
                        isChecking: status == 1 || status == 2, isStuck: item["error"] as? Int == 3)
        }
    }

    func start(_ hash: String) async throws { _ = try await call("torrent_start", ["ids": [hash]]) }

    /// Off the list. No file is touched.
    func drop(_ hash: String) async throws {
        _ = try await call("torrent_remove", ["ids": [hash], "delete_local_data": false])
    }
}
