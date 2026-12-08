import Foundation

/// A plex.tv sign-in PIN. Show `authURL` (browser) and poll until a token arrives.
public struct PlexPin: Sendable, Hashable {
    public var id: Int
    public var code: String
    public var authURL: URL
    public var expiresAt: Date?
}

/// Plex sign-in through plex.tv's PIN flow:
/// 1. `let pin = try await PlexSignIn.requestPin()`; open `pin.authURL`.
/// 2. Poll `try await PlexSignIn.poll(pin)` every ~2 s until it returns the user token.
/// 3. `let servers = try await PlexSignIn.servers(token:)` — each with the best reachable connection picked.
/// 4. `try PlexSignIn.add(chosen, userToken:)` stores each server's access token and adds it to `ServerManager`.
public enum PlexSignIn {
    static let api = "https://plex.tv/api/v2"
    static let clientsApi = "https://clients.plex.tv/api/v2"

    /// Server access tokens from the last `servers(token:)` call, by server id (never logged).
    private static let tokens = TokenStore()

    static func request(_ urlString: String, method: String = "GET", token: String?) throws -> URLRequest {
        guard let u = URL(string: urlString) else { throw MediaServerError.badURL(urlString) }
        var r = URLRequest(url: u)
        r.httpMethod = method
        for (k, v) in PlexClient.plexHeaders(token: token) { r.setValue(v, forHTTPHeaderField: k) }
        return r
    }

    public static func requestPin() async throws -> PlexPin {
        let (d, _) = try await HTTPTransport.send(try request("\(api)/pins?strong=true", method: "POST", token: nil))
        let j = try JSONValue.parse(d)
        guard let id = j["id"].int, let code = j["code"].text else { throw MediaServerError.decoding("plex.tv PIN") }
        return PlexPin(id: id, code: code, authURL: authURL(code: code), expiresAt: ServerDates.parse(j["expiresAt"].string))
    }

    public static func authURL(code: String) -> URL {
        var c = URLComponents()
        c.queryItems = [URLQueryItem(name: "clientID", value: ArohaClientInfo.deviceId),
                        URLQueryItem(name: "code", value: code),
                        URLQueryItem(name: "context[device][product]", value: ArohaClientInfo.name)]
        return URL(string: "https://app.plex.tv/auth#?" + (c.percentEncodedQuery ?? ""))!
    }

    /// The user's token once the PIN was approved, nil while still pending. Throws when the PIN expired (404).
    public static func poll(_ pin: PlexPin) async throws -> String? {
        let (d, _) = try await HTTPTransport.send(try request("\(api)/pins/\(pin.id)", token: nil))
        return try JSONValue.parse(d)["authToken"].text
    }

    /// The account's Plex servers, each with the best connection: local first, then remote, relay last, among those that
    /// answer `/identity`. `ServerAccount.tokenRef` is preset to `plex_<machineId>`.
    public static func servers(token: String) async throws -> [ServerAccount] {
        async let userJ = try? HTTPTransport.send(try request("\(api)/user", token: token))
        var resourcesData: Data
        do { (resourcesData, _) = try await HTTPTransport.send(try request("\(clientsApi)/resources?includeHttps=1&includeRelay=1", token: token)) }
        catch { (resourcesData, _) = try await HTTPTransport.send(try request("\(api)/resources?includeHttps=1&includeRelay=1", token: token)) }
        let user = (await userJ).flatMap { try? JSONValue.parse($0.0) } ?? .null
        let userId = user["id"].string ?? user["uuid"].string ?? ""
        let userName = user["username"].text ?? user["title"].text

        let resources = try JSONValue.parse(resourcesData).array.filter { ($0["provides"].string ?? "").contains("server") }
        return await withTaskGroup(of: (Int, ServerAccount?).self) { group in
            for (i, r) in resources.enumerated() {
                group.addTask {
                    guard let machine = r["clientIdentifier"].text else { return (i, nil) }
                    let serverToken = r["accessToken"].text ?? token
                    let candidates = orderedConnections(r["connections"].array)
                    guard let url = await bestConnection(candidates, token: serverToken) ?? candidates.first else { return (i, nil) }
                    tokens.set(machine, serverToken)
                    return (i, ServerAccount(id: machine, kind: .plex, name: r["name"].text ?? "Plex", url: url,
                                             userId: userId, userName: userName, tokenRef: "plex_\(machine)"))
                }
            }
            var out: [(Int, ServerAccount?)] = []
            for await x in group { out.append(x) }
            return out.sorted { $0.0 < $1.0 }.compactMap(\.1)
        }
    }

    /// Connection URIs in preference order: local (non-relay), remote (non-relay), relay. https before http within a tier.
    public static func orderedConnections(_ conns: [JSONValue]) -> [String] {
        func tier(_ c: JSONValue) -> Int {
            if c["relay"].bool == true { return 2 }
            return c["local"].bool == true ? 0 : 1
        }
        return conns.enumerated()
            .sorted { a, b in
                let ta = tier(a.element), tb = tier(b.element)
                if ta != tb { return ta < tb }
                let ha = a.element["protocol"].string == "https", hb = b.element["protocol"].string == "https"
                if ha != hb { return ha }
                return a.offset < b.offset
            }
            .compactMap { $0.element["uri"].text }
    }

    /// The first (by preference) connection answering `/identity`; all probed concurrently.
    static func bestConnection(_ uris: [String], token: String) async -> String? {
        guard !uris.isEmpty else { return nil }
        let ok: [Bool] = await withTaskGroup(of: (Int, Bool).self) { group in
            for (i, uri) in uris.enumerated() {
                group.addTask {
                    guard var r = try? request(uri + "/identity", token: token) else { return (i, false) }
                    r.timeoutInterval = 6
                    return (i, (try? await HTTPTransport.send(r, session: HTTPTransport.probeSession)) != nil)
                }
            }
            var res = Array(repeating: false, count: uris.count)
            for await (i, v) in group { res[i] = v }
            return res
        }
        return uris.indices.first { ok[$0] }.map { uris[$0] }
    }

    /// Stores each chosen server's access token (`Credentials`) and adds it to the server list.
    @MainActor public static func add(_ servers: [ServerAccount], userToken: String, manager: ServerManager = .shared) throws {
        for var s in servers {
            let ref = s.tokenRef ?? "plex_\(s.id)"
            s.tokenRef = ref
            try Credentials.write(ref, tokens.get(s.id) ?? userToken)
            manager.add(s)
        }
    }

    private final class TokenStore: @unchecked Sendable {
        private let lock = NSLock()
        private var map: [String: String] = [:]
        func set(_ k: String, _ v: String) { lock.lock(); map[k] = v; lock.unlock() }
        func get(_ k: String) -> String? { lock.lock(); defer { lock.unlock() }; return map[k] }
    }
}

/// Plex has no user/password sign-in in Aroha; `PlexSignIn` (PIN flow) is the way in.
public struct PlexAuthenticator: MediaServerAuthenticator {
    public let kind: ServerKind = .plex
    public init() {}
    public func signIn(url: String, user: String, password: String) async throws -> (ServerAccount, token: String) {
        throw MediaServerError.unsupported("Plex 请用 plex.tv 登录（PIN 码流程，PlexSignIn）")
    }
}
