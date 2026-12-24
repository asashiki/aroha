import Foundation

/// App identity sent to media servers.
public enum ArohaClientInfo {
    public static let name = "Aroha"
    public static let version = "2.0"
    public static let userAgent = "Aroha/2.0 (\(userAgentPlatform); mpv)"

#if os(macOS)
    public static let platformName = "macOS"
    /// Hardware family: the generic device label and the fallback device name.
    public static let deviceModel = "Mac"
    static let userAgentPlatform = "Macintosh"
#else
    public static let platformName = "iOS"
    /// Hardware family: the generic device label and the fallback device name.
    public static let deviceModel: String = {
        // The simulator reports the host CPU in uname, so prefer its model variable.
        if let m = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return m.hasPrefix("iPad") ? "iPad" : "iPhone"
        }
        var info = utsname()
        uname(&info)
        let isPad = withUnsafeBytes(of: info.machine) { $0.starts(with: "iPad".utf8) }
        return isPad ? "iPad" : "iPhone"
    }()
    static var userAgentPlatform: String { deviceModel }
#endif

    /// Stable per-install device id (UserDefaults).
    public static var deviceId: String {
        let key = "aroha.deviceId"
        if let v = UserDefaults.standard.string(forKey: key), !v.isEmpty { return v }
        let v = UUID().uuidString.lowercased()
        if !Log.isUnitTest { UserDefaults.standard.set(v, forKey: key) }
        return v
    }

    public static let deviceName: String = {
#if os(macOS)
        let n = Host.current().localizedName ?? deviceModel
#else
        let n = deviceModel
#endif
        // Header-safe: no quotes / commas / non-ASCII surprises.
        let cleaned = n.unicodeScalars.filter { $0.isASCII && $0 != "\"" && $0 != "," }.map(String.init).joined()
        return cleaned.trimmingCharacters(in: .whitespaces).isEmpty ? deviceModel : cleaned
    }()
}

/// One URLSession for all server traffic. Timeouts: ~20 s per request (idle), 60 s per resource; a GET is retried once
/// on a transient failure (timeout, lost connection, 502/503/504).
struct HTTPTransport: Sendable {
    static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 60
        cfg.waitsForConnectivity = false
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpMaximumConnectionsPerHost = 8
        cfg.httpAdditionalHeaders = ["User-Agent": ArohaClientInfo.userAgent]
        return URLSession(configuration: cfg)
    }()

    /// Short-timeout session for reachability probes / connect tests (~8 s).
    static let probeSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 10
        cfg.httpAdditionalHeaders = ["User-Agent": ArohaClientInfo.userAgent]
        return URLSession(configuration: cfg)
    }()

    /// `once`: a request that must not be repeated although it is a GET, because the first one may have taken effect.
    static func send(_ request: URLRequest, session: URLSession = HTTPTransport.session,
                     once: Bool = false) async throws -> (Data, HTTPURLResponse) {
        let retryable = !once && (request.httpMethod ?? "GET") == "GET"
        var attempt = 0
        while true {
            attempt += 1
            do {
                let (data, resp) = try await session.data(for: request)
                guard let http = resp as? HTTPURLResponse else { throw MediaServerError.network("无响应") }
                if retryable, attempt == 1, [502, 503, 504].contains(http.statusCode) {
                    try await Task.sleep(nanoseconds: 500_000_000)
                    continue
                }
                guard (200..<300).contains(http.statusCode) else {
                    let body = String(decoding: data.prefix(200), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    let msg: String? = switch http.statusCode {
                    case 401: "登录已失效，请重新登录"
                    case 403: "没有权限"
                    case 404: "找不到"
                    default: body.isEmpty || body.hasPrefix("<") ? nil : Log.redact(body)
                    }
                    Log.warn("http", "\(request.httpMethod ?? "GET") \(Log.redact(request.url?.path ?? "")) → \(http.statusCode)")
                    throw MediaServerError.http(http.statusCode, msg)
                }
                return (data, http)
            } catch let error as MediaServerError {
                throw error
            } catch let error as URLError {
                if error.code == .cancelled { throw CancellationError() }
                let transient: Set<URLError.Code> = [.timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed]
                if retryable, attempt == 1, transient.contains(error.code) {
                    try await Task.sleep(nanoseconds: 500_000_000)
                    continue
                }
                Log.warn("http", "\(request.httpMethod ?? "GET") \(Log.redact(request.url?.host ?? "")) failed: \(error.code.rawValue)")
                throw MediaServerError.network(error.localizedDescription)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw MediaServerError.network(error.localizedDescription)
            }
        }
    }

    /// "host:8096/" → "https://host:8096" (no trailing slash). Plain host gets https.
    static func normalize(_ raw: String) throws -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { throw MediaServerError.badURL(raw) }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") { s = "https://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        guard let u = URL(string: s), u.host != nil else { throw MediaServerError.badURL(raw) }
        return s
    }
}

extension URLComponents {
    /// Sets query items from pairs, dropping nil values.
    mutating func setQuery(_ pairs: [(String, String?)]) {
        let items = pairs.compactMap { k, v in v.map { URLQueryItem(name: k, value: $0) } }
        queryItems = items.isEmpty ? nil : items
        // `+` is legal in a query but servers read it as a space.
        percentEncodedQuery = percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    }
}
