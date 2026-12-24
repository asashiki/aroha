import Foundation
import JavaScriptCore
import Network
import os
import Security
import ArohaDesign
import ArohaPlayer
@testable import ArohaPluginSDK

struct CheckError: Error { let text: String; init(_ text: String) { self.text = text } }

/// Loopback HTTP server that remembers every request byte, decrypted when it has an `identity`.
final class LoopbackServer: Sendable {
    let port: Int
    private let listener: NWListener
    private let seen = OSAllocatedUnfairLock(initialState: (connections: 0, data: Data()))
    var received: String { seen.withLock { String(decoding: $0.data, as: UTF8.self) } }
    var connections: Int { seen.withLock { $0.connections } }

    /// `answer` maps a request path to a raw response.
    init(identity: SecIdentity? = nil, _ answer: @escaping @Sendable (String) -> Data) async throws {
        let parameters: NWParameters
        if let identity {
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec_identity_create(identity)!)
            parameters = NWParameters(tls: tls)
        } else {
            parameters = .tcp
        }
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let seen = seen
        @Sendable func read(_ connection: NWConnection, _ earlier: Data) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                guard let data else { return connection.cancel() }
                seen.withLock { $0.data.append(data) }
                let request = earlier + data
                guard let end = request.range(of: Data("\r\n\r\n".utf8)) else { return read(connection, request) }
                let head = String(decoding: request[..<end.lowerBound], as: UTF8.self)
                let length = head.lowercased().components(separatedBy: "content-length: ").dropFirst().first.flatMap { Int($0.prefix { $0.isNumber }) } ?? 0
                guard request.count - end.upperBound >= length else { return read(connection, request) }
                let path = head.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                connection.send(content: answer(path), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.newConnectionHandler = { connection in
            seen.withLock { $0.connections += 1 }
            connection.start(queue: .global())
            read(connection, Data())
        }
        let ready = OSAllocatedUnfairLock(initialState: false)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready, .failed, .cancelled:
                    if !ready.withLock({ old in defer { old = true }; return old }) { done.resume() }
                default: break
                }
            }
            listener.start(queue: .global())
        }
        self.listener = listener
        port = Int(listener.port?.rawValue ?? 0)
    }

    func stop() { listener.cancel() }

    static func reply(_ body: String) -> Data { reply(Data(body.utf8)) }
    static func reply(_ body: Data) -> Data { Data("HTTP/1.1 200 OK\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8) + body }
    static func redirect(_ url: String) -> Data { Data("HTTP/1.1 302 Found\r\nLocation: \(url)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8) }
}

/// A self-signed certificate for another name, made on the spot so that no key lives in the repository.
private func wrongIdentity() throws -> SecIdentity {
    guard #available(macOS 15, *) else { throw CheckError("needs macOS 15 to keep the key out of the keychain") }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func openssl(_ arguments: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        process.arguments = arguments.split(separator: " ").map(String.init)
        process.currentDirectoryURL = folder
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CheckError("openssl \(arguments)") }
    }
    try openssl("req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 2 -subj /CN=wrong.example.org")
    try openssl("pkcs12 -export -inkey key.pem -in cert.pem -out both.p12 -passout pass:check")
    var items: CFArray?
    let options = [kSecImportExportPassphrase: "check", kSecImportToMemoryOnly: true] as [CFString: Any]
    let status = SecPKCS12Import(try Data(contentsOf: folder.appendingPathComponent("both.p12")) as CFData, options as CFDictionary, &items)
    guard status == errSecSuccess, let item = (items as? [[String: Any]])?.first, let identity = item[kSecImportItemIdentity as String] else {
        throw CheckError("SecPKCS12Import \(status)")
    }
    return identity as! SecIdentity
}

/// What a session without certificate validation would do.
private final class TrustAnything: NSObject, URLSessionDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        completionHandler(.useCredential, challenge.protectionSpace.serverTrust.map { URLCredential(trust: $0) })
    }
}

@MainActor final class Script {
    let plugin: ScriptPlugin
    let context: PluginContext
    private let folder: URL

