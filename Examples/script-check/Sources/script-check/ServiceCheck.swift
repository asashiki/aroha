import Foundation
@preconcurrency import JavaScriptCore
import os
import ArohaCore
@testable import ArohaPluginSDK

// `aroha.service` and `aroha.library.watched`. A loopback server stands in for an ani-rss of the user's own, so nothing
// is downloaded, installed or started.

private let key = "check-key-7f3a9c"

/// Answers like ani-rss: always HTTP 200, the outcome is in `code`.
private func reply(_ code: Int, _ message: String, _ data: String? = nil) -> Data {
    LoopbackServer.reply(#"{"code":\#(code),"message":"\#(message)","t":1\#(data.map { ",\"data\":" + $0 } ?? "")}"#)
}

/// What that server says.
private func answer(_ path: String) -> Data {
    switch path.split(separator: "?").first.map(String.init) ?? "" {
    case "/api/ping": return reply(200, "0b9e6f3c-5a42-4c8e-9a51-3f1f2f7c1d10")
    case "/api/listAni": return reply(200, "success", #"{"total":0,"weekList":[]}"#)
    case "/api/about": return reply(200, "success", #"{"version":"4.1.3"}"#)
    case "/api/refreshAll": return reply(500, "刷新太频繁")
    case "/api/batchEnable", "/api/deleteAni": return reply(200, "修改完成")
    case "/api/rssSource/groups":
        Thread.sleep(forTimeInterval: 0.4)
        return reply(200, "success", "[]")
    default: return path == "/" ? LoopbackServer.reply("<title>ANI-RSS</title>") : reply(404, "not found")
    }
}

/// An ani-rss of the user's own may listen on its usual port. Nothing from here gets there.
private final class UsualPort: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.port == 7789 }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)) }
    override func stopLoading() {}
}

/// What the script left in `out`: "ok <json>" or "no <message>".
@MainActor private func ask(_ plugin: ScriptPlugin, _ call: String, seconds: Double = 5) async -> String {
    plugin.jsContext?.evaluateScript("""
        globalThis.out = null;
        (async () => \(call))().then((v) => { out = "ok " + JSON.stringify(v); }, (e) => { out = "no " + (e instanceof Error ? e.message : "not an Error"); });
        """)
    var out = "null"
    await settle(seconds) {
        out = plugin.jsContext?.evaluateScript("out")?.toString() ?? "null"
        return out != "null"
    }
    return out
}

/// The real manager with nothing real around it: its own folder, no downloader, no addresses to download from, and keys
/// in memory.
@MainActor private func checkService(_ folder: URL) -> AniRssService {
    let saved = OSAllocatedUnfairLock(initialState: String?.none)
    var options = AniRssOptions(root: folder.appendingPathComponent("root", isDirectory: true),
                                shows: folder.appendingPathComponent("shows", isDirectory: true),
                                helper: folder.appendingPathComponent("missing"), home: folder)
    options.java = AniRssPackage(addresses: [], sha256: "", size: 1)
    options.jar = AniRssPackage(addresses: [], sha256: "", size: 1)
    options.isLoopbackOnly = true
    options.protocols = [UsualPort.self]
    options.keys = AniRssKeys(read: { saved.withLock { $0 } }, write: { key in saved.withLock { $0 = key }; return true })
    options.proxy = { nil }
    options.open = { _ in }
    options.folderChanged = { LocalShows.shared.root = $0 }
    return AniRssService(options)
}

private func logged() -> String { (try? String(contentsOf: Log.fileURL, encoding: .utf8)) ?? "" }

