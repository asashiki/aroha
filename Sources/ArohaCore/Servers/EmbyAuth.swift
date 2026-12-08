import Foundation

/// `/Users/AuthenticateByName` for Emby and Jellyfin.
public struct EmbyAuthenticator: MediaServerAuthenticator {
    public let kind: ServerKind
    public init(kind: ServerKind = .emby) { self.kind = kind == .jellyfin ? .jellyfin : .emby }

    public func signIn(url: String, user: String, password: String) async throws -> (ServerAccount, token: String) {
        let base = try HTTPTransport.normalize(url)
        guard let u = URL(string: base + "/Users/AuthenticateByName") else { throw MediaServerError.badURL(url) }
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        EmbyClient.applyAuth(&r, kind: kind, token: nil)
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["Username": user, "Pw": password])
        let data: Data
        do { (data, _) = try await HTTPTransport.send(r) }
        catch MediaServerError.http(401, _) { throw MediaServerError.http(401, "用户名或密码错误") }
        let j = try JSONValue.parse(data)
        guard let token = j["AccessToken"].text, let userId = j["User"]["Id"].text else {
            throw MediaServerError.decoding("登录响应缺少 AccessToken")
        }
        let info = try? await EmbyAuthenticator.publicInfo(base)
        let serverId = j["ServerId"].text ?? info?["Id"].text ?? base
        let name = info?["ServerName"].text ?? URL(string: base)?.host ?? base
        let account = ServerAccount(id: serverId, kind: kind, name: name, url: base, userId: userId,
                                    userName: j["User"]["Name"].text ?? user, tokenRef: nil)
        return (account, token)
    }

    static func publicInfo(_ base: String) async throws -> JSONValue {
        guard let u = URL(string: base + "/System/Info/Public") else { throw MediaServerError.badURL(base) }
        var r = URLRequest(url: u)
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        let (d, _) = try await HTTPTransport.send(r, session: HTTPTransport.probeSession)
        return try JSONValue.parse(d)
    }
}

public typealias JellyfinAuthenticator = EmbyAuthenticator
public extension EmbyAuthenticator {
    static var jellyfin: EmbyAuthenticator { EmbyAuthenticator(kind: .jellyfin) }
    static var emby: EmbyAuthenticator { EmbyAuthenticator(kind: .emby) }
}

public enum ServerDetection {
    /// Which kind of server answers at `url`: `/System/Info/Public` (Jellyfin's ProductName contains "Jellyfin"; Emby
    /// has none / "Emby Server"), else Plex's `/identity`. nil when nothing recognisable answers.
    public static func detectKind(url: String) async -> ServerKind? {
        guard let base = try? HTTPTransport.normalize(url) else { return nil }
        if let info = try? await EmbyAuthenticator.publicInfo(base), info["Id"].text != nil || info["ServerName"].text != nil {
            let product = (info["ProductName"].string ?? "").lowercased()
            return product.contains("jellyfin") ? .jellyfin : .emby
        }
        if let u = URL(string: base + "/identity") {
            var r = URLRequest(url: u)
            r.setValue("application/json", forHTTPHeaderField: "Accept")
            if let (d, _) = try? await HTTPTransport.send(r, session: HTTPTransport.probeSession),
               let j = try? JSONValue.parse(d), j["MediaContainer"]["machineIdentifier"].text != nil {
                return .plex
            }
        }
        return nil
    }
}

public extension EmbyClient {
    static func detectKind(url: String) async -> ServerKind? { await ServerDetection.detectKind(url: url) }
}
