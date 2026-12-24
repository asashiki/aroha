import Foundation
@preconcurrency import JavaScriptCore
import os
@testable import ArohaCore
import ArohaDesign
@testable import ArohaPlayer
@testable import ArohaPluginSDK

/// aroha.win as the module directory sees it, serving the module from this checkout.
private let catalogDownload: @Sendable (URL, Int) async throws -> Data = { url, _ in
    let folder = repository.appendingPathComponent("modules/anirss.arohaplugin")
    switch String(url.absoluteString.dropFirst("https://aroha.win/".count)) {
    case "modules/catalog-v2.json":
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        let script = try Data(contentsOf: folder.appendingPathComponent("main.js"))
        return try JSONSerialization.data(withJSONObject: ["schema": 1, "plugins": [
            ["manifest": manifest, "path": "modules/anirss.arohaplugin", "sha256": CatalogFiles.hash(script)]]])
    case "modules/anirss.arohaplugin/main.js":
        return try Data(contentsOf: folder.appendingPathComponent("main.js"))
    default:
        throw CatalogError.missing
    }
}

/// The app as far as this feature goes: the real service manager, plugin host, module and downloaded shows.
@MainActor final class App {
    let home = URL(fileURLWithPath: NSHomeDirectory())
    let service: AniRssService
    let host: PluginHost
    let catalog: PluginCatalog
    private(set) var page: ScriptPage?
    private var records: Task<Void, Never>?
    /// When the open page was told that the records changed, for what step 4 reports.
    private(set) var changes: [Date] = []

    /// Where the service keeps everything, as the programs name it.
    var root: String { real(ArohaPaths.appSupport.appendingPathComponent("services/ani-rss").path) }
    var shows: URL { home.appendingPathComponent("Movies/Aroha/自动追番", isDirectory: true) }

    init() {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        var options = AniRssOptions(root: ArohaPaths.appSupport.appendingPathComponent("services/ani-rss", isDirectory: true),
                                    shows: home.appendingPathComponent("Movies/Aroha/自动追番", isDirectory: true),
                                    helper: URL(fileURLWithPath: environment["E2E_HELPER"]!), home: home)
        // Pinned hashes and sizes stay; only the addresses point here: one stalls, one drops, one has a bad file.
        options.java.addresses = ["stall", "drop", "ok"].map { URL(string: "\(fixtureBase)/dl/\($0)/jre.tar.gz")! }
        options.jar.addresses = ["bad", "ok"].map { URL(string: "\(fixtureBase)/dl/\($0)/ani-rss.jar")! }
        options.isLoopbackOnly = true
        options.startDelay = .milliseconds(200)
        options.stall = .seconds(3)
        // ani-rss's requests to public sites go to the fixture, which refuses them.
        options.proxy = { AniRssProxy(host: "127.0.0.1", port: fixturePort, sites: ["com", "org", "net", "me", "top", "tv", "co", "io", "app", "garden", "moe"]) }
        let kept = OSAllocatedUnfairLock(initialState: String?.none)
        options.keys = AniRssKeys(read: { kept.withLock { $0 } }, write: { key in kept.withLock { $0 = key }; return true })
        options.open = { _ in }
        options.folderChanged = { LocalShows.shared.root = $0 }
        let service = AniRssService(options)
        self.service = service
        let resolver = HostResolver(addresses: { _ in [[1, 1, 1, 1]] }, proxied: { _ in false })
        host = PluginHost(startMarker: ArohaPaths.plugins.appendingPathComponent("starting"), resolver: resolver,
                          protocols: [Bridge.self], openURL: { _ in }, service: { service },
                          feeds: [Origin(URL(string: fixtureBase)!)!], allowsLocalServices: false)
        catalog = PluginCatalog(host: host, app: AppInfo(platform: "macos", version: "2.1.0"), download: catalogDownload)
        // Nothing to hear.
        PlayerModel.engineOptionOverrides = ["ao": "null"]
    }

