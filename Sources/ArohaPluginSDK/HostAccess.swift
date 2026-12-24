import CFNetwork
import Darwin
import Foundation
import os
import ArohaCore

/// Rules for the manifest's `hosts`: what may be declared, and which addresses a declared site may lead to.
enum HostAccess {
    // MARK: Manifest

    /// Format of `hosts`, `access`, `service`, `platforms` and `minAppVersion`.
    static func valid(_ m: PluginManifest) -> Bool {
        if let hosts = m.hosts {
            guard hosts.count <= 16, Set(hosts).count == hosts.count,
                  hosts.allSatisfy({ site($0) != nil || isAddressField($0, m) }) else { return false }
        }
        if let access = m.access {
            guard access.count <= 16, Set(access).count == access.count, access.allSatisfy({ matches($0, "[a-z]{2,16}") }) else { return false }
        }
        if let service = m.service, !matches(service, "[a-z][a-z0-9-]{1,31}") { return false }
        if let platforms = m.platforms {
            guard !platforms.isEmpty, platforms.count <= 16, Set(platforms).count == platforms.count,
                  platforms.allSatisfy({ matches($0, "[a-z]{2,16}") }) else { return false }
        }
        return m.minAppVersion.map { matches($0, #"[0-9]{1,8}(?:\.[0-9]{1,8}){0,3}"#) } ?? true
    }

    /// Keys a script may read and write. A dot would reach into the settings of a module whose id starts with this one's.
    static func isKey(_ key: String) -> Bool { key != "enabled" && matches(key, "[A-Za-z0-9_-]{1,80}") }

    static func isPageId(_ id: String) -> Bool { matches(id, "[a-z][a-z0-9_-]{0,39}") }

    /// A default would let the author, not the user, choose the address.
    private static func isAddressField(_ host: String, _ m: PluginManifest) -> Bool {
        m.config.contains { host == "config:" + $0.key && isKey($0.key) && $0.type == .text && ($0.defaultValue ?? "").isEmpty }
    }

    /// `api.example.com` or `api.example.com:8443`. HTTPS only.
    static func site(_ host: String) -> Origin? {
        guard matches(host, #"(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+(?:[a-z]{2,63}|xn--[a-z0-9-]{0,58}[a-z0-9])(?::[1-9][0-9]{0,4})?"#)
        else { return nil }
        let parts = host.split(separator: ":")
        let port = parts.count == 2 ? Int(parts[1])! : 443
        guard port <= 65535, parts[0].utf8.count <= 253,
              !["localhost", "local", "internal", "lan", "home", "arpa"].contains(parts[0].split(separator: ".").last!) else { return nil }
        return Origin(scheme: "https", host: String(parts[0]), port: port)
    }

    /// The typed address as `scheme://host[:port][/path]`, nil when it isn't one.
    static func address(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // `http//nas` or `http:/nas`: with a scheme put in front, `http` would become the name of the server.
        if !text.contains("://"), text.range(of: "^https?[:/]", options: [.regularExpression, .caseInsensitive]) != nil { return nil }
        guard var parts = URLComponents(string: text.contains("://") ? text : "http://" + text),
              let url = parts.url, let origin = Origin(url),
              !origin.host.contains(where: { $0.isWhitespace || $0 == "%" }) else { return nil }
        parts.query = nil
        parts.fragment = nil
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        return parts.string
    }

    /// RFC 9110 token: what a method or header name may consist of.
    static func isToken(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) || "!#$%&'*+-.^_`|~".utf8.contains($0) }
    }
    /// Tab and printable ASCII. URLSession silently cuts a value off at the first character it can't send.
    static func isHeaderValue(_ text: String) -> Bool { text.utf8.allSatisfy { $0 == 0x09 || (0x20...0x7E).contains($0) } }

    /// All rules are about ASCII. The pattern alone would let through characters that Unicode considers equal to a letter.
    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.utf8.allSatisfy { $0 < 0x80 } && value.range(of: "\\A(?:" + pattern + ")\\z", options: .regularExpression) != nil
    }

