import CryptoKit
import Foundation
import os
import Testing
@testable import ArohaCore

private struct Scratch {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-anirss-\(UUID().uuidString)")
    init() { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    func at(_ name: String) -> URL { folder.appendingPathComponent(name) }
    func remove() { try? FileManager.default.removeItem(at: folder) }
}

/// Answers by host name, so that tests can run side by side.
private final class FakeWeb: URLProtocol, @unchecked Sendable {
    struct Answer {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
        /// Never finishes.
        var hangs = false
        var redirect: URL?
    }
    typealias Handler = @Sendable (URLRequest) -> Answer
    private static let handlers = OSAllocatedUnfairLock(initialState: [String: Handler]())
    private static let requests = OSAllocatedUnfairLock(initialState: [URLRequest]())

    static func serve(_ host: String, _ handler: @escaping Handler) { handlers.withLock { $0[host] = handler } }
    static func seen(_ host: String) -> [URLRequest] { requests.withLock { $0.filter { $0.url?.host() == host } } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, let host = url.host(), let handler = Self.handlers.withLock({ $0[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        Self.requests.withLock { $0.append(request) }
        let answer = handler(request)
        let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: answer.headers)!
        if let target = answer.redirect {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !answer.body.isEmpty { client?.urlProtocol(self, didLoad: answer.body) }
        if !answer.hangs { client?.urlProtocolDidFinishLoading(self) }
    }
}

private func json(_ value: Any) -> Data { try! JSONSerialization.data(withJSONObject: value) }
private func object(_ data: Data?) throws -> [String: Any] {
    let data = try #require(data)
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

// MARK: Download

@Suite struct PinnedDownloadTests {
    private let content = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) })

    private func package(_ hosts: String...) -> PinnedFile {
        PinnedFile(addresses: hosts.map { "https://\($0)/file" },
                      sha256: SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined(), size: Int64(content.count))
    }

    /// Like a real server: a part when asked for one.
    private func serve(_ host: String, _ content: Data, ignoresRange: Bool = false, stopsAfter: Int? = nil) {
        FakeWeb.serve(host) { request in
            let start = ignoresRange ? nil : request.value(forHTTPHeaderField: "Range").flatMap { Int($0.dropFirst(6).dropLast()) }
            var answer = FakeWeb.Answer(status: start == nil ? 200 : 206, body: content.dropFirst(start ?? 0))
            answer.headers["Content-Length"] = String(answer.body.count)
            if let start { answer.headers["Content-Range"] = "bytes \(start)-\(content.count - 1)/\(content.count)" }
            if let stopsAfter {
                answer.body = answer.body.prefix(stopsAfter)
                answer.hangs = true
            }
            return answer
        }
    }

    private func fetch(_ package: PinnedFile, _ scratch: Scratch) async throws -> URL {
        try await PinnedDownload.fetch(package, into: scratch.folder, stall: .milliseconds(300), protocols: [FakeWeb.self]) { _ in }
    }

    @Test func anotherAddressGoesOnWhereTheFirstOneStalled() async throws {
        let scratch = Scratch(), hosts = ["stall-a.test", "stall-b.test"]
        defer { scratch.remove() }
        serve(hosts[0], content, stopsAfter: 1_000_000)
        serve(hosts[1], content)
        let file = try await fetch(package(hosts[0], hosts[1]), scratch)
        #expect(try Data(contentsOf: file) == content)
        #expect(FakeWeb.seen(hosts[1]).first?.value(forHTTPHeaderField: "Range") == "bytes=1000000-")
    }

    @Test func goesOnAfterARestart() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        serve("resume.test", content)
        let package = package("resume.test")
        try content.prefix(2_000_000).write(to: scratch.at(package.sha256 + ".part"))
        #expect(PinnedDownload.present(package, in: scratch.folder) == 2_000_000)
        #expect(try Data(contentsOf: try await fetch(package, scratch)) == content)
        #expect(FakeWeb.seen("resume.test").map { $0.value(forHTTPHeaderField: "Range") } == ["bytes=2000000-"])
    }

    @Test func aServerWithoutRangesStartsOver() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        serve("norange.test", content, ignoresRange: true)
        let package = package("norange.test")
        try content.prefix(2_000_000).write(to: scratch.at(package.sha256 + ".part"))
        #expect(try Data(contentsOf: try await fetch(package, scratch)) == content)
    }

    @Test func aWrongFileIsNeverKept() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        var wrong = content
        wrong[5] ^= 1
        serve("wrong.test", wrong)
        let package = package("wrong.test")
        await #expect(throws: AniRssProblem("下载的文件不完整，请再试一次")) { try await fetch(package, scratch) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.folder.path).isEmpty)
    }

    @Test func aDamagedStartIsReplaced() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        serve("damaged.test", content)
        let package = package("damaged.test")
        try Data(repeating: 0, count: 1000).write(to: scratch.at(package.sha256 + ".part"))
        #expect(try Data(contentsOf: try await fetch(package, scratch)) == content)
    }

    @Test func aPageInPlaceOfTheFileKeepsWhatIsThere() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        FakeWeb.serve("portal.test") { _ in .init(headers: ["Content-Length": "5"], body: Data("login".utf8)) }
        let package = package("portal.test")
        try content.prefix(1000).write(to: scratch.at(package.sha256 + ".part"))
        await #expect(throws: AniRssProblem("下载没完成，检查一下网络再试")) { try await fetch(package, scratch) }
        #expect(PinnedDownload.present(package, in: scratch.folder) == 1000)
    }
}

// MARK: Requests

@Suite struct AniRssRequestTests {
    private let ani: [String: Any] = ["id": "fcfc242a-e52a-4982-a00c-e0ef2742f892", "title": "药屋少女的呢喃 (2023)", "season": 3, "offset": 0,
                                      "url": "https://api.animes.garden/feed.xml?subject=568244", "releaseDate": "2026-10-04", "notDownload": [1, 2],
                                      "customDownloadPath": false, "enable": true]

    private func send(_ name: String, _ body: Data) throws -> [String: Any] { try object(try AniRssRequest(name, query: [:], body: body).body) }

    @Test func onlyListedNames() {
        for name in ["config", "setConfig", "update", "listAni/../config", "deleteFile", ""] {
            #expect(throws: AniRssProblem.self) { try AniRssRequest(name, query: [:], body: nil) }
        }
    }

    /// What arrives at the server, whatever the script gives. The request itself succeeds.
    @Test(arguments: [("deleteAni", "deleteFiles"), ("addAni", "override"), ("setAni", "move")])
    func filesAreNeverDeletedOrMoved(_ name: String, _ option: String) async throws {
        let host = "\(name.lowercased()).test"
        FakeWeb.serve(host) { _ in .init(body: json(["code": 200, "message": "ok"])) }
        let client = AniRssClient(URL(string: "https://\(host)")!, key: "k", protocols: [FakeWeb.self]), body = json(name == "deleteAni" ? ["a-1"] : ani)
        let queries: [[String: String]] = [[:], [option: "true"], [option: "false", option.uppercased(): "true"], [option.lowercased(): "true"],
                                           [option + "[]": "true", "x&\(option)": "true"], [option: "true&\(option)=true"]]
        for query in queries {
            _ = try await client.call(try AniRssRequest(name, query: query, body: body))
        }
        #expect(FakeWeb.seen(host).count == 6)
        #expect(FakeWeb.seen(host).allSatisfy { $0.url?.path() == "/api/\(name)" && $0.url?.query() == "\(option)=false" })
        for spliced in ["\(name)?\(option)=true", "\(name)%3F\(option)=true", "\(name)/", "\(name)#"] {
            #expect(throws: AniRssProblem.self) { try AniRssRequest(spliced, query: [:], body: body) }
        }
    }

    @Test func switchingNeedsAClearAnswer() throws {
        let ids = json(["a-1"])
        #expect(try AniRssRequest("batchEnable", query: ["value": "true"], body: ids).query == ["value": "true"])
        for query in [[:], ["value": "1"], ["value": "true&x=2"]] {
            #expect(throws: AniRssProblem.self) { try AniRssRequest("batchEnable", query: query, body: ids) }
        }
    }

    /// The repair of a broken list.
    @Test func theBrokenEntryCanBeDeleted() throws {
        #expect(try AniRssRequest("deleteAni", query: [:], body: Data("[null]".utf8)).body == Data("[null]".utf8))
        #expect(throws: AniRssProblem.self) { try AniRssRequest("deleteAni", query: [:], body: json(["../../x"])) }
    }