    /// The addresses ani-rss asks are set where Aroha keeps them as it finds them.
    func pointAtFixture() throws {
        let root = ArohaPaths.appSupport.appendingPathComponent("services/ani-rss", isDirectory: true)
        for folder in ["ani-rss", "config"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try JSONSerialization.data(withJSONObject: ["bgmApi": fixtureBase, "tmdbApi": fixtureBase, "mikanHost": fixtureBase])
            .write(to: root.appendingPathComponent("ani-rss/config.v2.json"))
        try Data("""
            ani-rss:
              sources:
                mikan: { host: "\(fixtureBase)" }
                anibt: { host: "\(fixtureBase)" }
                anime-garden: { api-host: "\(fixtureBase)", web-host: "\(fixtureBase)", bgm-host: "\(fixtureBase)" }

            """.utf8).write(to: root.appendingPathComponent("config/application.yaml"))
    }

    func install() async throws {
        await catalog.refresh()
        guard let entry = catalog.plugins.first(where: { $0.id == moduleId }) else {
            throw Stop("the module is not in the directory: \(catalog.error ?? "not listed")")
        }
        try await catalog.install(entry, consent: catalog.consent(for: entry))
        if !host.usesService(moduleId) { throw Stop("the module from the directory does not get its service") }
    }

    /// Preferences don't follow the home folder, so an earlier run's are still there.
    func forgetSettings() {
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("plugin.\(moduleId).") {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// A kept installation has the module of the run that installed it, so every later part would check old code.
    /// The catalog only replaces a module for a higher version, so the files are written here, with their checksum.
    private func bringModuleUpToDate() {
        let installed = ArohaPaths.plugins.appendingPathComponent("Catalog/\(moduleId).arohaplugin")
        let source = repository.appendingPathComponent("modules/anirss.arohaplugin")
        let file = "main.js", list = "manifest.json"
        guard let old = try? Data(contentsOf: installed.appendingPathComponent(file)) else { return }
        do {
            let new = try Data(contentsOf: source.appendingPathComponent(file))
            guard old != new else { return }
            func object(_ folder: URL) throws -> [String: Any] {
                try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent(list))) as? [String: Any] ?? [:]
            }
            var manifest = try object(installed).merging(object(source)) { _, current in current }
            manifest["catalogSHA256"] = CatalogFiles.hash(new)
            try new.write(to: installed.appendingPathComponent(file))
            try JSONSerialization.data(withJSONObject: manifest).write(to: installed.appendingPathComponent(list))
            say("     the installed module was older than the checkout's: replaced")
        } catch {
            say("FAIL step 2: the installed module could not be replaced: \(error)")
        }
    }

    /// What the app does at launch with modules that are already installed.
    func launch() async {
        bringModuleUpToDate()
        catalog.discoverInstalled()
        await host.activateEnabled()
    }

    var plugin: ScriptPlugin? { host.instance(ScriptPlugin.self, id: moduleId) }

    // MARK: Page

    /// Opens the module's page, or leaves it and comes back.
    func openPage() async throws {
        page?.disappear()
        guard let page = plugin?.pages.first else { throw Stop("the module has no page: \(plugin?.lastError ?? "not active")") }
        self.page = page
        // What ScriptPageView does and a page without a window lacks: the app's records changed, so read again.
        records?.cancel()
        records = Task { [weak self] in
            for await _ in WorkStore.shared.updates() {
                self?.changes.append(.now)
                page.recordsChanged()
            }
        }
        let before = page.content?.revision
        page.appear(width: 900)
        // What it showed before is still there until the module has read everything again.
        _ = await until(20) { page.content?.revision != before || page.error != nil }
    }

    var parts: [PagePart] {
        func all(_ list: [PagePart]) -> [PagePart] { list.flatMap { [$0] + all($0.children ?? []) } }
        return all(page?.content?.parts ?? [])
    }
    static func words(_ part: PagePart) -> [String] {
        let own: [String?] = [part.title, part.text]
        var words = own.compactMap(\.self)
        for child in part.children ?? [] { words += Self.words(child) }
        return words
    }
    var pageText: String { (page?.content?.parts ?? []).flatMap(Self.words).joined(separator: " | ") }
    var problem: String { page?.error ?? plugin?.lastError ?? "page: \(pageText)" }

    /// The part with this title under which a section is listed.
    func section(_ title: String) -> PagePart? {
        parts.first { $0.type == "column" && $0.children?.first?.text == title }
    }

    @discardableResult func click(_ match: (PagePart) -> Bool) -> Bool {
        guard let page, let revision = page.content?.revision, let part = parts.first(where: { $0.onTap != nil && match($0) }),
              let tap = part.onTap else { return false }
        page.send(revision, tap, nil)
        return true
    }
    @discardableResult func click(label: String) -> Bool { click { $0.label == label } }
    @discardableResult func click(title: String) -> Bool { click { $0.title == title } }

    /// The texts of the card of a show that is not subscribed yet, "订阅" button included.
    func card(_ title: String) -> [String] {
        guard let card = parts.first(where: { part in
            let children = part.children ?? []
            return part.type == "column" && children.contains { $0.type == "text" && $0.text == title } && children.contains { $0.type == "button" }
        }) else { return [] }
        return Self.words(card)
    }

    /// Clicks "订阅" on a show's card, opening the list of other shows when it is closed.
    func subscribe(_ title: String) async -> Bool {
        if !parts.contains(where: { $0.label == "订阅 \(title)" }) {
            click { $0.title == "其他正在播出的番" }
            _ = await until(5) { parts.contains { $0.label == "订阅 \(title)" } }
        }
        return click(label: "订阅 \(title)")
    }

    /// The row under 可以看了 that plays this episode.
    func readyLabel(_ title: String, _ episode: Int) -> String { "播放 \(title) 第 \(episode) 集" }
    var ready: [String] { section("可以看了").map { section in
        func all(_ part: PagePart) -> [PagePart] { [part] + (part.children ?? []).flatMap(all) }
        return all(section).filter { $0.type == "row" && $0.onTap != nil }.compactMap(\.label)
    } ?? [] }

    // MARK: Script and service

    /// What a script gets back: "ok <json>" or "no <message>".
    func script(_ call: String, seconds: Double = 60) async -> String {
        plugin?.jsContext?.evaluateScript("""
            globalThis.out = null;
            (async () => \(call))().then((v) => { out = "ok " + JSON.stringify(v); }, (e) => { out = "no " + e.message; });
            """)
        var out = "null"
        _ = await until(seconds) {
            out = plugin?.jsContext?.evaluateScript("out")?.toString() ?? "null"
            return out != "null"
        }
        return out
    }

    func call(_ name: String, body: Any? = nil) async throws -> Any {
        let data = try await service.call(name, body: body.map { try JSONSerialization.data(withJSONObject: $0, options: .fragmentsAllowed) })
        return try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
    }

    func subscriptions() async throws -> [[String: Any]] {
        let list = try await call("listAni") as! [String: Any]
        return (list["weekList"] as! [[String: Any]]).flatMap { $0["items"] as! [[String: Any]] }
    }

    func subscription(_ subject: Int) async throws -> [String: Any]? {
        try await subscriptions().first { ($0["bgmUrl"] as? String)?.hasSuffix("/\(subject)") == true }
    }

    func torrents() async -> [[String: Any]] { ((try? await call("torrentsInfos")) as? [[String: Any]]) ?? [] }

    /// The finished videos and their checksums.
    func downloaded() -> [(path: String, sha256: String)] {
        ((try? LocalShows.shared.files()) ?? []).map { file in
            (file.path, (try? AniRssDownload.hash((LocalShows.shared.root ?? shows).appendingPathComponent(file.path))) ?? "")
        }
    }

    /// Unfinished files where the shows are, except the planted ones and Aroha's hidden folder.
    func unfinishedInShows() -> [String] {
        let root = LocalShows.shared.root ?? shows
        let others = Set(planted.map(\.path))
        return (FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String] ?? []).filter { path in
            path.hasSuffix(".part") && !path.hasPrefix(".aroha-") && !others.contains(root.appendingPathComponent(path).path)
        }
    }