    // MARK: Addresses

    private static let internalV4: [(UInt32, UInt32)] = [
        (0x0000_0000, 8), (0x0A00_0000, 8), (0x6440_0000, 10), (0x7F00_0000, 8), (0xA9FE_0000, 16), (0xAC10_0000, 12),
        (0xC000_0000, 24), (0xC000_0200, 24), (0xC0A8_0000, 16), (0xC633_6400, 24), (0xCB00_7100, 24),
        (0xE000_0000, 4), (0xF000_0000, 4),
    ]

    /// This Mac, the local network, link-local or reserved. 198.18.0.0/15 and fc00::/18 pass: proxy tools answer every
    /// name from there (fake-ip) and no LAN uses them, so the certificate check decides.
    static func isInternal(_ a: [UInt8]) -> Bool {
        if a.count == 4 {
            let value = a.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            return internalV4.contains { value >> (32 - $1) == $0 >> (32 - $1) }
        }
        // IPv4 inside IPv6: mapped, NAT64, 6to4.
        let head = Array(a[..<12])
        if head == [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xFF, 0xFF] || head == [0, 0x64, 0xFF, 0x9B, 0, 0, 0, 0, 0, 0, 0, 0] {
            return isInternal(Array(a[12...]))
        }
        if a[0] == 0x20, a[1] == 0x02 { return isInternal(Array(a[2..<6])) }
        if a[0] == 0xFC, a[1] == 0, a[2] < 0x40 { return false }
        // Global unicast only, without Teredo and the documentation range.
        return a[0] & 0xE0 != 0x20 || a.starts(with: [0x20, 0x01, 0, 0]) || a.starts(with: [0x20, 0x01, 0x0D, 0xB8])
    }

    /// Bytes of a printed address (`URLSessionTaskMetrics`), with or without a `%en0` zone.
    static func bytes(_ text: String) -> [UInt8]? {
        let text = String(text.prefix { $0 != "%" })
        var v4 = in_addr(), v6 = in6_addr()
        if inet_pton(AF_INET, text, &v4) == 1 { return withUnsafeBytes(of: &v4) { Array($0) } }
        if inet_pton(AF_INET6, text, &v6) == 1 { return withUnsafeBytes(of: &v6) { Array($0) } }
        return nil
    }

    // MARK: Subtitles

    /// File extension of a text subtitle, nil for anything else.
    ///
    /// mpv opens what FFmpeg recognises, and for a file it can only guess at that may be a playlist or a network session
    /// (SDP). So accept only the openings FFmpeg's own subtitle probes are certain about, and no SDP line anywhere.
    static func subtitleType(_ data: Data) -> String? {
        var text = data
        let wide = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        if wide {
            let encoding = data.first == 0xFF ? String.Encoding.utf16LittleEndian : .utf16BigEndian
            guard let decoded = String(data: data.dropFirst(2), encoding: encoding) else { return nil }
            text = Data(decoded.utf8)
        } else if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            text = data.dropFirst(3)
        }
        guard !hasSession(text), !hasSession(data) else { return nil }
        if !wide, text.starts(with: "WEBVTT".utf8), text.dropFirst(6).first.map({ [0x20, 0x09, 0x0A, 0x0D].contains($0) }) ?? true { return "vtt" }

        // ASCII in every other encoding subtitles come in. By bytes: regular expressions treat "\r\n" as one character.
        var rest = text.prefix(256).drop { $0 == 0x0A || $0 == 0x0D }
        func line() -> String {
            guard let end = rest.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) else { return "" }
            defer {
                rest = rest[end...].drop { $0 == 0x0D }
                if rest.first == 0x0A { rest = rest.dropFirst() }
            }
            return String(decoding: rest[..<end], as: UTF8.self)
        }
        let first = line()
        if matches(first, #"\[Script Info\][ \t]*"#) { return "ass" }
        let time = "[0-9]{1,3}:[0-9]{2}:[0-9]{2}[,.][0-9]{1,3}"
        return matches(first, "[0-9]{1,9}") && matches(line(), time + " --> " + time + #"(?:[ \t].*)?"#) ? "srt" : nil
    }

    /// A line that makes FFmpeg consider SDP.
    private static func hasSession(_ text: Data) -> Bool {
        let marker = Data("c=IN IP".utf8)
        var rest = text.startIndex..<text.endIndex
        while let hit = text.range(of: marker, in: rest) {
            if hit.lowerBound == text.startIndex || [0x0A, 0x0D].contains(text[hit.lowerBound - 1]) { return true }
            rest = hit.upperBound..<text.endIndex
        }
        return false
    }
}