@MainActor func serviceCheck() async throws -> [String] {
    var out: [String] = []
    func expect(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        out.append(ok ? "ok   service: \(name)" : "FAIL service: \(name): \(detail())")
    }
    func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    // MARK: Manifest

    func manifest(_ service: String?) -> PluginManifest {
        var m = PluginManifest(id: "a.b", name: "", summary: "", symbol: "", tint: "", config: [])
        m.service = service
        return m
    }
    for service in [nil, "ani-rss", "other"] { expect("accepts \(service ?? "none")", HostAccess.valid(manifest(service))) }
    for service in ["", "a", "Ani-rss", "ani rss", "../ani-rss", "ani-rss\n", "1ani", String(repeating: "a", count: 33)] {
        expect("refuses '\(service)'", !HostAccess.valid(manifest(service)))
    }
    expect("an unknown program needs a newer app", AppInfo.current.unsupportedReason(manifest("other")) == "需要更新 Aroha"
           && AppInfo.current.unsupportedReason(manifest("ani-rss")) == nil)

    // MARK: Without permission

    let made = OSAllocatedUnfairLock(initialState: 0)
    let folder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("service-\(UUID().uuidString)", isDirectory: true)
    let service = checkService(folder)
    let rig = PageRig(service: {
        made.withLock { $0 += 1 }
        return service
    })
    let plain = try rig.start("", id: "service.plain", ["hosts": ["bgm.tv"]])
    for call in ["aroha.service.status()", "aroha.service.call('listAni')", "aroha.service.files()"] {
        let answer = await ask(plain, call)
        expect("\(call) without service is refused", answer.hasPrefix("no ") && answer.contains("\"service\""), answer)
    }
    for call in ["install", "connect", "restart", "openFolder", "play"] {
        plain.lastClick = .now
        plain.jsContext?.evaluateScript("aroha.service.\(call)({})")
        expect("\(call)() without service does nothing", plain.lastError == plain.noService && plain.lastClick != nil, plain.lastError ?? "no error")
    }
    let hidden = await ask(plain, "typeof native + typeof globalThis.native + Object.keys(aroha.service)")
    expect("the script can't reach the functions behind it", hidden.hasPrefix("ok \"undefinedundefined"), hidden)
    plain.deactivate()
    expect("no program without a module that needs it", made.withLock { $0 } == 0)

    // MARK: Status and clicks

    let declared: [String: Any] = ["requires": ["pages", "service"], "service": "ani-rss", "access": ["history"],
                                   "hosts": ["bgm.tv", "lain.bgm.tv", "api.animes.garden", "anibt.net:8443"]]
    let main = """
        let runs = 0, act = () => {};
        aroha.pages.add({ id: "p", title: "P" }, (page) => {
          runs++;
          page.show(() => [{ type: "text", text: aroha.service.status().state }, { type: "button", title: "act", onTap: () => act() }]);
        });
        """
    let plugin = try rig.start(main, id: "service.main", declared)
    guard let page = plugin.pages.first else {
        expect("the module has its page", false, plugin.lastError ?? "no page")
        return out
    }
    func run(_ code: String) -> String { plugin.jsContext?.evaluateScript(code)?.toString() ?? "nil" }
    func runs() -> Int { Int(run("runs")) ?? -1 }
    func click(_ code: String) {
        _ = run("act = () => { \(code) }")
        page.send(page.content?.revision ?? -1, page.content?.parts.first { $0.title == "act" }?.onTap ?? -1, nil)
    }
    page.appear(width: 900)
    await settle { page.content != nil }
    let first = await ask(plugin, "aroha.service.status()")
    let fields = (try? JSONSerialization.jsonObject(with: Data(first.dropFirst(3).utf8))) as? [String: Any]
    expect("status has the six fields", fields.map { Set($0.keys) } == ["state", "own", "done", "total", "message", "notice"]
           && fields?["state"] as? String == "none", first)

    plugin.lastClick = nil
    _ = run("aroha.service.connect(); aroha.service.install(); aroha.service.restart(); aroha.service.openFolder()")
    await pause(50)
    expect("nothing happens without a click", service.status.state == .none && service.prompt == nil && plugin.lastError?.contains("click") == true,
           "\(service.status) \(plugin.lastError ?? "no error")")
    plugin.lastClick = .now - .seconds(2)
    _ = run("aroha.service.install()")
    expect("nor more than 1 s after one", service.status.state == .none, "\(service.status)")
    _ = run("throw new Error('mark')")
    click("aroha.service.connect(); aroha.service.install();")
    await settle { service.prompt != nil }
    expect("one click pays for one call", service.prompt != nil && service.status.state == .none && plugin.lastError?.contains("service.install") == true,
           "\(service.status) \(plugin.lastError ?? "no error")")
    service.prompt = nil

    // MARK: Connected

    let server = try await LoopbackServer(answer)
    defer { server.stop() }
    let before = runs()
    try await service.connect(address: "http://127.0.0.1:\(server.port)", key: key)
    await settle { runs() > before }
    expect("a new state calls the page again", service.status.state == .running && !service.status.own && runs() > before
           && page.content?.parts.first?.text == "running", "\(service.status), \(runs() - before) calls")

    let list = await ask(plugin, "aroha.service.call('listAni')")
    expect("call returns data", list == #"ok {"total":0,"weekList":[]}"#, list)
    let nothing = await ask(plugin, "aroha.service.call('batchEnable', { query: { value: true, gone: null }, body: ['a'], timeout: 1e9 })")
    expect("no data is null, and query and body arrive", nothing == "ok null" && server.received.contains("/api/batchEnable?value=true ")
           && server.received.contains(#"["a"]"#), nothing)
    let failed = await ask(plugin, "aroha.service.call('refreshAll')")
    expect("a failure carries the program's own words", failed == "no 刷新太频繁", failed)

    func paths() -> [String] { server.received.matches(of: /(?:GET|POST) (\S+) HTTP\/1\.1/).map { String($0.1) } }
    /// Refused on this side. A "no" alone may as well be the program's answer to a request that did go out.
    func expectUnsent(_ name: String, _ call: String, says text: String = "no ") async {
        let before = paths().count
        let answer = await ask(plugin, "aroha.service.call(\(call))")
        let sent = paths().dropFirst(before)
        expect(name, answer.hasPrefix("no ") && !answer.contains("not an Error") && answer.contains(text) && sent.isEmpty,
               "\(answer), sent: \(sent.joined(separator: " "))")
    }
    let asked = paths().count, connections = server.connections
    for name in ["'config'", "'setConfig'", "'about'", "'listAni/../config'", "'/listAni'", "'listAni?x=1'", "'LISTANI'", "''", "null", "{}",
                 "{ toString() { throw new Error('trap'); } }", "'listAni\\nX: 1'"] {
        await expectUnsent("call(\(name)) is refused", name)
    }
    for (name, options) in [("a cycle", "(() => { const c = {}; c.self = c; return { body: c }; })()"), ("a function", "{ body: () => 1 }"),
                            ("a getter that throws", "{ get body() { throw new Error('trap'); } }"),
                            ("a query that throws", "{ query: { a: { toString() { throw new Error('trap'); } } } }")] {
        await expectUnsent("a body with \(name) is refused", "'addAni', \(options)")
    }
    await expectUnsent("a body of 2 MB is refused", "'addAni', { body: 'x'.repeat(2e6) }", says: "1 MB")
    expect("nothing refused was sent", server.connections == connections,
           "\(server.connections - connections) requests: \(paths().dropFirst(asked).joined(separator: " "))")

    let deleted = paths().count
    let files = await ask(plugin, "aroha.service.call('deleteAni', { query: { deleteFiles: true }, body: ['a'] })")
    expect("a subscription is deleted without its files, whatever the script asks for",
           files == "ok null" && Array(paths().dropFirst(deleted)) == ["/api/deleteAni?deleteFiles=false"],
           "\(files), sent: \(paths().dropFirst(deleted).joined(separator: " "))")

    expect("files of the user's own ani-rss are not listed", await ask(plugin, "aroha.service.files()") == "ok []")
    _ = run("throw new Error('mark')")
    click("aroha.service.play({ path: 'a/Season 1/a S01E01.mkv', subject: 1, title: 'a', season: 1, episode: 1 })")
    expect("nor played", plugin.lastError?.hasPrefix("service.play") == true, plugin.lastError ?? "no error")

    // MARK: Addresses for ani-rss

    let good = ["https://api.animes.garden/feed.xml?subject=1&fansub=豌豆 字幕组", "https://api.animes.garden", "https://api.animes.garden:443/a",
                "https://anibt.net:8443/rss?bgmId=1", ""]
    let bad = ["http://api.animes.garden/feed.xml", "https://anibt.net/rss", "https://api.animes.garden.example.org/", "https://api.animes.garden@10.0.0.1/",
               "https://api.animes.garden:4430/", "https://api.animes.garden\\\\@10.0.0.1/", "https://user@bgm.tv/", "http://192.168.1.1/", "192.168.1.1",
               "//192.168.1.1/", "file:///etc/passwd", "https://api.animes.garden#@10.0.0.1/", "https://bgm.tv\\r\\nHost: a", " https://bgm.tv/"]
    func allowed(_ name: String, _ body: String) -> Bool {
        do { try plugin.checkAddresses(name, Data(body.utf8)); return true } catch { return false }
    }
    for field in ["url", "image"] {
        for address in good { expect("\(field) '\(address)' may be fetched", allowed("rssToAni", #"{"\#(field)":"\#(address)"}"#)) }
        for address in bad { expect("\(field) '\(address)' may not", !allowed("addAni", #"{"\#(field)":"\#(address)"}"#)) }
    }
    expect("a number is no address", !allowed("rssToAni", #"{"url":3232235777}"#) && !allowed("rssToAni", #"{"url":["https://bgm.tv/"]}"#))
    expect("spare feeds count too", allowed("setAni", #"{"standbyRssList":[{"url":"https://bgm.tv/a"}]}"#) && allowed("setAni", #"{"standbyRssList":null}"#)
           && !allowed("setAni", #"{"standbyRssList":[{"url":"https://bgm.tv/a"},{"url":"http://10.0.0.1/"}]}"#)
           && !allowed("setAni", #"{"standbyRssList":{"url":"http://10.0.0.1/"}}"#))
    for body in [#"{"source":"ag","id":"568244"}"#, #"{"source":"anibt","id":"568244"}"#, #"{"source":"mikan","id":"https://bgm.tv/Home/Bangumi/1"}"#] {
        expect("groups \(body) may be asked for", allowed("rssSource/groups", body))
    }
    // As an address 3232235777 is 192.168.1.1 and 2130706433 is this Mac.
    for body in [#"{"source":"mikan","id":"3232235777"}"#, #"{"source":"mikan","id":"2130706433"}"#, #"{"source":"Mikan","id":"3232235777"}"#,
                 #"{"source":" mikan","id":"3232235777"}"#, #"{"id":"3232235777"}"#, #"{"source":null,"id":"3232235777"}"#,
                 #"{"source":["ag"],"id":"3232235777"}"#, #"{"source":"AG","id":"3232235777"}"#, #"{"source":"ag ","id":"3232235777"}"#,
                 #"{"source":"mikan","id":"http://10.0.0.1/"}"#, #"{"source":"ag","id":"http://10.0.0.1/"}"#, #"{"source":"mikan","id":1}"#,
                 #"{"source":"ag","id":1}"#, #"{"source":"mikan","id":""}"#, #"{"source":"mikan"}"#] {
        expect("groups \(body) may not", !allowed("rssSource/groups", body))
    }
    let opened = String(repeating: "[", count: 600), closed = String(repeating: "]", count: 600)
    let deep = #"{"url":"http://10.0.0.1/","x":\#(opened)\#(closed)}"#
    expect("nesting doesn't hide an address", !allowed("addAni", deep))
    expect("a list of ids is no subscription", allowed("deleteAni", #"["a", null]"#))

    // MARK: Refresh

    await pause(1100)
    var start = runs()
    for _ in 0..<20 {
        page.serviceChanged()
        await pause(20)
    }
    let quick = runs() - start
    await pause(1100)
    expect("at most one call a second, and the last news gets one", quick == 1 && runs() - start == 2, "\(quick), then \(runs() - start)")
    start = runs()
    await pause(1200)
    expect("no call without news", runs() == start, "\(runs() - start) calls")
    page.disappear()
    page.serviceChanged()
    await pause(100)
    expect("no call while the page is closed", runs() == start, "\(runs() - start) calls")
    page.appear(width: 900)
    page.serviceChanged()
    page.disappear()
    await pause(1200)
    expect("nor after it was left", runs() <= start + 1, "\(runs() - start) calls")

    // MARK: Two modules, updates, switching off

    let second = try rig.start("", id: "service.second", declared)
    second.deactivate()
    await pause(300)
    let still = await ask(plugin, "aroha.service.call('listAni')")
    expect("another module switched off leaves it running", still.hasPrefix("ok "), still)

    _ = run("late = 'nothing'; aroha.service.call('rssSource/groups', { body: { source: 'ag', id: '1' } }).then(() => { late = 'came'; }, () => { late = 'came'; })")
    let context = plugin.jsContext
    await pause(100)
    plugin.deactivate()
    await pause(700)
    expect("an answer after switching off is dropped", context?.evaluateScript("late")?.toString() == "nothing", context?.evaluateScript("late")?.toString() ?? "nil")
    context?.evaluateScript("try { aroha.service.status(); late = 'status'; } catch (_) { late = 'threw'; }")
    expect("and the interface is dead", context?.evaluateScript("late")?.toString() == "threw", context?.evaluateScript("late")?.toString() ?? "nil")

    let next = try rig.start(main, id: "service.main", declared)
    let back = await ask(next, "aroha.service.call('listAni')")
    expect("switched back on it works at once", back.hasPrefix("ok "), back)
    server.stop()
    await pause(100)
    let gone = await ask(next, "aroha.service.call('listAni')", seconds: 20)
    expect("an unreachable program is named without its address", gone.hasPrefix("no ") && !gone.contains("127.0.0.1") && !gone.contains("\(server.port)"), gone)
    let answers: [String] = [list, nothing, failed, files, back, gone, first]
    let told = answers.joined() + run("JSON.stringify(aroha.service)")
    expect("the script never sees the key", !told.contains(key))
    expect("nor does the log", !logged().contains(key))

    // MARK: Watched

    let subject = 9_200_001, place = WorkPlace(server: "service-one", series: "service-show", season: 1)
    WorkStore.shared.link(place, subject: subject, origin: .manual, title: "看过的番", seriesTitle: "看过的番")
    let episodes = [1, 2, 4].map { number in
        var item = MediaItem(ref: ItemRef(serverId: "service-one", itemId: "service-\(number)"), kind: .episode, title: "第 \(number) 话")
        item.seriesId = "service-show"
        item.seriesTitle = "看过的番"
        item.parentIndex = 1
        item.index = number
        return item
    }
    WorkStore.shared.setWatched(episodes, true)
    WorkStore.shared.setWatched([episodes[1]], false, at: .now.addingTimeInterval(1))
    let seen = await ask(next, "aroha.library.watched([\(subject), 9200002, \(subject)])")
    let object = (try? JSONSerialization.jsonObject(with: Data(seen.dropFirst(3).utf8))) as? [String: [Int]]
    expect("watched lists what was watched and not taken back", object == ["\(subject)": [1, 4], "9200002": []], seen)
    expect("watched with nothing", await ask(next, "aroha.library.watched([])") == "ok {}")
    for list in ["['a']", "[0]", "[-1]", "[1.5]", "[NaN]", "[null]", "[true, {}]", "[1e30]", "Array(201).fill(1)", "5"] {
        let answer = await ask(next, "aroha.library.watched(\(list))")
        // `5` has no items and `true` is 1: neither names a subject that isn't there.
        let empty = list == "5" && answer == "ok {}"
        expect("watched(\(list)) is refused", answer.hasPrefix("no ") || empty, answer)
    }
    let blind = try rig.start("", id: "service.blind", ["access": ["library"]])
    let refused = await ask(blind, "aroha.library.watched([1])")
    expect("watched needs history", refused.hasPrefix("no ") && refused.contains("\"history\""), refused)
    blind.deactivate()
    next.deactivate()
    await service.uninstall()
    expect("uninstalling forgets the connection", service.status.state == .none, "\(service.status)")

    // MARK: Installed by Aroha

    let mine = checkService(folder.appendingPathComponent("own", isDirectory: true)), home = PageRig(service: { mine })
    let owner = try home.start("", id: "service.own", declared)
    owner.lastClick = .now
    owner.jsContext?.evaluateScript("aroha.service.install()")
    await settle(10) { mine.status.state == .failed }
    let state = await ask(owner, "aroha.service.status()")
    expect("an install that can't be downloaded says so", mine.status.state == .failed && mine.status.own && state.contains(#""state":"failed""#)
           && mine.status.message?.isEmpty == false, state)
    let elsewhere = await ask(owner, "aroha.service.call('rssToAni', { body: { url: 'http://192.168.1.1/' } })")
    expect("a call is held to hosts", elsewhere.contains("hosts"), elsewhere)
    let early = await ask(owner, "aroha.service.call('rssToAni', { body: { url: 'https://bgm.tv/' } })")
    expect("and needs a running program", early.hasPrefix("no ") && !early.contains("hosts"), early)

    let season = mine.folder.appendingPathComponent("测试番/Season 1", isDirectory: true)
    try FileManager.default.createDirectory(at: season, withIntermediateDirectories: true)
    LocalShows.shared.root = mine.folder
    for name in ["[组] 测试番 S01E05.mkv", "[组] 测试番 S01E06.mkv.part", "字幕.ass"] { try Data("x".utf8).write(to: season.appendingPathComponent(name)) }
    try Data("x".utf8).write(to: folder.appendingPathComponent("secret.mkv"))
    try FileManager.default.createSymbolicLink(at: season.appendingPathComponent("link S01E07.mkv"), withDestinationURL: folder.appendingPathComponent("secret.mkv"))
    let shows = await ask(owner, "aroha.service.files()")
    let entries = (try? JSONSerialization.jsonObject(with: Data(shows.dropFirst(3).utf8))) as? [[String: Any]] ?? []
    let date = (entries.first?["date"] as? NSNumber)?.doubleValue ?? 0
    expect("files lists finished videos only, by relative path", entries.count == 1 && entries.first?["path"] as? String == "测试番/Season 1/[组] 测试番 S01E05.mkv"
           && entries.first?["size"] as? Int == 1 && abs(date / 1000 - Date.now.timeIntervalSince1970) < 600, shows)

    /// What the user is told about a file that must not be played.
    func play(_ path: String, _ rest: String = "subject: 9200003, title: '测试番', season: 1, episode: 5") async -> String {
        home.host.toast = nil
        owner.lastClick = .now
        owner.jsContext?.evaluateScript("aroha.service.play({ path: '\(path)', \(rest) })")
        await settle(1) { home.host.toast != nil || owner.lastClick != nil }
        return home.host.toast ?? ""
    }
    for path in ["../../secret.mkv", "测试番/../../../secret.mkv", "/etc/passwd", "测试番/Season 1/link S01E07.mkv", "测试番/Season 1/字幕.ass", "",
                 "测试番/Season 1/[组] 测试番 S01E06.mkv.part", "测试番/Season 1/gone S01E05.mkv"] {
        let told = await play(path)
        expect("'\(path)' is not played, and the user is told", told.hasPrefix("无法播放：") && !told.contains(folder.path), told)
    }
    let wrong = await play("测试番/Season 1/[组] 测试番 S01E05.mkv", "subject: 9200003, title: '测试番', season: 1, episode: 6")
    expect("a wrong episode number is not played", wrong.hasPrefix("无法播放："), wrong)
    for rest in ["title: 'a', season: 1, episode: 5", "subject: 0, title: 'a', season: 1, episode: 5", "subject: 1, title: 5, season: 1, episode: 5",
                 "subject: 1, title: 'a', season: 1, episode: 5.5", "subject: 1, title: 'a', season: true, episode: 5"] {
        let told = await play("测试番/Season 1/[组] 测试番 S01E05.mkv", rest)
        expect("play with { \(rest) } does not use the click", told.isEmpty && owner.lastClick != nil && owner.lastError?.hasPrefix("service.play") == true, told)
    }
    owner.deactivate()
    await mine.uninstall()
    expect("uninstalling keeps the shows", FileManager.default.fileExists(atPath: season.appendingPathComponent("[组] 测试番 S01E05.mkv").path)
           && mine.status.state == .none, "\(mine.status)")
    out += try await officialOnlyCheck(folder)
    try? FileManager.default.removeItem(at: folder)
    return out
}

/// In a release only the official module gets the program, however another one came in and whatever it says about itself.
@MainActor private func officialOnlyCheck(_ folder: URL) async throws -> [String] {
    var out: [String] = []
    func expect(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        out.append(ok ? "ok   service: \(name)" : "FAIL service: \(name): \(detail())")
    }
    let id = "aroha.anirss", other = "service.other", script = "1;"
    defer { for id in [id, other] { UserDefaults.standard.removeObject(forKey: "plugin.\(id).enabled") } }
    let real = checkService(folder.appendingPathComponent("real", isDirectory: true))
    func host(_ allowsLocalServices: Bool) -> PluginHost {
        PluginHost(startMarker: folder.appendingPathComponent("starting"), service: { real }, allowsLocalServices: allowsLocalServices)
    }
    let release = host(false), development = host(true)
    let official = CatalogReceipt(catalogSHA256: CatalogFiles.hash(Data(script.utf8)), catalogSource: nil)
    let unofficial = CatalogReceipt(catalogSHA256: official.catalogSHA256, catalogSource: CatalogSource(
        repo: "mira/tools", repoId: 7, commit: String(repeating: "a", count: 40), stars: 1, license: "MIT"))
    let declared: [String: Any] = ["requires": ["service"], "service": "ani-rss"]

    // Dragged in, or put into the folder by hand.
    let copy = try writeModule(script, id: id, declared)
    let forged = try writeModule(script, id: id, declared.merging(["catalogSHA256": official.catalogSHA256]) { $1 })
    expect("the forged receipt is a good one", CatalogFiles.read(forged.folder)?.receipt == official)
    for (name, module) in [("the official id", copy), ("a forged receipt", forged)] {
        var told = "installed"
        do { _ = try ScriptPlugins.install(from: module.folder, host: release) } catch { told = error.localizedDescription }
        expect("a folder with \(name) is not installed", told == "这个模块只能从「发现」里安装" && release.entries.isEmpty, told)
        expect("nor picked up at launch", ScriptPlugins.registerFolder(module.folder, host: release) == nil && release.entries.isEmpty)
        expect("in development it is, without a receipt", ScriptPlugins.registerFolder(module.folder, host: development) != nil
               && development.usesService(id) && development.entries.map(\.receipt) == [nil])
    }

    /// Past that refusal, as if it had come in some other way.
    func install(_ module: (manifest: PluginManifest, folder: URL), _ receipt: CatalogReceipt?) throws -> ScriptPlugin {
        try release.installScript(module.manifest, at: module.folder, receipt: receipt, enabled: true)
        guard let plugin = release.instance(ScriptPlugin.self, id: module.manifest.id) else { throw CheckError("\(module.manifest.id) did not start") }
        return plugin
    }
    func expectRefused(_ name: String, _ plugin: ScriptPlugin) async {
        for call in ["aroha.service.status()", "aroha.service.call('listAni')", "aroha.service.files()"] {
            let answer = await ask(plugin, call)
            expect("\(call) from \(name) is refused", answer.hasPrefix("no ") && answer.contains("官方模块"), answer)
        }
        plugin.lastClick = .now
        plugin.jsContext?.evaluateScript("aroha.service.restart()")
        expect("a click in \(name) does nothing", plugin.lastError == plugin.noService && plugin.lastClick != nil, plugin.lastError ?? "no error")
    }

    let server = try await LoopbackServer(answer)
    defer { server.stop() }
    let genuine = try writeModule(script, id: id, declared)
    let first = try install(genuine, official)
    try await real.connect(address: "http://127.0.0.1:\(server.port)", key: key)
    let works = await ask(first, "aroha.service.call('listAni')")
    expect("the official module gets the program", works.hasPrefix("ok "), works)

    for (name, receipt) in [("a local module", nil), ("an unofficial one", unofficial), ("another official one", official)] as [(String, CatalogReceipt?)] {
        try await expectRefused(name, install(writeModule(script, id: other, declared), receipt))
        expect("\(name) can be removed", release.uninstall(other))
    }
    // Switching the last user off takes 2 s to count.
    try? await Task.sleep(for: .milliseconds(2500))
    expect("and none of them stops the program", real.status.state == .running, "\(real.status)")

    try await expectRefused("a module with the official id and a repository", install(writeModule(script, id: id, declared), unofficial))
    try await expectRefused("a local module with the official id", install(copy, nil))
    await settle(5) { real.status.state == .none }
    expect("without the official module the program stops", real.status.state == .none, "\(real.status)")
    expect("the local one can be removed", release.uninstall(id))
    let back = try install(genuine, official)
    await settle(10) { real.status.state == .running }
    let again = await ask(back, "aroha.service.call('listAni')")
    expect("and nothing was lost when the official one returns", again.hasPrefix("ok "), "\(real.status) \(again)")
    release.deactivate(id)

    // Through the store, and with a folder that takes the installed package's place at the next launch.
    let entry: [String: Any] = ["manifest": try JSONSerialization.jsonObject(with: Data(contentsOf: genuine.folder.appendingPathComponent("manifest.json"))),
                                "path": "modules/anirss.arohaplugin", "sha256": official.catalogSHA256]
    let list: [String: Any] = ["schema": 1, "plugins": [entry]]
    let feed = try JSONSerialization.data(withJSONObject: list)
    func launch() -> (host: PluginHost, catalog: PluginCatalog) {
        let next = host(false)
        return (next, PluginCatalog(host: next, root: folder.appendingPathComponent("Catalog", isDirectory: true),
                                    app: AppInfo(platform: "macos", version: "2.1.0")) { url, _ in
            switch url.lastPathComponent {
            case "catalog-v2.json": return feed
            case "main.js": return Data(script.utf8)
            default: throw CatalogError.missing
            }
        })
    }
    let before = launch()
    await before.catalog.refresh()
    guard let listed = before.catalog.plugins.first else { throw CheckError("the module is not listed") }
    try await before.catalog.install(listed)
    expect("installed from the store it gets the program", before.host.isActive(id) && before.host.usesService(id))
    before.host.deactivate(id)

    let after = launch()
    _ = try ScriptPlugins.registerFolder(writeModule(script, id: id).folder, host: after.host)
    after.catalog.discoverInstalled()
    await after.host.activate(id)
    await after.catalog.refresh()
    await settle(5) { real.status.state == .none }
    expect("a folder in its place runs without the program", after.host.isActive(id) && !after.host.usesService(id) && real.status.state == .none
           && after.catalog.status(listed) == .conflict, "\(real.status) \(after.catalog.status(listed))")
    expect("that folder can be removed", after.host.uninstall(id))
    try await after.catalog.install(listed)
    await settle(10) { real.status.state == .running }
    expect("and from the store the module comes back to its program", after.host.usesService(id) && real.status.state == .running, "\(real.status)")

    _ = after.host.uninstall(id)
    await settle(1) { real.status.state == .none }
    expect("the program goes with the official module only", real.status.state == .none, "\(real.status)")
    return out
}