    /// Aroha's hidden folders below a download folder.
    func hidden(in folder: URL) -> [String] {
        (FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String] ?? []).filter {
            ($0 as NSString).lastPathComponent.hasPrefix(".aroha-")
        }
    }

    /// Off and on again, each waited for: switching off takes a moment to begin.
    func restartModule() async -> Bool {
        page?.disappear()
        host.setEnabled(moduleId, false)
        guard await until(60, every: 200, { service.status.state == .none && nothingRuns }) else { return false }
        host.setEnabled(moduleId, true)
        guard await until(10, { service.status.state != .none }) else { return false }
        return await running()
    }

    // MARK: Files that are not Aroha's

    /// What was put there, kept in the work folder: later phases and later runs check the same files again.
    private struct Planted: Codable {
        var path: String
        var isLarge: Bool
        var inode: UInt64
    }

    private static let foreignDate = Date(timeIntervalSince1970: 1_600_000_000)
    /// Smaller than any video of the fixture, or larger.
    private static func foreignContent(isLarge: Bool) -> Data {
        isLarge ? Data(repeating: 0x5A, count: 5 << 20) : Data("not Aroha's".utf8)
    }

    private var manifest: URL { URL(fileURLWithPath: work + "/planted.json") }
    private var planted: [Planted] {
        (try? Data(contentsOf: manifest)).flatMap { try? JSONDecoder().decode([Planted].self, from: $0) } ?? []
    }

    private func inode(_ file: URL) -> UInt64 {
        ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
    }

    /// A file of someone else. One that was planted before stays as it is, so that a change to it still shows.
    func plant(_ file: URL, isLarge: Bool) throws {
        var list = planted
        guard !list.contains(where: { $0.path == file.path }) else { return }
        if !FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.foreignContent(isLarge: isLarge).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Self.foreignDate], ofItemAtPath: file.path)
        }
        list.append(Planted(path: file.path, isLarge: isLarge, inode: inode(file)))
        try JSONEncoder().encode(list).write(to: manifest)
    }

    /// Unfinished files at the top, in a folder of their own and in a show's season folder, and files in folders that are
    /// named like a show.
    func plantForeign() throws {
        // Read from the default folder itself: the list of downloads follows a changed folder.
        let show = ((try? FileManager.default.contentsOfDirectory(atPath: shows.path)) ?? []).filter { $0.hasPrefix("星屑邮差") }.sorted().first ?? "星屑邮差"
        for (name, isLarge) in [("other.mkv.part", false), ("别的下载/other.mkv.part", true), ("\(show)/Season 1/other.mkv.part", true),
                                ("\(show)/notes.txt", false), ("别的下载/\(show)/other.mkv.part", false),
                                ("别的下载/\(show)/Season 1/holiday.mkv", false)] {
            try plant(shows.appendingPathComponent(name), isLarge: isLarge)
        }
    }

    /// Bytes, inode and date of everything that was planted so far.
    func expectForeign(_ step: Int, after what: String) {
        let list = planted
        let changed = list.compactMap { item -> String? in
            let file = URL(fileURLWithPath: item.path), name = String(item.path.dropFirst(shows.path.count + 1))
            guard let data = try? Data(contentsOf: file) else { return "\(name) gone" }
            if data != Self.foreignContent(isLarge: item.isLarge) { return "\(name) rewritten, \(data.count) bytes" }
            if inode(file) != item.inode { return "\(name) replaced" }
            let date = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
            return date == Self.foreignDate ? nil : "\(name) touched"
        }
        expect(step, "\(what): the \(list.count) files that are not Aroha's have the same bytes, inode and date", !list.isEmpty && changed.isEmpty,
               list.isEmpty ? "none were planted" : "\(changed)")
    }

    func running(_ seconds: Double = 180) async -> Bool {
        _ = await until(seconds, every: 200) { service.status.state == .running || service.status.state == .failed }
        return service.status.state == .running
    }

    // MARK: Programs

    /// The three processes of the service, by their arguments.
    func programs() -> (watchdog: [Int32], aniRss: [Int32], downloader: [Int32]) {
        let list = processes(), root = root
        func having(_ text: String) -> [Int32] { list.filter { $0.command.contains(text) }.map(\.pid) }
        return (having("aroha-ani-rss \(root)"), having("-jar \(root)/app/ani-rss.jar"), having("-g \(root)/transmission"))
    }

    var nothingRuns: Bool {
        let p = programs()
        return p.watchdog.isEmpty && p.aniRss.isEmpty && p.downloader.isEmpty
    }

    func record() -> [String: Any] {
        (try? Data(contentsOf: URL(fileURLWithPath: root + "/aroha.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    /// One of each, on the ports Aroha wrote down, and on this Mac only.
    func healthy() -> String? {
        let p = programs()
        guard p.watchdog.count == 1, p.aniRss.count == 1, p.downloader.count == 1 else {
            return "watchdog \(p.watchdog), ani-rss \(p.aniRss), downloader \(p.downloader)"
        }
        let record = record()
        let port = record["port"] as? Int ?? 0
        let control = record["controlPort"] as? Int ?? 0
        let peer = record["peerPort"] as? Int ?? 0
        let service = listeners(of: p.aniRss[0]), downloader = listeners(of: p.downloader[0])
        guard service.contains(port), downloader.contains(control), downloader.contains(peer) else {
            return "recorded ports \(port)/\(control)/\(peer), listening \(service) and \(downloader)"
        }
        return nil
    }

    /// Stops as when the module is switched off, and waits for the programs to go.
    func quit() async -> Bool {
        page?.disappear()
        if PlayerModel.shared.isActive { PlayerModel.shared.stop() }
        host.deactivate(moduleId)
        return await until(60, every: 500) { nothingRuns }
    }

    func real(_ path: String) -> String {
        guard let found = realpath(path, nil) else { return path }
        defer { free(found) }
        return String(cString: found)
    }
}