struct Origin: Hashable, Sendable, CustomStringConvertible {
    let scheme: String, host: String, port: Int

    init(scheme: String, host: String, port: Int) { self.scheme = scheme; self.host = host; self.port = port }

    init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        self.init(scheme: scheme, host: host, port: url.port ?? (scheme == "https" ? 443 : 80))
    }

    var description: String { "\(scheme)://\(host):\(port)" }
}

enum HostError: LocalizedError {
    case notDeclared(String), internalAddress(String), unresolved(String), tooLarge(Int)

    var errorDescription: String? {
        switch self {
        case .notDeclared(let origin): "\(origin) is not in this module's hosts"
        case .internalAddress(let host): "\(host) leads to a local address"
        case .unresolved(let host): "cannot resolve \(host)"
        case .tooLarge(let limit): "response exceeds \(limit >> 20) MB"
        }
    }
}

/// Name lookup, replaceable in the access check.
struct HostResolver: Sendable {
    /// Every address of a name, empty when the lookup failed.
    var addresses: @Sendable (String) async -> [[UInt8]]
    /// Does the system send this URL through a proxy? The name is then looked up there.
    var proxied: @Sendable (URL) -> Bool

    /// getaddrinfo blocks its thread; a script asking in a loop must not use up the shared pool.
    private static let lookups: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 8
        queue.qualityOfService = .userInitiated
        return queue
    }()

    static let system = HostResolver(addresses: { host in
        await withCheckedContinuation { done in
            lookups.addOperation {
                var hints = addrinfo(), list: UnsafeMutablePointer<addrinfo>?
                hints.ai_socktype = SOCK_STREAM
                guard getaddrinfo(host, nil, &hints, &list) == 0 else { return done.resume(returning: []) }
                defer { freeaddrinfo(list) }
                done.resume(returning: sequence(first: list!, next: { $0.pointee.ai_next }).compactMap { entry in
                    guard let address = entry.pointee.ai_addr else { return nil }
                    switch entry.pointee.ai_family {
                    case AF_INET:
                        return address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { a in withUnsafeBytes(of: a.pointee.sin_addr) { Array($0) } }
                    case AF_INET6:
                        return address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { a in withUnsafeBytes(of: a.pointee.sin6_addr) { Array($0) } }
                    default: return nil
                    }
                })
            }
        }
    }, proxied: { url in
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue(),
              let route = CFNetworkCopyProxiesForURL(url as CFURL, settings).takeRetainedValue() as? [[String: Any]],
              let type = route.first?[kCFProxyTypeKey as String] as? String else { return false }
        return type != kCFProxyTypeNone as String
    })
}

/// Where one request, redirects included, may go.
struct HostPolicy: Sendable {
    enum Match { case site, address }
    let sites: Set<Origin>
    /// Typed by the user: any server, plain HTTP and the local network included.
    let addresses: Set<Origin>

    func match(_ url: URL) -> Match? {
        guard let origin = Origin(url) else { return nil }
        return addresses.contains(origin) ? .address : sites.contains(origin) ? .site : nil
    }

    func check(_ url: URL, _ resolver: HostResolver) async throws {
        switch match(url) {
        case nil: throw HostError.notDeclared(Origin(url)?.description ?? "this URL")
        case .address: return
        case .site:
            let host = url.host ?? ""
            let found = await resolver.addresses(host)
            if found.contains(where: HostAccess.isInternal) { throw HostError.internalAddress(host) }
            if found.isEmpty, !resolver.proxied(url) { throw HostError.unresolved(host) }
        }
    }
}