    @Test func aRealSubscriptionPassesUnchanged() throws {
        let sent = try send("addAni", json(ani))
        for (key, value) in ani {
            let arrived = sent[key] as? NSObject, given = value as? NSObject
            #expect(arrived == given, "\(key)")
        }
    }

    @Test(arguments: ["../x", "/x", "..", ".", "a/../../b", "a\\b", "${jpTitle}", "a\u{0}b", "a\nb", "  ", ""])
    func titlesThatLeadElsewhere(_ title: String) {
        #expect(throws: AniRssProblem.self) { try send("addAni", json(ani.merging(["title": title]) { _, new in new })) }
    }

    /// What ani-rss makes of "Fate/Zero" and other names that look odd.
    @Test(arguments: ["Fate Zero", "乱马½ (2024)", "Re：从零开始的异世界生活", "...and more", "86"])
    func titlesThatAreFine(_ title: String) throws {
        let sent = try send("addAni", json(ani.merging(["title": title]) { _, new in new }))
        #expect(sent["title"] as? String == title)
    }

    @Test(arguments: ["../../x", "a/b", "", "é"]) func idsThatLeadElsewhere(_ id: String) {
        #expect(throws: AniRssProblem.self) { try send("addAni", json(ani.merging(["id": id]) { _, new in new })) }
    }