    init(hosts: [String]?, main: String = "", resolver: HostResolver = .init(addresses: { _ in [[1, 1, 1, 1]] }, proxied: { _ in false })) throws {
        var manifest = PluginManifest(id: "check.access", name: "检查", summary: "", symbol: "network", tint: "#000000", kind: .script,
                                      config: [ConfigField(key: "server", title: "服务器地址", type: .text),
                                               ConfigField(key: "note", title: "备注", type: .text, defaultValue: "默认"),
                                               ConfigField(key: "count", title: "数量", type: .number),
                                               ConfigField(key: "level", title: "强度", type: .slider)])
        manifest.hosts = hosts
        manifest.requires = ["video.filters"]
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(("globalThis.out = null;\n" + main).utf8).write(to: folder.appendingPathComponent("main.js"))
        plugin = ScriptPlugin(manifest: manifest, folder: folder, resolver: resolver)
        context = PluginContext(pluginId: manifest.id)
        plugin.activate(context)
    }

    @discardableResult func run(_ js: String) -> String { plugin.jsContext?.evaluateScript(js)?.toString() ?? "" }

    /// "ok 200 body" or "no reason".
    func fetch(_ url: String, _ options: String = "{}") async -> String {
        run("out = null; aroha.fetch('\(url)', \(options)).then(r => { out = 'ok ' + r.status + ' ' + r.text }, e => { out = 'no ' + e })")
        for _ in 0..<1000 {
            let out = run("out")
            if out != "null" { return out }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return "timeout"
    }

    /// `list`: a JS expression.
    func tracks(_ list: String) async -> [ExternalTrack] {
        run("aroha.tracks.provide(() => \(list))")
        return await plugin.tracks(from: plugin.trackProviders.last!, PlaybackRequest(url: URL(fileURLWithPath: "/tmp/a.mkv"), title: "a"))
    }

    func close() {
        plugin.deactivate()
        context.tearDown()
        try? FileManager.default.removeItem(at: folder)
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("plugin.check.access.") {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

/// Everything a script may not reach, and the one address it may. Needs no internet.
@MainActor func accessCheck() async throws -> [String] {
    var out: [String] = []
    func expect(_ name: String, _ ok: Bool, _ detail: String = "") { out.append((ok ? "ok   " : "FAIL ") + name + (ok ? "" : ": \(detail)")) }
    func v6(_ text: String) -> [UInt8] { HostAccess.bytes(text)! }

    // Manifest format.
    func manifest(_ hosts: [String]) -> PluginManifest {
        var m = PluginManifest(id: "a.b", name: "", summary: "", symbol: "", tint: "", config: [
            ConfigField(key: "server", title: "服务器地址", type: .text), ConfigField(key: "preset", title: "", type: .text, defaultValue: "http://10.0.0.1"),
            ConfigField(key: "flag", title: "", type: .toggle)])
        m.hosts = hosts
        return m
    }
    for host in ["api.example.com", "api.example.com:8443", "xn--fiq228c.xn--fiqs8s", "config:server"] {
        expect("accepts \(host)", HostAccess.valid(manifest([host])))
    }
    for host in ["https://api.example.com", "api.example.com/x", "*.example.com", "API.example.com", "example", "10.0.0.1", "[::1]", "nas.local", "a.localhost",
                 "api.example.com:0", "api.example.com:70000", "a..com", "-a.com", "", "config:preset", "config:flag", "config:none"] {
        expect("refuses host '\(host)'", !HostAccess.valid(manifest([host])))
    }
    expect("refuses 17 hosts", !HostAccess.valid(manifest((0..<17).map { "a\($0).example.com" })))
    expect("refuses repeated hosts", !HostAccess.valid(manifest(["a.example.com", "a.example.com"])))
    var other = manifest([])
    other.platforms = ["macos", "visionos"]; other.minAppVersion = "2.1.0"
    expect("accepts platforms and minAppVersion", HostAccess.valid(other))
    other.platforms = []
    expect("refuses empty platforms", !HostAccess.valid(other))
    other.platforms = nil; other.minAppVersion = "2.x"
    expect("refuses minAppVersion 2.x", !HostAccess.valid(other))
    expect("labels", manifest(["config:server"]).hostLabels(["a.example.com", "config:server"]) == ["a.example.com", "你填写的「服务器地址」"])

    // Typed addresses.
    for (typed, want) in [("192.168.1.2:7789", "http://192.168.1.2:7789"), (" https://nas.example.com/rss/ ", "https://nas.example.com/rss"),
                          ("http://nas.local:80/?a=1#b", "http://nas.local:80"), ("ftp://nas", nil), ("", nil), ("a b", nil),
                          ("http//nas:8096", nil), ("https:/nas.example.com", nil), ("HTTP:nas", nil), ("httpd.example.com", "http://httpd.example.com")] as [(String, String?)] {
        expect("address '\(typed)'", HostAccess.address(typed) == want, HostAccess.address(typed) ?? "nil")
    }

    // Address classes.
    for text in ["0.0.0.0", "10.1.2.3", "100.64.0.1", "127.0.0.1", "169.254.169.254", "172.16.0.1", "172.31.255.255", "192.168.1.1", "224.0.0.1",
                 "255.255.255.255", "::", "::1", "fe80::1%en0", "fd00::1", "fc00:4000::1", "ff02::1", "::ffff:192.168.1.1", "64:ff9b::10.0.0.1",
                 "2002:c0a8:0101::1", "2001:0:1::1", "2001:db8::1"] {
        expect("internal \(text)", HostAccess.isInternal(v6(text)))
    }
    for text in ["1.1.1.1", "172.32.0.1", "100.128.0.1", "198.18.0.7", "198.19.255.1", "fc00::7", "2606:4700::1111", "::ffff:1.1.1.1", "64:ff9b::1.1.1.1"] {
        expect("public \(text)", !HostAccess.isInternal(v6(text)))
    }

    // Subtitles by their exact openings.
    let srt = "1\r\n00:00:01,000 --> 00:00:02,000\r\n你好\r\n"
    expect("srt", HostAccess.subtitleType(Data(srt.utf8)) == "srt")
    expect("srt utf-16", HostAccess.subtitleType(Data([0xFF, 0xFE]) + srt.data(using: .utf16LittleEndian)!) == "srt")
    expect("vtt", HostAccess.subtitleType(Data("\u{FEFF}WEBVTT\n\n".utf8)) == "vtt")
    expect("ass", HostAccess.subtitleType(Data("\r\n[Script Info]\r\nTitle: a".utf8)) == "ass")
    let session = "\nv=0\nc=IN IP4 239.255.77.77/4\nm=video 45006 RTP/AVP 96\n"
    for text in ["#EXTM3U\nhttp://192.168.1.1/", "#EXTM3U\n00:00:01,000 --> 00:00:02,000", "# mpv EDL v0\nhttp://192.168.1.1/", "ffconcat version 1.0",
                 "[playlist]\nFile1=http://a", "<html>", "", "WEBVTTX\n", "WEBVTT\u{0B}\n", "[script info]\n", "[Script Info]X\n", "00:00:01,000 --> 00:00:02,000\n",
                 "1\n\n00:00:01,000 --> 00:00:02,000\n", "1 \n00:00:01,000 --> 00:00:02,000\n", "1\n00:01.000 --> 00:02.000\n", "1\n00:00:01,000 -->\n",
                 srt + session, "WEBVTT\n" + session, "[Script Info]\n" + session, "WEBVTT\n\rc=IN IP4 1.1.1.1"] {
        expect("not a subtitle \(text.prefix(40).debugDescription)", HostAccess.subtitleType(Data(text.utf8)) == nil)
    }
    expect("not a subtitle: utf-16 with a session", HostAccess.subtitleType(Data([0xFF, 0xFE]) + (srt + session).data(using: .utf16LittleEndian)!) == nil)

    // Declared sites.
    let offline = try Script(hosts: nil)
    let declared = await offline.fetch("https://api.example.com/")
    expect("no hosts, no network", declared.hasPrefix("no ") && declared.contains("hosts"), declared)
    offline.close()

    for (name, answer) in [("127.0.0.1", ["127.0.0.1"]), ("LAN", ["192.168.1.1"]), ("link-local", ["169.254.169.254"]), ("::1", ["::1"]), ("fe80::1", ["fe80::1"]),
                           ("IPv4-mapped", ["::ffff:10.0.0.1"]), ("public and LAN", ["1.1.1.1", "192.168.1.1"])] {
        let addresses = answer.map(v6)
        let script = try Script(hosts: ["api.example.com"], resolver: .init(addresses: { _ in addresses }, proxied: { _ in true }))
        let result = await script.fetch("https://api.example.com/")
        expect("site resolving to \(name)", result.contains("local address"), result)
        script.close()
    }
    let lost = try Script(hosts: ["api.example.com"], resolver: .init(addresses: { _ in [] }, proxied: { _ in false }))
    var result = await lost.fetch("https://api.example.com/")
    expect("unresolved name without a proxy", result.contains("cannot resolve"), result)
    lost.close()

    let site = try Script(hosts: ["api.example.com"])
    for url in ["https://example.com/", "https://evil.api.example.com/", "http://api.example.com/", "https://api.example.com:8443/", "https://api.example.com.:443/",
                "http://127.0.0.1/", "http://localhost/", "https://api.example.com@evil.example.org/"] {
        result = await site.fetch(url)
        expect("refuses \(url)", result.contains("hosts"), result)
    }
    result = await site.fetch("file:///etc/hosts")
    expect("refuses file URLs", result.contains("only http"), result)
    site.close()

    // The DNS answer changes after the lookup: the site now leads to a server here, which has a certificate for another name.
    let rebound = try await LoopbackServer(identity: wrongIdentity()) { _ in LoopbackServer.reply("secret") }
    let policy = HostPolicy(sites: [Origin(scheme: "https", host: "localhost", port: rebound.port)], addresses: [])
    let resolver = HostResolver(addresses: { _ in [[1, 1, 1, 1]] }, proxied: { _ in false })
    var request = URLRequest(url: URL(string: "https://localhost:\(rebound.port)/private")!)
    request.setValue("token", forHTTPHeaderField: "X-Key")
    let strict = URLSession(configuration: .ephemeral)
    do {
        try await policy.check(request.url!, resolver)
        _ = try await GuardedFetch(policy, resolver).run(strict.dataTask(with: request))
        expect("changed DNS answer", false, "got a response")
    } catch {
        let refused: [URLError.Code] = [.serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateHasBadDate]
        expect("changed DNS answer: certificate refused", (error as? URLError).map { refused.contains($0.code) } == true, "\(error)")
        expect("changed DNS answer: connected, nothing sent", rebound.connections > 0 && rebound.received.isEmpty, rebound.received)
    }
    // The same request without validation does arrive, so the case above depends on it.
    let loose = URLSession(configuration: .ephemeral, delegate: TrustAnything(), delegateQueue: nil)
    _ = try? await GuardedFetch(policy, resolver).run(loose.dataTask(with: request))
    expect("without validation the request arrives", rebound.received.contains("/private") && rebound.received.contains("token"), rebound.received)
    loose.invalidateAndCancel()
    rebound.stop()

    // The last check on its own: a plain-HTTP stand-in for a certificate that did match.
    let local = try await LoopbackServer { _ in LoopbackServer.reply("secret") }
    do {
        let open = HostPolicy(sites: [Origin(scheme: "http", host: "localhost", port: local.port)], addresses: [])
        _ = try await GuardedFetch(open, resolver).run(strict.dataTask(with: URL(string: "http://localhost:\(local.port)/")!))
        expect("answer from a local address dropped", false, "got a response")
    } catch {
        expect("answer from a local address dropped", error.localizedDescription.contains("local address"), "\(error)")
    }
    strict.invalidateAndCancel()
    local.stop()

    // Switched off while a name is looked up: a request on the dead session would crash.
    let slow = try Script(hosts: ["api.example.com"], resolver: .init(addresses: { _ in
        try? await Task.sleep(for: .milliseconds(100))
        return [[1, 1, 1, 1]]
    }, proxied: { _ in false }))
    slow.run("aroha.fetch('https://api.example.com/')")
    try await Task.sleep(for: .milliseconds(30))
    slow.close()
    try await Task.sleep(for: .milliseconds(150))
    expect("switched off during a lookup", slow.plugin.jsContext == nil)

    // The address the user typed.
    let second = try await LoopbackServer { _ in LoopbackServer.reply("second") }
    let secondPort = second.port
    let poster = picture(8, 12)
    let first = try await LoopbackServer { path in
        switch path {
        case "/port": LoopbackServer.redirect("http://127.0.0.1:\(secondPort)/x")
        case "/away": LoopbackServer.redirect("https://undeclared.example.org/")
        case "/name": LoopbackServer.redirect("http://localhost:\(secondPort)/x")
        case "/moved": LoopbackServer.redirect("/hello")
        case "/poster.png":
            Data("HTTP/1.1 200 OK\r\nCache-Control: max-age=600\r\nContent-Length: \(poster.count)\r\nConnection: close\r\n\r\n".utf8) + poster
        case "/gone.png": Data("HTTP/1.1 404 Not Found\r\nCache-Control: max-age=600\r\nContent-Length: 4\r\nConnection: close\r\n\r\ngone".utf8)
        case "/a.srt": LoopbackServer.reply(srt)
        case "/a.m3u": LoopbackServer.reply("#EXTM3U\nhttp://127.0.0.1:\(secondPort)/x")
        case "/a.edl": LoopbackServer.reply("# mpv EDL v0\nhttp://127.0.0.1:\(secondPort)/x")
        // No length announced: the cap has to count.
        case "/big": Data("HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n".utf8) + Data(repeating: 0x61, count: 11_000_000)
        default: LoopbackServer.reply("hello")
        }
    }
    let base = "http://127.0.0.1:\(first.port)"
    let home = try Script(hosts: ["config:server"])
    result = await home.fetch(base + "/")
    expect("address not typed yet", result.contains("hosts"), result)
    expect("empty address reads as ''", home.run("aroha.settings.get('server')").isEmpty)
    home.run("aroha.settings.set('server', '\(base)')")
    result = await home.fetch(base + "/")
    expect("script can't choose the address", result.contains("hosts") && home.plugin.lastError != nil, result)
    home.run("aroha.settings.set('host:server', '\(base)')")
    result = await home.fetch(base + "/")
    expect("script can't reach the stored address", result.contains("hosts"), result)

    home.context.settings.setAddress("server", "127.0.0.1:\(first.port)/")
    expect("address is completed", home.run("aroha.settings.get('server')") == base, home.run("aroha.settings.get('server')"))
    result = await home.fetch(base + "/", "{ headers: { Host: 'spoofed', 'X-Key': 'k1' } }")
    expect("typed address works", result == "ok 200 hello", result)
    expect("Host can't be replaced", !first.received.contains("spoofed") && first.received.contains("k1"))
    result = await home.fetch(base + "/", "{ method: 'patch', headers: { 'Content-Type': 'application/json' }, body: { a: 1, b: '二' } }")
    expect("method and object body", result == "ok 200 hello" && first.received.contains("PATCH / HTTP/1.1") && first.received.contains(#"{"a":1,"b":"二"}"#), result)

    // Request injection: nothing of it may reach the server.
    for options in [#"{ method: 'GET /injected HTTP/1.1\r\nHost: evil\r\nX: ' }"#, #"{ method: 'GET http://192.168.1.1/injected HTTP/1.1\r\n\r\nGET' }"#,
                    "{ method: 'GET /injected' }", "{ method: '' }", "{ method: 'CONNECT' }", "{ method: 'trace' }",
                    #"{ headers: { 'X-A: injected\r\nHost': 'evil' } }"#, "{ headers: { 'X A': 'injected' } }", "{ headers: { '': 'injected' } }", "{ headers: { 'Hоst': 'injected' } }",
                    #"{ headers: { 'X-A': '1\r\nHost: injected' } }"#, #"{ headers: { 'X-A': '1\ninjected: 1' } }"#,
                    #"{ headers: { 'X-A': 'injected\u010d1' } }"#, #"{ headers: { 'X-A': 'injected\u20281' } }"#, #"{ headers: { 'X-A': 'injected\u00e9' } }"#,
                    #"{ headers: { 'X-A': 'injected\x7f' } }"#, #"{ headers: { 'X-A': 'injected\x00' } }"#] {
        result = await home.fetch(base + "/", options)
        expect("refuses \(options)", result.contains("invalid method or header"), result)
    }
    expect("no injected byte arrived", !first.received.lowercased().contains("injected") && !first.received.contains("evil"))
    result = await home.fetch(base + "/", #"{ headers: { 'X-B': 'a\tb ~!' } }"#)
    expect("tab and printable ASCII arrive whole", result == "ok 200 hello" && first.received.contains("a\tb ~!\r\n"), result)
    result = await home.fetch(base + "/moved")
    expect("redirect within the address", result == "ok 200 hello", result)
    for path in ["/port", "/away", "/name"] {
        result = await home.fetch(base + path)
        expect("redirect \(path) refused", result.hasPrefix("no ") && result.contains("hosts"), result)
    }
    result = await home.fetch("http://127.0.0.1:\(secondPort)/")
    expect("another port refused", result.contains("hosts"), result)
    result = await home.fetch(base + "/big")
    expect("10 MB cap", result.contains("10 MB"), result)

    // Settings keys.
    home.run("aroha.settings.set('enabled', false); aroha.settings.set('x.enabled', false)")
    expect("enabled and dotted keys", UserDefaults.standard.object(forKey: "plugin.check.access.enabled") == nil
        && UserDefaults.standard.object(forKey: "plugin.check.access.x.enabled") == nil)
    home.run("aroha.settings.set('note', '新')")
    expect("ordinary keys still work", home.run("aroha.settings.get('note')") == "新")
    home.run("aroha.settings.set('list', { a: [1, true, '二'] })")
    expect("objects are kept", home.run("JSON.stringify(aroha.settings.get('list'))") == #"{"a":[1,true,"二"]}"#, home.run("JSON.stringify(aroha.settings.get('list'))"))
    home.run("aroha.settings.set('list', null)")
    expect("null clears", home.run("aroha.settings.get('list')") == "undefined")
    for key in ["count", "level"] {
        home.run("aroha.settings.set('\(key)', 12.5)")
        for value in ["1e300", "-1e300", "1e12", "Infinity", "NaN", "'1e300'", "true", "[1]"] { home.run("aroha.settings.set('\(key)', \(value))") }
        expect("\(key) keeps its last usable number", home.run("aroha.settings.get('\(key)')") == "12.5", home.run("aroha.settings.get('\(key)')"))
    }
    expect("seek range", ScriptPlugin.seekTarget(1e300) == 1e9 && ScriptPlugin.seekTarget(-5) == 0 && ScriptPlugin.seekTarget(12.5) == 12.5
        && ScriptPlugin.seekTarget(.nan) == nil && ScriptPlugin.seekTarget(.infinity) == nil)

    // Subtitles.
    let tracks = await home.tracks("""
        Promise.resolve([{ url: '\(base)/a.srt', title: '字幕', language: 'chi', select: true }, { url: '\(base)/a.m3u' }, { url: '\(base)/a.edl' },
         { url: '\(base)/port' }, { url: 'http://127.0.0.1:\(secondPort)/a.srt' }, { kind: 'audio', url: '\(base)/a.srt' }])
        """)
    let file = tracks.first?.url
    expect("only the real subtitle is offered", tracks.count == 1 && file?.isFileURL == true && file?.pathExtension == "srt"
        && tracks[0].title == "字幕" && tracks[0].select, "\(tracks)")
    expect("subtitle file holds the body", file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } == srt)
    expect("second server never contacted", second.received.isEmpty, second.received)
    let late = home.plugin.jsContext!
    home.close()
    late.evaluateScript("aroha.settings.set('note', 'late')")
    expect("no settings written once switched off", UserDefaults.standard.object(forKey: "plugin.check.access.note") == nil)
    expect("subtitle files removed", home.plugin.subtitleFiles.isEmpty && file.map { !FileManager.default.fileExists(atPath: $0.path) } == true)

    // Pictures for pages. Each script here is a new instance with nothing in memory, as after a launch.
    for (path, exists) in [("/poster.png", true), ("/gone.png", false)] {
        let url = URL(string: base + path)!, before = first.connections
        var shown: [Bool] = []
        for _ in 0..<2 {
            let script = try Script(hosts: ["config:server"])
            script.context.settings.setAddress("server", base)
            shown.append(await script.plugin.artwork.load(.site(url), width: 100) != nil)
            if exists { await settle { ArtworkPipeline.modulePictures.cachedResponse(for: URLRequest(url: url)) != nil } }
            script.close()
        }
        expect(exists ? "a picture is downloaded once" : "a missing picture is asked for again",
               shown == [exists, exists] && first.connections - before == (exists ? 1 : 2), "\(shown), \(first.connections - before) downloads")
    }
    first.stop()
    second.stop()
    return out
}