extension HostPolicy {
    @MainActor init(_ m: PluginManifest) {
        let hosts = m.hosts ?? [], settings = PluginSettings(pluginId: m.id)
        sites = Set(hosts.compactMap(HostAccess.site))
        addresses = Set(m.config.filter { m.isAddress($0.key) }.compactMap {
            HostAccess.address(settings.address($0.key)).flatMap(URL.init(string:)).flatMap(Origin.init)
        })
    }
}

/// One download held to a policy.
///
/// A site's DNS answer may change between the lookup in `check` and the connection. HTTPS closes that gap: whoever answers
/// must hold a certificate for the declared name, or the handshake fails before any part of the request is sent.
final class GuardedFetch: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let maxBytes = 10 * 1024 * 1024

    private struct State {
        var task: URLSessionDataTask?
        var response: HTTPURLResponse?
        var data = Data()
        var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?
        var cancelled = false
    }

    private let policy: HostPolicy
    private let resolver: HostResolver
    private let limit: Int
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(_ policy: HostPolicy, _ resolver: HostResolver, limit: Int = maxBytes) {
        self.policy = policy; self.resolver = resolver; self.limit = limit
    }

    /// The caller has checked the first URL.
    func run(_ task: URLSessionDataTask) async throws -> (Data, HTTPURLResponse) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                task.delegate = self
                let cancelled = state.withLock { st -> Bool in
                    if st.cancelled { return true }
                    st.task = task
                    st.continuation = continuation
                    return false
                }
                if cancelled {
                    task.cancel()
                    continuation.resume(throwing: CancellationError())
                } else {
                    task.resume()
                }
            }
        } onCancel: {
            state.withLock { $0.cancelled = true }
            fail(CancellationError())
        }
    }

    private func finish(_ result: Result<(Data, HTTPURLResponse), Error>) {
        let continuation = state.withLock { st in
            defer { st.continuation = nil; st.task = nil }
            return st.continuation
        }
        continuation?.resume(with: result)
    }

    private func fail(_ error: Error) {
        let task = state.withLock { $0.task }
        finish(.failure(error))
        task?.cancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        Task {
            do {
                try await policy.check(request.url!, resolver)
                completionHandler(request)
            } catch {
                fail(error)
                completionHandler(nil)
            }
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if response.expectedContentLength > Int64(limit) {
            fail(HostError.tooLarge(limit))
            return completionHandler(.cancel)
        }
        state.withLock { st in
            st.response = response as? HTTPURLResponse
            st.data.reserveCapacity(max(0, Int(response.expectedContentLength)))
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        let fits = state.withLock { st -> Bool in
            guard st.data.count + chunk.count <= limit else { return false }
            st.data.append(chunk)
            return true
        }
        if !fits { fail(HostError.tooLarge(limit)) }
    }

    /// Only the session for pictures has a cache. A missing one may turn up later, so it is asked for again.
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, willCacheResponse proposed: CachedURLResponse,
                    completionHandler: @escaping (CachedURLResponse?) -> Void) {
        completionHandler((proposed.response as? HTTPURLResponse)?.statusCode == 200 ? proposed : nil)
    }

    /// Arrives before `didCompleteWithError`: drop an answer that did come from a local address.
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        for hop in metrics.transactionMetrics where !hop.isProxyConnection {
            if let url = hop.request.url, policy.match(url) == .site,
               let address = hop.remoteAddress.flatMap(HostAccess.bytes), HostAccess.isInternal(address),
               !resolver.proxied(url) {
                return fail(HostError.internalAddress(url.host ?? ""))
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (data, response) = state.withLock { ($0.data, $0.response) }
        if let response, error == nil {
            finish(.success((data, response)))
        } else {
            finish(.failure(error ?? URLError(.badServerResponse)))
        }
    }
}