    /// ani-rss reads "true" as true and knows older names of the same fields.
    @Test func noOtherPlaceForTheFiles() throws {
        let sent = try send("setAni", json(ani.merging([
            "customDownloadPath": "true", "customDownloadPathTemplate": "/tmp/x", "downloadPath": "/tmp/x",
            "customCompleted": true, "customCompletedPathTemplate": "/tmp/x", "customUploadEnable": 1, "customAlistPath": "true",
            "alistPath": "/tmp/x", "customUploadPathTarget": "/tmp/x", "customRenameTemplateEnable": true,
        ] as [String: Any]) { _, new in new }))
        for on in ["customDownloadPath", "customCompleted", "customUploadEnable", "customRenameTemplateEnable"] { #expect(sent[on] as? Bool == false, "\(on)") }
        #expect(!sent.values.contains { $0 as? String == "/tmp/x" })
        for old in ["downloadPath", "customAlistPath", "alistPath"] { #expect(sent[old] == nil, "\(old)") }
    }

    /// Two parsers may choose differently, so only one value may arrive.
    @Test func aKeyGivenTwiceArrivesOnce() throws {
        var text = String(decoding: json(ani), as: UTF8.self)
        text.removeLast()
        text += #","customDownloadPath":true,"customDownloadPath":"true","title":"../x","title":"好"}"#
        let result = Result { try AniRssRequest("addAni", query: [:], body: Data(text.utf8)).body }
        guard case .success(let body) = result else { return }
        let sent = String(decoding: try #require(body), as: UTF8.self)
        #expect(sent.components(separatedBy: "\"customDownloadPath\"").count == 2)
        #expect(sent.components(separatedBy: "\"title\"").count == 2 && !sent.contains("../x"))
    }

    @Test func whatCannotBeReadIsRefused() {
        let deep = String(repeating: "[", count: 600) + String(repeating: "]", count: 600)
        for body in [#"{"id":"a","tags":\#(deep)}"#, "{", "", "[]", "{}", #""x""#] {
            #expect(throws: AniRssProblem.self) { try AniRssRequest("addAni", query: [:], body: Data(body.utf8)) }
        }
        #expect(throws: AniRssProblem.self) { try AniRssRequest("previewAni", query: [:], body: nil) }
    }
}

// MARK: Client

@Suite struct AniRssClientTests {
    private let base = "http://192.168.1.5:7789"

    @Test func addresses() {
        #expect(AniRssClient.address(" 192.168.1.5:7789/ ")?.absoluteString == base)
        #expect(AniRssClient.address("https://nas.example/ani/")?.absoluteString == "https://nas.example/ani")
        for text in ["", "ftp://a", "http://user:pw@a", "http://a?x=1", "file:///etc/passwd", "http://"] { #expect(AniRssClient.address(text) == nil, "\(text)") }
    }

    @Test func theKeyDoesNotFollowARedirect() async throws {
        FakeWeb.serve("redirecting.test") { _ in .init(status: 302, headers: ["Location": "https://elsewhere.test/"], redirect: URL(string: "https://elsewhere.test/")) }
        FakeWeb.serve("elsewhere.test") { _ in .init(body: json(["code": 200, "message": "ok"])) }
        let client = AniRssClient(URL(string: "https://redirecting.test")!, key: "secret", protocols: [FakeWeb.self])
        await #expect(throws: AniRssClient.Failure.unreachable) { try await client.check() }
        #expect(FakeWeb.seen("elsewhere.test").isEmpty)
    }

    @Test func messagesDoNotCarryTheKey() async throws {
        FakeWeb.serve("telling.test") { _ in .init(body: json(["code": 500, "message": "bad key k3y-k3y"])) }
        let client = AniRssClient(URL(string: "https://telling.test")!, key: "k3y-k3y", protocols: [FakeWeb.self])
        await #expect(throws: AniRssClient.Failure.refused("bad key •••")) { try await client.check() }
    }

    @Test func proxies() {
        let web: [String: Any] = ["HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": 7890]
        #expect(AniRssProxy.from(web) == AniRssProxy(host: "127.0.0.1", port: 7890))
        #expect(AniRssProxy.from(["SOCKSEnable": 1, "SOCKSProxy": "10.0.0.1", "SOCKSPort": 1080]) == AniRssProxy(host: "10.0.0.1", port: 1080, isSocks: true))
        #expect(AniRssProxy.from(web.merging(["HTTPSEnable": 0]) { _, new in new }) == nil)
        #expect(AniRssProxy.from([:]) == nil)
    }
}

// MARK: Files

@Suite struct AniRssFilesTests {
    private func settings(_ files: AniRssFiles) throws -> [String: Any] { try object(try Data(contentsOf: files.data.appendingPathComponent("config.v2.json"))) }

    @Test func onlyOwnSettingsChange() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let files = try AniRssFiles(scratch.at("root")), folder = scratch.at("番剧")
        var record = AniRssRecord()
        (record.port, record.controlPort, record.peerPort) = (50001, 50002, 50003)
        try files.configure(record, folder: folder, proxy: AniRssProxy(host: "127.0.0.1", port: 7890, sites: ["a.test"]), isLoopbackOnly: false)
        var first = try settings(files)
        #expect(first["proxy"] as? Bool == true && first["proxyList"] as? String == "a.test")
        #expect(first["downloadPathTemplate"] as? String == folder.path + "/${title}/Season ${season}")
        // Otherwise a second release of an episode erases the first.
        #expect(first["delete"] as? Bool == true && first["standbyRss"] as? Bool == false && first["fileExist"] as? Bool == true)
        let login = first["login"] as? [String: String]
        #expect(login?["username"] == "aroha" && login?["password"] != nil)

        first["bgmApi"] = "http://127.0.0.1:1"
        first["apiKey"] = "changed"
        try json(first).write(to: files.data.appendingPathComponent("config.v2.json"))
        try files.configure(record, folder: folder, proxy: nil, isLoopbackOnly: false)
        let second = try settings(files)
        #expect(second["bgmApi"] as? String == "http://127.0.0.1:1")
        #expect(second["apiKey"] as? String == record.key && second["proxy"] as? Bool == false)
        #expect(second["login"] as? [String: String] == login)

        let mode = try FileManager.default.attributesOfItem(atPath: files.root.path)[.posixPermissions] as? Int
        #expect(mode == 0o700)
    }

    @Test func theDownloaderIsClosedToOthersAndStopsUploading() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let files = try AniRssFiles(scratch.at("root"))
        try files.configure(AniRssRecord(), folder: scratch.folder, proxy: nil, isLoopbackOnly: false)
        let settings = try object(try Data(contentsOf: files.downloader.appendingPathComponent("settings.json")))
        #expect(settings["rpc-bind-address"] as? String == "127.0.0.1" && settings["rpc-authentication-required"] as? Bool == true)
        #expect(settings["port-forwarding-enabled"] as? Bool == false && settings["dht-enabled"] as? Bool == true)
        #expect(settings["ratio-limit-enabled"] as? Bool == true && settings["idle-seeding-limit-enabled"] as? Bool == true)
        #expect(settings["incomplete-dir"] as? String == files.root.path + "/unfinished" && settings["incomplete-dir-enabled"] as? Bool == true)
        #expect(settings["download-queue-enabled"] as? Bool == true && settings["download-queue-size"] as? Int == 3)
    }

    @Test func aDamagedListComesBack() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let files = try AniRssFiles(scratch.at("root")), list = files.data.appendingPathComponent("ani.v2.json")
        func start(_ text: String?) throws -> Int {
            if let text { try Data(text.utf8).write(to: list) }
            return try files.configure(AniRssRecord(), folder: scratch.folder, proxy: nil, isLoopbackOnly: true)
        }
        func ids() throws -> [String?] {
            let shows = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: list)) as? [[String: Any]])
            return shows.map { $0["id"] as? String }
        }
        #expect(try start(nil) == 0)
        #expect(try start(#"[{"id":"a","title":"A"},{"id":"b","title":"B"}]"#) == 2)
        files.keepList(isLoaded: true)
        for damaged in [#"[{"id":"a","ti"#, "", "null", "{}"] {
            #expect(try start(damaged) == 2, "\(damaged)")
            #expect(try ids() == ["a", "b"])
        }
        // What `addAni` leaves behind when it fails. Without a title the whole list can't be shown.
        #expect(try start(#"[{"id":"a","title":"A"},{},null,{"id":"c"}]"#) == 1)
        #expect(try ids() == ["a"])
        // Until ani-rss has loaded a list, it doesn't take the place of the last good one.
        files.keepList(isLoaded: false)
        #expect(try start("[") == 2)
        // Gone altogether.
        try FileManager.default.removeItem(at: list)
        #expect(try start(nil) == 2)
        #expect(try ids() == ["a", "b"])
        // Emptied on purpose: nothing comes back, and ani-rss has to write a new one.
        #expect(try start("[]") == 0)
        #expect(!files.hasList)
        #expect(try start(nil) == 0)
        // Nothing good to go back to: it starts all the same, and the damaged one is kept.
        #expect(try start("[{") == 0)
        #expect(!files.hasList)
        #expect(try Data(contentsOf: files.root.appendingPathComponent("ani.damaged.json")) == Data("[{".utf8))
    }

    @Test func readyOnceTheSubscriptionsAreThere() {
        let start = ContinuousClock.now
        func verdicts(_ count: Int, _ answers: [(Double, AniRssReadiness.Answer)]) -> [AniRssReadiness.Verdict] {
            var readiness = AniRssReadiness(count: count)
            return answers.map { readiness.hear($1, at: start + .seconds($0)) }
        }
        #expect(verdicts(2, [(0, .none), (1, .count(0)), (2, .count(1)), (3, .count(2)), (4, .count(2))]) == [.wait, .wait, .wait, .wait, .loaded])
        #expect(verdicts(0, [(0, .count(0)), (1, .count(0))]) == [.wait, .loaded])
        #expect(verdicts(0, [(0, .count(0)), (1, .none), (2, .count(0)), (3, .count(0))]) == [.wait, .wait, .wait, .loaded])
        // Fewer than on the disk, or refused because of a broken entry: it ends, so that the page can repair it.
        #expect(verdicts(3, [(0, .count(2)), (29, .count(2)), (30, .count(2))]) == [.wait, .wait, .different])
        #expect(verdicts(1, [(0, .refused), (31, .refused)]) == [.wait, .different])
        // A slow start doesn't use up the time.
        #expect(verdicts(1, [(0, .none), (200, .none), (201, .count(0)), (202, .count(1)), (203, .count(1))]).last == .loaded)
    }

    @Test func lostTasksStartOverAndOthersStay() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let files = try AniRssFiles(scratch.at("root")), now = Date()
        let kept = String(repeating: "a", count: 40), never = String(repeating: "c", count: 40), done = String(repeating: "d", count: 40)
        let gone = String(repeating: "e", count: 40)
        // From AnimeGarden. ani-rss names its note as the link has it, the downloader its file in hex.
        let killed = "6c914e2f40180a449e3b6eadabac485b108e7cc0", noted = "NSIU4L2ADAFEJHR3N2W2XLCILMII47GA"
        let resume = Data("d4:nameli1e2:xyee".utf8)
        func put(_ path: String, _ data: Data = Data("x".utf8), age: Double = 0) throws {
            let file = files.root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
            try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: file.path)
        }
        func has(_ path: String) -> Bool { FileManager.default.fileExists(atPath: files.root.path + "/" + path) }
        try put("transmission/torrents/\(kept).torrent")
        try put("transmission/resume/\(kept).resume", resume)
        try put("transmission/torrents/\(killed).magnet")
        try put("ani-rss/torrents/o/one/\(kept).torrent")
        try put("ani-rss/torrents/o/one/\(noted).txt", age: 300)
        // Noted right before the end and never handed over, and one that was finished and removed long ago.
        try put("ani-rss/torrents/t/two/\(never).torrent", age: 1)
        try put("ani-rss/torrents/t/two/\(done).torrent", age: 3600)
        try put("logs/ani-rss.log")
        // As new as that one, but it was handed over and left the list since.
        try put("ani-rss/torrents/t/two/\(gone).torrent", age: 1)
        files.settle(gone)
        try put("ani-rss/ani.v2.json", json([
            // Two are noted and one isn't to be fetched: all of it. Of the second one most is still to come.
            ["id": "one", "enable": false, "notDownload": [1, 2.5], "currentEpisodeNumber": 1, "totalEpisodeNumber": 3, "score": 7.4],
            ["id": "two", "enable": false, "notDownload": [1, 2.5], "currentEpisodeNumber": 12, "totalEpisodeNumber": 12],
            ["id": "three", "enable": false, "currentEpisodeNumber": 12, "totalEpisodeNumber": 12],
        ]))

        #expect(files.forgetLostTasks())
        #expect(has("transmission/torrents/\(kept).torrent") && has("ani-rss/torrents/o/one/\(kept).torrent"))
        #expect(!has("transmission/torrents/\(killed).magnet") && !has("ani-rss/torrents/o/one/\(noted).txt"))
        #expect(!has("ani-rss/torrents/t/two/\(never).torrent") && has("ani-rss/torrents/t/two/\(done).torrent"))
        #expect(has("ani-rss/torrents/t/two/\(gone).torrent"))
        // Switched off by ani-rss for being complete, by the user, and not concerned.
        let shows = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: files.data.appendingPathComponent("ani.v2.json"))) as? [[String: Any]])
        #expect(shows.map { $0["enable"] as? Bool } == [true, false, false])
        #expect(shows[0]["score"] as? Double == 7.4)
        #expect(!files.forgetLostTasks())
        // The same one as a link and with its content counts once.
        try put("transmission/torrents/\(kept).magnet")
        #expect(files.tasks == [kept])

        // One that the downloader can't read. It would be missed at every start.
        try put("transmission/torrents/\(killed).torrent")
        try put("transmission/resume/\(killed).resume", resume)
        try put("ani-rss/torrents/o/one/\(noted).txt", age: 3600)
        #expect(!files.forgetLostTasks())
        files.dropUnread(loaded: [kept])
        #expect(files.tasks == [kept] && !has("transmission/resume/\(killed).resume") && !has("ani-rss/torrents/o/one/\(noted).txt"))

        // Of what it knew about a task only a part was written, or nothing at all.
        let damaged: [Data] = [resume.dropLast(), resume.prefix(9), Data(), Data(count: 17)]
        for data in damaged {
            try put("transmission/torrents/\(killed).torrent")
            try put("transmission/resume/\(killed).resume", data)
            try put("ani-rss/torrents/o/one/\(noted).txt", age: 3600)
            #expect(files.forgetLostTasks() && files.tasks == [kept], "\(data.count)")
            #expect(!has("transmission/resume/\(killed).resume") && !has("ani-rss/torrents/o/one/\(noted).txt"))
        }
        #expect(has("transmission/torrents/\(kept).torrent") && has("transmission/resume/\(kept).resume") && has("ani-rss/torrents/o/one/\(kept).torrent"))
    }

    private static let task: [String] = (1...5).map { String(repeating: String($0), count: 40) }

    /// A data folder with these tasks, and what a start does with the folders for unfinished downloads.
    private struct Place {
        let files: AniRssFiles, mark = "abcd1234"

        init(_ scratch: Scratch, tasks: [String]) throws {
            files = try AniRssFiles(scratch.at("root"))
            for name in ["Torrents", "Resume"] {
                try FileManager.default.createDirectory(at: files.downloader.appendingPathComponent(name), withIntermediateDirectories: true)
            }
            for task in tasks {
                try Data().write(to: files.downloader.appendingPathComponent("Torrents/\(task).torrent"))
                try note(task, isMoved: false)
            }
        }
        /// As the downloader does.
        func note(_ task: String, isMoved: Bool) throws {
            try Data((isMoved ? "de" : "d14:incomplete-dir1:xe").utf8).write(to: files.downloader.appendingPathComponent("Resume/\(task).resume"))
        }
        func hidden(_ folder: URL) -> URL { AniRssFiles.unfinished(in: folder, mark) }
        func put(_ text: String, _ task: String, in folder: URL) throws {
            let own = hidden(folder).appendingPathComponent(task)
            try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: own.appendingPathComponent("番.mkv.part"))
        }
        func text(_ task: String, in folder: URL) -> String? { try? String(contentsOf: hidden(folder).appendingPathComponent(task + "/番.mkv.part"), encoding: .utf8) }
        /// Returns the earlier ones that are dealt with.
        func start(in folder: URL, earlier: [URL], used: URL?) throws -> Set<String> {
            let earlier = earlier.map(\.path)
            try files.bringUnfinished(to: folder, earlier: earlier, used: used?.path, mark, marker: ".now")
            return files.removeEarlier(earlier, than: folder, mark, marker: ".now")
        }
    }

    /// The folder of the shows can be someone's Downloads folder.
    @Test func nearTheShowsOnlyItsOwnFolderIsTouched() throws {
        let scratch = Scratch(), manager = FileManager.default, own = Self.task[0], stray = Self.task[4]
        defer { scratch.remove() }
        let place = try Place(scratch, tasks: [own]), old = scratch.at("旧"), new = scratch.at("新"), link = scratch.at("同一个")
        let names: [String] = ["电影.mkv.part", "子文件夹/没下完.part", "番/Season 1/番 S01E01.mkv.part", "番/Season 1/封面.jpg", ".aroha-another/番.mkv.part"]
        let others: [URL] = [old, new].flatMap { folder in names.map { folder.appendingPathComponent($0) } }
        let date = Date(timeIntervalSince1970: 1_000_000_000)
        for file in others {
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.path.utf8).write(to: file)
            try manager.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        for task in [own, stray] { try place.put(task, task, in: old) }
        // The same folder by another name, as with a network disk that is connected twice.
        try manager.createSymbolicLink(at: link, withDestinationURL: old)
        #expect(try place.start(in: old, earlier: [link], used: link) == [link.path])
        #expect(try manager.contentsOfDirectory(atPath: place.hidden(old).path) == [own] && place.text(own, in: old) == own)

        // The disk that isn't connected isn't forgotten.
        #expect(try place.start(in: new, earlier: [scratch.at("没插上"), old], used: old) == [old.path])
        #expect(place.text(own, in: new) == own && !manager.fileExists(atPath: place.hidden(old).path))
        #expect(try manager.destinationOfSymbolicLink(atPath: place.files.root.path + "/unfinished") == place.hidden(new).path)

        AniRssFiles.removeUnfinished(in: [new, old], place.mark)
        try place.files.removePrograms()
        #expect(!manager.fileExists(atPath: place.hidden(new).path))
        for file in others {
            #expect(try Data(contentsOf: file) == Data(file.path.utf8), "\(file.path)")
            #expect(try manager.attributesOfItem(atPath: file.path)[.modificationDate] as? Date == date)
        }
    }

    /// Disk A was away, the downloads went on on disk B, then A came back.
    @Test func theFilesUsedLastWin() throws {
        let scratch = Scratch(), manager = FileManager.default, a = scratch.at("A"), b = scratch.at("B"), away = scratch.at("A 拔掉了"), task = Self.task
        defer { scratch.remove() }
        let place = try Place(scratch, tasks: Array(task.prefix(4)))
        for one in [0, 1] { try place.put("old", task[one], in: a) }
        try manager.moveItem(at: a, to: away)
        #expect(try place.start(in: b, earlier: [a], used: a) == [])
        for one in [0, 2] { try place.put("more", task[one], in: b) }
        try manager.moveItem(at: away, to: a)

        // Killed before it was noted that all is there: the same once more.
        try place.files.bringUnfinished(to: a, earlier: [b.path], used: b.path, place.mark, marker: ".killed")
        #expect(try place.start(in: a, earlier: [b], used: b) == [b.path])
        #expect(task.map { place.text($0, in: a) } == ["more", "old", "more", nil, nil])
        #expect(try manager.contentsOfDirectory(atPath: place.hidden(a).path).count == 3 && !manager.fileExists(atPath: place.hidden(b).path))

        // A stays chosen and B comes back: only what is missing comes from there.
        for one in [0, 3, 4] { try place.put("other", task[one], in: b) }
        #expect(try place.start(in: a, earlier: [b], used: a) == [b.path])
        #expect(task.map { place.text($0, in: a) } == ["more", "old", "more", "other", nil])

        // Finished and moved in the meantime: what another disk still has of it is of no use, also when it is chosen again.
        try place.note(task[0], isMoved: true)
        try manager.removeItem(at: place.hidden(a).appendingPathComponent(task[0]))
        try place.put("other", task[0], in: b)
        #expect(try place.start(in: a, earlier: [b], used: a) == [b.path])
        #expect(place.text(task[0], in: a) == nil && !manager.fileExists(atPath: place.hidden(b).path))
        try place.put("other", task[0], in: b)
        #expect(try place.start(in: b, earlier: [a], used: a) == [a.path])
        #expect(task.map { place.text($0, in: b) } == [nil, "old", "more", "other", nil])
    }

    /// A disk is often changed because the old one is failing.
    @Test func aBadOldDiskDoesNotKeepItFromStarting() throws {
        let scratch = Scratch(), manager = FileManager.default, old = scratch.at("旧"), new = scratch.at("新"), task = Self.task
        let place = try Place(scratch, tasks: task), before = place.hidden(old), after = place.hidden(new)
        let bad = before.appendingPathComponent(task[1] + "/番.mkv.part")
        defer {
            for folder in [before, after] { chmod(folder.path, 0o700) }
            scratch.remove()
        }
        for one in task.prefix(3) { try place.put(one, one, in: old) }
        chmod(bad.path, 0)
        chmod(before.path, 0o500)

        // It is the new one that takes nothing: an error, and nothing is lost.
        try manager.createDirectory(at: after, withIntermediateDirectories: true)
        try Data().write(to: after.appendingPathComponent(".now"))
        chmod(after.path, 0o500)
        #expect(throws: AniRssProblem("没下完的搬不到新文件夹，看看磁盘是不是满了")) { try place.start(in: new, earlier: [old], used: old) }
        #expect(try manager.contentsOfDirectory(atPath: before.path).count == 3)
        chmod(after.path, 0o700)

        // What can't be read stays there for the next time.
        #expect(try place.start(in: new, earlier: [old], used: old) == [])
        #expect(task.map { place.text($0, in: new) } == [task[0], nil, task[2], nil, nil])
        chmod(bad.path, 0o600)
        // It arrives. That the old folder can't be removed is no reason to come back again and again.
        #expect(try place.start(in: new, earlier: [old], used: new) == [old.path])
        #expect(place.text(task[1], in: new) == task[1] && manager.fileExists(atPath: before.path))
    }

    @Test func aFolderThatTakesNothingIsNamed() throws {
        let scratch = Scratch(), shows = scratch.at("只读")
        defer { scratch.remove() }
        let place = try Place(scratch, tasks: [])
        try FileManager.default.createDirectory(at: shows, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o500])
        #expect(throws: AniRssProblem("这个下载文件夹放不了东西，换一个试试")) { try place.start(in: shows, earlier: [], used: nil) }
        #expect(AniRssFiles.problem(with: shows, canCreate: false) == AniRssProblem("这个下载文件夹放不了东西，换一个试试"))
        #expect(AniRssFiles.problem(with: scratch.at("没插上"), canCreate: false) == AniRssProblem("找不到下载文件夹，看看硬盘是不是没插上"))
        #expect(AniRssFiles.problem(with: scratch.at("默认"), canCreate: true) == nil)
    }

    /// From the downloader, in the middle of a download.
    private static let resume = """
        ZDEzOmFjdGl2aXR5LWRhdGVpMGUxMDphZGRlZC1kYXRlaTE3OTgxMzgwNTVlMTg6YmFuZHdpZHRoLXByaW9yaXR5aTBlNzpjb3JydXB0aTBlMTE6ZGVzdGluYXRpb242NzovdG1wL2Fyb2hhLWFuaXJzcy1ydW4v
        c2VydmljZS9ydW4vMDI0MTI5LXN3YXAv55uYIEEv5o2i55uYL1NlYXNvbiAxMzpkbmRsaTBlZTk6ZG9uZS1kYXRlaTBlMTA6ZG93bmxvYWRlZGkwZTI0OmRvd25sb2FkaW5nLXRpbWUtc2Vjb25kc2kyZTU6Zmls
        ZXNsNDQ6W0Fyb2hhVGVzdF0gVGVzdCBTaG93IC0gMDIgWzEwODBwXVtDSFNddy5ta3ZlNTpncm91cDA6MTA6aWRsZS1saW1pdGQxMDppZGxlLWxpbWl0aTMwZTk6aWRsZS1tb2RlaTBlZTE0OmluY29tcGxldGUt
        ZGlyMTE3Oi9wcml2YXRlL3RtcC9hcm9oYS1hbmlyc3MtcnVuL3NlcnZpY2UvcnVuLzAyNDEyOS1zd2FwL+aVsOaNriByb290L3VuZmluaXNoZWQvZWFmMmQwZjlkZWIxY2ZhOGU2ZjdjZDc1MGYxYmQ1NDE2MWE4
        M2JmNTY6bGFiZWxzbDc6YW5pLXJzczk6QXJvaGFUZXN0ZTk6bWF4LXBlZXJzaTUwZTQ6bmFtZTQ0OltBcm9oYVRlc3RdIFRlc3QgU2hvdyAtIDAyIFsxMDgwcF1bQ0hTXXcubWt2NjpwYXVzZWRpMGU4OnByaW9y
        aXR5bGkwZWU4OnByb2dyZXNzZDY6YmxvY2tzNDpub25lNjptdGltZXNsaTBlZTY6cGllY2VzMzphbGxlMTE6cmF0aW8tbGltaXRkMTE6cmF0aW8tbGltaXQ4OjEuMDAwMDAwMTA6cmF0aW8tbW9kZWkwZWUyMDpz
        ZWVkaW5nLXRpbWUtc2Vjb25kc2kwZTE5OnNlcXVlbnRpYWxfZG93bmxvYWRpMGUzMDpzZXF1ZW50aWFsX2Rvd25sb2FkX2Zyb21fcGllY2VpMGUxNjpzcGVlZC1saW1pdC1kb3duZDk6c3BlZWQtQnBzaTEwMDAw
        MGUyMjp1c2UtZ2xvYmFsLXNwZWVkLWxpbWl0aTFlMTU6dXNlLXNwZWVkLWxpbWl0aTBlZTE0OnNwZWVkLWxpbWl0LXVwZDk6c3BlZWQtQnBzaTEwMDAwMGUyMjp1c2UtZ2xvYmFsLXNwZWVkLWxpbWl0aTFlMTU6
        dXNlLXNwZWVkLWxpbWl0aTBlZTg6dXBsb2FkZWRpMGVl
        """

    /// It moves a complete download to where its own notes say, before it can be asked anything.
    @Test func theDownloaderKnowsTheNewFolderBeforeItStarts() throws {
        let scratch = Scratch(), new = scratch.at("新 的/番剧"), run = "/tmp/aroha-anirss-run/service/run/024129-swap"
        let tasks: [String] = Self.task + [String(repeating: "6", count: 40)]
        defer { scratch.remove() }
        let place = try Place(scratch, tasks: tasks), real = try #require(Data(base64Encoded: Self.resume, options: .ignoreUnknownCharacters))
        func with(_ new: String, for old: String) throws -> Data {
            var data = real
            data.replaceSubrange(try #require(data.range(of: Data(old.utf8))), with: Data(new.utf8))
            return data
        }
        func going(to folder: String) throws -> Data { try with("11:destination\(folder.utf8.count):\(folder)", for: "11:destination67:\(run)/盘 A/换盘/Season 1") }
        func file(_ index: Int) -> URL { place.files.downloader.appendingPathComponent("Resume/\(tasks[index]).resume") }

        let before: [Data] = [real, try going(to: run + "/换盘/Season 1"), try going(to: "/别处/换盘/Season 1"),
                              // Moved, cut short, and moved without having been noted: it looks for that one where it was going.
                              try with("14:incomplete-die", for: "14:incomplete-dir"), real.dropLast(),
                              try with("15:aroha_next_name3:番14:incomplete-dir", for: "14:incomplete-dir")]
        for index in before.indices { try before[index].write(to: file(index)) }
        // One folder lies in the other.
        let earlier: [String] = [run, run + "/盘 A"]
        for _ in 1...2 {
            try place.files.redirect(to: new, from: earlier)
            for index in [0, 1] { #expect(try Data(contentsOf: file(index)) == going(to: new.path + "/换盘/Season 1"), "\(index)") }
            for index in 2...5 { #expect(try Data(contentsOf: file(index)) == before[index], "\(index)") }
        }
        // Back again, now with the inner one as an earlier folder.
        for _ in 1...2 {
            try place.files.redirect(to: URL(fileURLWithPath: run), from: [run + "/盘 A", new.path])
            #expect(try Data(contentsOf: file(0)) == going(to: run + "/换盘/Season 1"))
        }
    }

    /// Finder leaves something in a folder that it has shown, and a kill the folder itself.
    @Test func anEmptyFolderIsNoDownload() throws {
        let scratch = Scratch(), shows = scratch.at("番剧"), task = Self.task[0]
        defer { scratch.remove() }
        let place = try Place(scratch, tasks: [task]), hidden = place.hidden(shows), own = hidden.appendingPathComponent(task)
        #expect(!AniRssFiles.hasFiles(task, in: hidden))
        try place.put("half", task, in: shows)
        #expect(AniRssFiles.hasFiles(task, in: hidden))
        try FileManager.default.moveItem(at: own.appendingPathComponent("番.mkv.part"), to: own.appendingPathComponent(".DS_Store"))
        #expect(!AniRssFiles.hasFiles(task, in: hidden))
    }

    @Test func aDamagedRecordStillLeadsToTheDownloads() throws {
        let scratch = Scratch(), shows = scratch.at("番剧")
        defer { scratch.remove() }
        let place = try Place(scratch, tasks: []), file = scratch.at("root/aroha.json")
        #expect(place.files.load().mark == nil)
        _ = try place.start(in: shows, earlier: [], used: nil)
        for damaged in ["", #"{"isWanted":tr"#] {
            try Data(damaged.utf8).write(to: file)
            let record = place.files.load()
            #expect(record.mark == place.mark && record.folder == shows.path && record.used == shows.path && !record.isWanted)
            #expect(try Data(contentsOf: scratch.at("root/aroha.damaged.json")) == Data(damaged.utf8))
        }
        try place.files.save(place.files.load())
        #expect(place.files.load().mark == place.mark)
        // The disk is away.
        try Data().write(to: file)
        try FileManager.default.removeItem(at: shows)
        #expect(place.files.load().mark == nil)
    }

    /// ani-rss keeps the name of an episode for an hour. What can't get it any more has to be handed over again.
    @Test func whatAniRssCanStillName() throws {
        let scratch = Scratch(), hash = Self.task[0]
        defer { scratch.remove() }
        let files = try AniRssFiles(scratch.at("root")), cache = files.data.appendingPathComponent("cache/rename-cache.json")
        try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        func isNameable(_ name: String?, _ minutes: Double?, labels: [String] = ["ani-rss", "组"], folder: String = "/番/Season 1") throws -> Bool {
            var entries: [[String: Any]] = []
            if let minutes {
                let until = (Date().timeIntervalSince1970 + minutes * 60) * 1000
                entries.append(["key": hash, "value": "[组] 番 S01E01", "time": Int64(until)])
            }
            try json(entries).write(to: cache)
            let item = AniRssDownloader.Item(hash: hash, folder: folder, progress: 0, name: name, labels: labels, isChecking: false, isStuck: false)
            return item.isNameable(files.names(), reserve: 600)
        }
        #expect(try isNameable("raw - 01.mkv", 1))
        #expect(try !isNameable("raw - 01.mkv", -1) && !isNameable("raw - 01.mkv", nil))
        // Nobody has sent yet what is in it, so it has to last until the next look.
        #expect(try isNameable(nil, 11) && !isNameable(nil, 9))
        #expect(try isNameable("[组] 番 S01E01 (2).mkv", nil) && isNameable("raw.mkv", nil, labels: ["ani-rss", "RENAME"]))
        #expect(try isNameable("[组] 番 S01E05.5.mkv", nil) && isNameable("[组] 番 S01E05", nil))
        // The page doesn't find that one.
        #expect(try !isNameable("[组] 番 S01E05 [1080p].mkv", nil) && !isNameable("[组] 番 S01E05v2.mkv", nil))
        #expect(try isNameable("film.mkv", nil, folder: "/剧场版/番"))
        // ani-rss doesn't see it: the downloader has lost what it knew.
        #expect(try !isNameable("[组] 番 S01E01.mkv", 30, labels: []))
    }

    @Test func theLongestListStaysAside() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let files = try AniRssFiles(scratch.at("root")), aside = scratch.at("root/ani.differs.json")
        try FileManager.default.createDirectory(at: files.data, withIntermediateDirectories: true)
        for count in [2, 1, 3] {
            try json((0..<count).map { ["id": "\($0)", "title": "\($0)"] }).write(to: files.data.appendingPathComponent("ani.v2.json"))
            files.keepList(isLoaded: false)
            #expect((try JSONSerialization.jsonObject(with: Data(contentsOf: aside)) as? [Any])?.count == max(count, 2))
        }
    }

    @Test func oneAtATime() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let files = try AniRssFiles(scratch.at("root"))
        var first = files.lock()
        #expect(first != nil && files.lock() == nil)
        try first?.close()
        first = nil
        #expect(files.lock() != nil)
    }

    /// Another program on that port: UDP everywhere, or TCP on one address.
    private static func take(_ port: Int, _ type: Int32, _ host: in_addr_t) -> Int32 {
        let taken = socket(AF_INET, type, 0)
        var on: Int32 = 1
        setsockopt(taken, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr.s_addr = host.bigEndian
        let status = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(taken, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        #expect(status == 0 && (type == SOCK_DGRAM || listen(taken, 1) == 0))
        return taken
    }

    /// A key goes only to the process that really holds the port.
    @Test func onlyTheHolderOfAPortCounts() {
        var record = AniRssRecord()
        AniRssPrograms.choosePorts(&record)
        let own = Self.take(record.port, SOCK_STREAM, 0x7F00_0001), everywhere = Self.take(record.controlPort, SOCK_STREAM, INADDR_ANY)
        defer { [own, everywhere].forEach { close($0) } }
        #expect(AniRssPrograms.listens(getpid(), on: record.port))
        #expect(!AniRssPrograms.listens(getppid(), on: record.port))
        #expect(!AniRssPrograms.listens(getpid(), on: record.peerPort))
        // Somebody could still take the exact address.
        #expect(!AniRssPrograms.listens(getpid(), on: record.controlPort))
    }

    @Test func takenPortsAreReplaced() throws {
        var record = AniRssRecord()
        AniRssPrograms.choosePorts(&record)
        let before = record
        AniRssPrograms.choosePorts(&record)
        #expect(record.port == before.port && record.controlPort == before.controlPort && record.peerPort == before.peerPort)
        #expect(Set([record.port, record.controlPort, record.peerPort]).count == 3)

        let others = [Self.take(record.port, SOCK_STREAM, 0x7F00_0001), Self.take(record.controlPort, SOCK_STREAM, INADDR_ANY), Self.take(record.peerPort, SOCK_DGRAM, INADDR_ANY)]
        AniRssPrograms.choosePorts(&record)
        #expect(record.port != before.port && record.controlPort != before.controlPort && record.peerPort != before.peerPort)
        others.forEach { close($0) }
        #expect(AniRssPrograms.isFree(before.port, isPeer: false) && AniRssPrograms.isFree(before.peerPort, isPeer: true))
    }
}

// MARK: Downloads

@Suite struct ShowDownloadTests {
    private func task(_ hash: String, _ name: String, _ folder: String, progress: Double = 40, status: Int = 4, size: Int = 500) -> [String: Any] {
        ["hash": hash, "name": name, "savePath": "/Movies/番剧/" + folder, "progress": progress, "completed": 200, "size": size, "status": status]
    }

    private func rows(_ tasks: [[String: Any]], _ folders: [String: Any] = [:], _ shows: [[String: Any]] = []) -> [ShowDownload] {
        let list = json(["weekList": [["items": shows], ["items": []]]])
        return ShowDownload.rows(ShowDownload.Task.unfinished(json(tasks)), names: ShowDownload.Name.all(folders),
                                 subscriptions: ShowDownload.Subscription.all(list))
    }

    /// The module remembers the folder, so this holds after unsubscribing too.
    @Test func theModulesNameCounts() throws {
        let folders: [String: Any] = ["学生会也有洞！ (2026)/Season 1": ["subject": 554779, "title": "学生会也有洞！"]]
        let row = try #require(rows([task("a", "[组] 学生会也有洞！ S01E05.mkv", "学生会也有洞！ (2026)/Season 1")], folders).first)
        #expect(row.title == "学生会也有洞！" && row.episode == 5 && row.progress == 0.4 && row.size == 500 && !row.isQueued)
        #expect(row.cover?.absoluteString.contains("/554779/") == true)
        // Some disks give a path back in the other Unicode form.
        let odd = rows([task("a", "x", "ガンダム/Season 1".decomposedStringWithCanonicalMapping)], ["ガンダム/Season 1": ["subject": 1, "title": "高达"]])
        #expect(odd.first?.title == "高达")
    }

    @Test func aSubscriptionNamesTheRest() throws {
        let show: [String: Any] = ["id": "s", "title": "药屋少女的呢喃 (2023)", "season": 2, "bgmUrl": "https://bgm.tv/subject/486347", "image": "https://a.test/1.jpg"]
        let row = try #require(rows([task("a", "x", "药屋少女的呢喃 (2023)/Season 2")], [:], [show]).first)
        #expect(row.title == "药屋少女的呢喃 第二季" && row.cover?.absoluteString.contains("/486347/") == true)
        let own = try #require(rows([task("a", "[组] 药屋少女的呢喃 S02E03.mkv", "elsewhere")], [:], [show]).first)
        #expect(own.title == "药屋少女的呢喃 第二季" && own.episode == 3)
        // Without a subject there is still ani-rss's own picture.
        let bare = rows([task("a", "x", "番/Season 1")], ["番/Season 1": ["title": "番"]], [["id": "s", "title": "番", "season": 1, "image": "https://a.test/1.jpg"]])
        #expect(bare.first?.title == "番" && bare.first?.cover?.absoluteString == "https://a.test/1.jpg")
    }

    @Test func aFileNameIsNeverShown() {
        // Not named yet: that number can be counted differently.
        for name in ["[Group] Show S02E13 [1080p].mkv", "[Group] Show - 13.mkv", String(repeating: "a", count: 40), "[组] 番 S01E05.5.mkv"] {
            let row = rows([task("a", name, "gone/Season 1", size: 1)]).first
            #expect(row?.title == "番剧" && row?.episode == nil && row?.size == nil && row?.cover == nil, "\(name)")
        }
    }

    @Test func finishedOnesAreLeftOutAndWaitingOnesComeLast() {
        let found = rows([task("wait", "x", "a/Season 1", status: 3), task("done", "x", "a/Season 1", progress: 100), task("run", "x", "a/Season 1")])
        #expect(found.map(\.id) == ["run", "wait"] && found.map(\.isQueued) == [false, true])
    }

    @Test func unsubscribingStopsOnlyWhatIsUnfinishedOfThatSeason() {
        func item(_ hash: String, _ folder: String, _ progress: Double, isChecking: Bool = false) -> AniRssDownloader.Item {
            .init(hash: hash, folder: "/Movies/番剧/" + folder, progress: progress, name: nil, labels: ["ani-rss"], isChecking: isChecking, isStuck: false)
        }
        let items = [item("begun", "番/Season 2", 0.5), item("new", "番/Season 2", 0), item("done", "番/Season 2", 1),
                     item("checking", "番/Season 2", 0.5, isChecking: true), item("season", "番/Season 1", 0.5), item("other", "别的番/Season 2", 0.5)]
        #expect(AniRssDownloader.unfinished(items, of: ["番/Season 2"]).map(\.hash) == ["begun", "new"])
    }

    @Test func onlyThatDownloadsFilesGo() throws {
        let scratch = Scratch(), mark = "abcd", place = AniRssFiles.unfinished(in: scratch.folder, mark), manager = FileManager.default
        defer { scratch.remove() }
        for name in ["one", "two"] { try manager.createDirectory(at: place.appendingPathComponent(name), withIntermediateDirectories: true) }
        AniRssFiles.removeUnfinished("", in: scratch.folder, mark)
        AniRssFiles.removeUnfinished("one", in: scratch.folder, mark)
        #expect(try manager.contentsOfDirectory(atPath: place.path) == ["two"])
    }
}

// MARK: Service

@MainActor @Suite struct AniRssServiceTests {
    private final class Box: Sendable {
        let key = OSAllocatedUnfairLock<String?>(initialState: nil)
        let folder = OSAllocatedUnfairLock<URL?>(initialState: nil)
    }

    private func options(_ scratch: Scratch, _ box: Box = Box()) -> AniRssOptions {
        var options = AniRssOptions(root: scratch.at("root"), shows: scratch.at("shows"), helper: scratch.at("missing"), home: scratch.at("home"))
        options.startDelay = .zero
        options.stall = .milliseconds(100)
        options.protocols = [FakeWeb.self]
        options.keys = AniRssKeys(read: { box.key.withLock { $0 } }, write: { key in box.key.withLock { $0 = key }; return true })
        options.folderChanged = { folder in box.folder.withLock { $0 = folder } }
        options.java = PinnedFile(addresses: ["https://nowhere.test/java"], sha256: "00", size: 60_000_000)
        options.jar = PinnedFile(addresses: ["https://nowhere.test/jar"], sha256: "11", size: 50_000_000)
        return options
    }

    private func until(_ service: AniRssService, _ state: AniRssService.State) async throws {
        for _ in 0..<300 where service.status.state != state { try await Task.sleep(for: .milliseconds(20)) }
        #expect(service.status.state == state, "\(service.status)")
    }

    @Test func nothingIsWrittenBeforeTheUserAsks() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let service = AniRssService(options(scratch))
        service.attach()
        service.restart()
        service.setFolder(scratch.at("other"))
        try await Task.sleep(for: .milliseconds(100))
        #expect(service.status.state == .none && !service.status.own)
        #expect(!FileManager.default.fileExists(atPath: scratch.at("root").path))
        await #expect(throws: AniRssProblem.self) { try await service.call("listAni") }
    }

    @Test func aFailedInstallSaysSoAndGoesOnAtTheNextLaunch() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let service = AniRssService(options(scratch))
        service.attach()
        service.install()
        #expect(service.status.state == .installing && service.status.own && service.status.total == 110)
        try await until(service, .failed)
        #expect(service.status.message == "下载没完成，检查一下网络再试")
        #expect(service.status.done < service.status.total)
        service.detach()
        try await until(service, .none)

        let next = AniRssService(options(scratch))
        next.attach()
        #expect(next.status.state == .installing)
        await next.uninstall()
        #expect(next.status.state == .none)
    }

    /// Choosing a folder must not start what was switched off, also in the moment before it stops.
    @Test func aFolderChosenWhileOffCountsFromTheNextStart() async throws {
        let scratch = Scratch(), box = Box()
        defer { scratch.remove() }
        let service = AniRssService(options(scratch, box))
        service.attach()
        service.install()
        try await until(service, .failed)
        service.detach()
        service.setFolder(scratch.at("soon"))
        #expect(service.status.state == .failed)
        try await until(service, .none)
        service.setFolder(scratch.at("later"))
        try await Task.sleep(for: .milliseconds(200))
        #expect(service.status.state == .none && service.status.own)
        #expect(box.folder.withLock { $0 }?.path == scratch.at("later").path)

        let record = try AniRssFiles(scratch.at("root")).load()
        #expect(record.earlier == [scratch.at("shows").path, scratch.at("soon").path])
        let next = AniRssService(options(scratch, box))
        next.attach()
        #expect(next.folder.path == scratch.at("later").path)
        await next.uninstall()
        // The choice outlives the programs.
        #expect(try AniRssFiles(scratch.at("root")).load().folder == scratch.at("later").path)
    }

    /// Its button. Nothing else would help after the first click could not be saved.
    @Test func tryingAgainInstallsWhatCouldNotBeSaved() async throws {
        let scratch = Scratch(), root = scratch.at("root")
        defer { scratch.remove() }
        // No folder can be made there.
        try Data().write(to: root)
        let service = AniRssService(options(scratch))
        service.attach()
        service.install()
        #expect(service.status.state == .failed && !service.status.own)
        try FileManager.default.removeItem(at: root)
        service.restart()
        #expect(service.status.state == .installing && service.status.own)
        await service.uninstall()
    }

    /// The user's own one is connected, but that couldn't be read for a moment.
    @Test func tryingAgainDoesNotForgetTheUsersOwn() async throws {
        let scratch = Scratch(), box = Box(), blocked = scratch.at("root/aroha.json.new"), saved = scratch.at("root/aroha.json")
        defer {
            chmod(blocked.path, 0o700)
            scratch.remove()
        }
        FakeWeb.serve("mine.test") { _ in .init(body: json(["code": 200, "message": UUID().uuidString, "data": ["total": 1]])) }
        let files = try AniRssFiles(scratch.at("root"))
        var record = AniRssRecord()
        record.address = "https://mine.test"
        try files.save(record)
        box.key.withLock { $0 = "k" }
        // Nothing can be read, and nothing saved.
        try FileManager.default.createDirectory(at: blocked.appendingPathComponent("x"), withIntermediateDirectories: true)
        chmod(blocked.path, 0o500)
        chmod(saved.path, 0)
        let service = AniRssService(options(scratch, box))
        service.attach()
        service.install()
        #expect(service.status.state == .failed)
        chmod(saved.path, 0o600)
        chmod(blocked.path, 0o700)
        service.restart()
        try await until(service, .running)
        #expect(!service.status.own && files.load().address == "https://mine.test")
        await service.uninstall()
    }

    /// A full disk is a good reason to remove it.
    @Test func removingItNeedsNoRoom() async throws {
        let scratch = Scratch(), box = Box(), manager = FileManager.default, blocked = scratch.at("root/aroha.json.new")
        defer {
            chmod(blocked.path, 0o700)
            scratch.remove()
        }
        let files = try AniRssFiles(scratch.at("root")), unfinished = AniRssFiles.unfinished(in: scratch.at("shows"), "abcd1234")
        var record = AniRssRecord()
        record.isWanted = true
        (record.mark, record.host) = ("abcd1234", AniRssSystem.hardwareID)
        try files.save(record)
        for folder in [files.java, files.app, unfinished, blocked.appendingPathComponent("x")] { try manager.createDirectory(at: folder, withIntermediateDirectories: true) }
        box.key.withLock { $0 = "k" }
        // Nothing can be saved.
        chmod(blocked.path, 0o500)
        #expect(throws: (any Error).self) { try files.save(record) }
        await AniRssService(options(scratch, box)).uninstall()
        for folder in [files.java, files.app, unfinished] { #expect(!manager.fileExists(atPath: folder.path), "\(folder.path)") }
        #expect(box.key.withLock { $0 } == nil)
        chmod(blocked.path, 0o700)
        await AniRssService(options(scratch, box)).uninstall()
        #expect(!files.load().isWanted && files.load().mark == "abcd1234")
    }

    /// It connected the user's own one while this one was about to start its own.
    @Test func followsAnotherAroha() async throws {
        let scratch = Scratch(), box = Box()
        defer { scratch.remove() }
        FakeWeb.serve("other.test") { _ in .init(body: json(["code": 200, "message": UUID().uuidString, "data": ["total": 1]])) }
        let files = try AniRssFiles(scratch.at("root"))
        var record = AniRssRecord(), options = options(scratch, box)
        record.isWanted = true
        try files.save(record)
        options.startDelay = .milliseconds(300)
        let service = AniRssService(options)
        service.attach()
        #expect(service.status.own && box.folder.withLock { $0 } != nil)
        record.isWanted = false
        record.address = "https://other.test"
        try files.save(record)
        box.key.withLock { $0 = "k" }
        try await until(service, .running)
        #expect(!service.status.own && box.folder.withLock { $0 } == nil)
        await service.uninstall()
    }

    @Test func aModuleUpdateDoesNotStopIt() async throws {
        let scratch = Scratch(), box = Box()
        defer { scratch.remove() }
        FakeWeb.serve("stays.test") { request in
            .init(body: json(["code": 200, "message": request.url?.lastPathComponent == "ping" ? UUID().uuidString : "ok", "data": ["total": 1]]))
        }
        let service = AniRssService(options(scratch, box))
        service.attach()
        try await service.connect(address: "https://stays.test", key: "k")
        service.detach()
        service.attach()
        try await Task.sleep(for: .seconds(2.5))
        #expect(service.status.state == .running && !service.status.own && box.key.withLock { $0 } == "k")
        #expect(box.folder.withLock { $0 } == nil)
        #expect(try object(try await service.call("listAni"))["total"] as? Int == 1)
        await service.uninstall()
        #expect(box.key.withLock { $0 } == nil && service.status.state == .none)
    }

    /// After 30 of them the user's own browser is locked out.
    @Test func theFirstRefusalStopsAllRequests() async throws {
        let scratch = Scratch(), isOpen = OSAllocatedUnfairLock(initialState: true)
        defer { scratch.remove() }
        FakeWeb.serve("locked.test") { request in
            if request.url?.lastPathComponent == "ping" { return .init(body: json(["code": 200, "message": UUID().uuidString])) }
            return .init(body: json(isOpen.withLock { $0 } ? ["code": 200, "message": "ok"] : ["code": 403, "message": "no"]))
        }
        let service = AniRssService(options(scratch))
        service.attach()
        try await service.connect(address: "https://locked.test", key: "k")
        isOpen.withLock { $0 = false }
        await #expect(throws: AniRssProblem.self) { try await service.call("listAni") }
        #expect(service.status.state == .failed)
        let count = FakeWeb.seen("locked.test").count
        for _ in 0..<5 { _ = try? await service.call("listAni") }
        service.restart()
        #expect(service.prompt?.address == "https://locked.test" && service.prompt?.message != nil)
        #expect(FakeWeb.seen("locked.test").count == count)
        await #expect(throws: AniRssProblem("密钥不对，请重新复制一次")) { try await service.connect(address: "https://locked.test", key: "k2") }
        #expect(FakeWeb.seen("locked.test").filter { $0.value(forHTTPHeaderField: "api-key") == "k2" }.count == 1)
        await service.uninstall()
    }

    @Test func findsTheUsersOwn() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        func put(_ path: String, _ value: Any) throws {
            let file = scratch.at("home/" + path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try json(value).write(to: file)
        }
        #expect(AniRssSystem.ownInstallation(scratch.at("home")).addresses.map(\.port) == [7789])
        try put("ani-rss/config.v2.json", ["apiKey": "default"])
        #expect(AniRssSystem.ownInstallation(scratch.at("home")).key == "default")
        try put("ani-rss-desktop/settings.json", ["settings": ["port": 7800, "dataDir": scratch.at("home/data").path]])
        try put("data/config.v2.json", ["apiKey": "desktop"])
        let own = AniRssSystem.ownInstallation(scratch.at("home"))
        #expect(own.addresses.map(\.port) == [7800, 7789] && own.key == "desktop")
    }

    /// Removed and installed again right away: the new install must not be deleted half way.
    @Test func installingWaitsForTheRemoval() async throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let service = AniRssService(options(scratch))
        service.attach()
        service.install()
        async let removed: Void = service.uninstall()
        // One yield is not always enough for the removal to begin, and installing before it does nothing.
        for _ in 0..<500 where service.status.state != .none { try await Task.sleep(for: .milliseconds(2)) }
        #expect(service.status.state == .none)
        service.attach()
        service.install()
        await removed
        try await until(service, .failed)
        #expect(service.status.own)
        await service.uninstall()
    }

    /// What runs must go on running, whatever keeps the new version from coming.
    @Test(arguments: ["full disk", "damaged", "no way back"]) func anUpdateThatCannotBeginLeavesTheOldVersion(_ what: String) async throws {
        let scratch = Scratch(), blocked = scratch.at("root/backup.new")
        defer { scratch.remove() }
        func put(_ path: String, _ text: String) throws {
            let file = scratch.at(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        var options = options(scratch)
        options.helper = scratch.at("downloader")
        options.proxy = { nil }
        options.jar.sha256 = SHA256.hash(data: Data("new ".utf8)).map { String(format: "%02x", $0) }.joined()
        options.space = { _ in what == "full disk" ? 1_000_000_000 : nil }
        // Notes which version is in place and ends at once.
        try put("downloader", "#!/bin/sh\ncat \"$3/../app/ani-rss.jar\" >>\"$3/../ran\"\n")
        chmod(options.helper.path, 0o755)
        try put("root/jre/Contents/Home/bin/java", "")
        try put("root/app/ani-rss.jar", "old ")
        try put("root/ani-rss/ani.v2.json", "[]")
        try put("root/dl/" + options.jar.sha256, what == "damaged" ? "neu " : "new ")
        var record = AniRssRecord()
        record.isWanted = true
        record.installed = .init(java: options.java.sha256, jar: "old")
        try AniRssFiles(scratch.at("root")).save(record)
        if what == "no way back" {
            try put("root/backup.new/file", "")
            chmod(blocked.path, 0)
        }

        let service = AniRssService(options)
        service.attach()
        try await until(service, .failed)
        chmod(blocked.path, 0o700)
        #expect(service.status.message == "自动追番没能启动，请再试一次")
        #expect(try String(contentsOf: scratch.at("root/ran"), encoding: .utf8) == (what == "full disk" ? "new new old old " : "old old "))
        let after = try AniRssFiles(scratch.at("root")).load()
        #expect(after.installed?.jar == "old" && after.previous == nil && after.rejected.isEmpty)
        #expect(after.key != record.key && after.password != record.password)
        await service.uninstall()
    }

    /// A new Mac was set up from the old one, and both use the same folder on the network.
    @Test func anotherMacKeepsItsUnfinishedDownloads() async throws {
        let scratch = Scratch(), manager = FileManager.default, theirs = AniRssFiles.unfinished(in: scratch.at("shows"), "abcd1234")
        defer { scratch.remove() }
        func put(_ file: URL, _ text: String) throws {
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        var options = options(scratch)
        options.helper = scratch.at("downloader")
        options.proxy = { nil }
        // Ends at once.
        try put(options.helper, "#!/bin/sh\n")
        chmod(options.helper.path, 0o755)
        try put(scratch.at("root/jre/Contents/Home/bin/java"), "")
        try put(scratch.at("root/app/ani-rss.jar"), "")
        try put(theirs.appendingPathComponent("番 S01E01.mkv.part"), "theirs")
        let files = try AniRssFiles(scratch.at("root"))
        var record = AniRssRecord()
        record.isWanted = true
        record.installed = .init(java: options.java.sha256, jar: options.jar.sha256)
        (record.mark, record.host) = ("abcd1234", "another Mac")
        try files.save(record)
        func isUntouched() -> Bool { (try? Data(contentsOf: theirs.appendingPathComponent("番 S01E01.mkv.part"))) == Data("theirs".utf8) }

        let service = AniRssService(options)
        service.attach()
        try await until(service, .failed)
        let own = try #require(files.load().mark)
        #expect(own != "abcd1234" && files.load().host == AniRssSystem.hardwareID && isUntouched())
        #expect(manager.fileExists(atPath: AniRssFiles.unfinished(in: scratch.at("shows"), own).path))
        await service.uninstall()
        #expect(!manager.fileExists(atPath: AniRssFiles.unfinished(in: scratch.at("shows"), own).path) && isUntouched())

        // Removed there before it ever ran.
        try files.save(record)
        await AniRssService(options).uninstall()
        #expect(isUntouched())
        // On the Mac that made it, it goes.
        record.host = AniRssSystem.hardwareID
        try files.save(record)
        await AniRssService(options).uninstall()
        #expect(!manager.fileExists(atPath: theirs.path))
    }

    /// Two Arohas with the same data folder, for example a copy that was opened from the disk image.
    @Test func withoutTheLockNothingChanges() async throws {
        let scratch = Scratch(), box = Box(), taken = AniRssProblem("另一个 Aroha 正在用自动追番，先退出那一个")
        defer { scratch.remove() }
        FakeWeb.serve("second.test") { _ in .init(body: json(["code": 200, "message": UUID().uuidString])) }
        let service = AniRssService(options(scratch, box))
        service.attach()
        // The first one installs it only now.
        let files = try AniRssFiles(scratch.at("root"))
        var lock = files.lock(), record = AniRssRecord()
        #expect(lock != nil)
        (record.isWanted, record.mark, record.folder) = (true, "abcd1234", scratch.at("chosen").path)
        try files.save(record)
        let saved = try Data(contentsOf: scratch.at("root/aroha.json"))

        service.install()
        #expect(service.status.state == .failed && service.status.message == taken.errorDescription)
        await #expect(throws: taken) { try await service.connect(address: "https://second.test", key: "k") }
        await service.uninstall()
        #expect(try Data(contentsOf: scratch.at("root/aroha.json")) == saved)
        #expect(box.key.withLock { $0 } == nil)

        try lock?.close()
        lock = nil
        service.attach()
        service.setFolder(scratch.at("new"))
        #expect(files.load().earlier == [scratch.at("chosen").path] && files.load().mark == "abcd1234")
        await service.uninstall()
    }
}
