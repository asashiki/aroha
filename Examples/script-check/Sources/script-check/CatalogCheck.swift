import Foundation
import Observation
import os
@testable import ArohaPluginSDK

// Offline check of the module directory: feeds, consent, updates, ownership and takedowns, against a fake aroha.win.

/// Answers from memory and counts what was asked. An unknown file is a 404.
private final class Site: @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: Result<Data, any Error>] = [:]
    private var asked: [String] = []

    subscript(path: String) -> Result<Data, any Error>? {
        get { lock.withLock { files[path] } }
        set { lock.withLock { files[path] = newValue } }
    }
    func requests(_ path: String) -> Int { lock.withLock { asked.filter { $0 == path }.count } }

    @Sendable func download(_ url: URL, _ limit: Int) async throws -> Data {
        let path = String(url.absoluteString.dropFirst("https://aroha.win/".count))
        let file = lock.withLock { asked.append(path); return files[path] }
        guard let data = try file?.get() else { throw CatalogError.missing }
        guard data.count <= limit else { throw CatalogError.limit }
        return data
    }
}

private let officialPath = "modules/catalog-v2.json"
private let communityPath = "modules/community.json"
private let takedownPath = "modules/takedowns.json"
private let offline = Result<Data, any Error>.failure(URLError(.notConnectedToInternet))
private let garbage = Result<Data, any Error>.success(Data("<html>".utf8))
private let prefix = "arohacheck."

private func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) }

private func manifest(_ id: String, _ version: String = "1.0", _ extra: [String: Any] = [:]) -> [String: Any] {
    ["id": id, "name": "检查 \(id)", "summary": "", "symbol": "star", "tint": "#112233", "version": version,
     "kind": "script", "enabledByDefault": true, "config": [Any](), "category": "工具"].merging(extra) { $1 }
}

/// A feed entry and the script it points to.
private struct Listing {
    var entry: [String: Any]
    let script: Data

    static func official(_ manifest: [String: Any], script: String? = nil) -> Listing {
        let script = Data((script ?? "aroha.log('\(manifest["version"]!)');").utf8)
        let name = (manifest["id"] as! String).replacingOccurrences(of: ".", with: "-")
        return Listing(entry: ["manifest": manifest, "path": "modules/\(name).arohaplugin", "sha256": CatalogFiles.hash(script)],
                       script: script)
    }

    static func community(_ manifest: [String: Any], repoId: Int = 7, commit: Character = "a", stars: Int = 1) -> Listing {
        var listing = official(manifest)
        let commit = String(repeating: commit, count: 40)
        listing.entry["path"] = "modules/community/\(manifest["id"]!)/\(commit)"
        listing.entry["source"] = ["repo": "mira/tools", "repoId": repoId, "commit": commit, "stars": stars, "license": "MIT"]
        return listing
    }
}

private extension Site {
    func publish(_ path: String, _ listings: [Listing]) {
        self[path] = .success(json(["schema": 1, "plugins": listings.map(\.entry)]))
        for listing in listings { self["\(listing.entry["path"]!)/main.js"] = .success(listing.script) }
    }
    func takeDown(_ items: [[String: Any]]) { self[takedownPath] = .success(json(["schema": 1, "modules": items])) }
}

@MainActor private struct Bench {
    let site: Site
    let root: URL
    let host: PluginHost
    let catalog: PluginCatalog
    let marker: URL

    init(_ root: URL, site: Site = Site(), version: String? = "2.1.0") {
        self.site = site
        self.root = root
        marker = root.deletingLastPathComponent().appendingPathComponent("starting")
        host = PluginHost(startMarker: marker)
        catalog = PluginCatalog(host: host, root: root, app: AppInfo(platform: "macos", version: version), download: site.download)
        if site[officialPath] == nil { site.publish(officialPath, []) }
    }

    func folder(_ id: String) -> URL { root.appendingPathComponent(id + ".arohaplugin", isDirectory: true) }

    /// Refreshes, agrees to whatever is asked and installs.
    func install(_ id: String) async throws {
        await catalog.refresh()
        guard let plugin = (catalog.plugins + catalog.community).first(where: { $0.id == id }) else { throw CatalogError.missing }
        try await catalog.install(plugin, consent: catalog.consent(for: plugin))
    }
}

@MainActor private func failure(_ body: @MainActor () async throws -> Void) async -> CatalogError? {
    do { try await body(); return nil } catch { return error as? CatalogError }
}

@MainActor func catalogCheck() async -> [String] {
    var out: [String] = []
    func expect(_ ok: Bool, _ what: String) { out.append("\(ok ? "ok" : "FAIL") catalog: \(what)") }

    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("aroha-catalog-\(UUID().uuidString)", isDirectory: true)
    func newRoot() -> URL {
        let parent = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try! fm.createDirectory(at: parent, withIntermediateDirectories: true)
        return parent.appendingPathComponent("Catalog", isDirectory: true)
    }
    defer {
        try? fm.removeItem(at: base)
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("plugin." + prefix) {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    // MARK: Feeds
    do {
        let a = prefix + "a", b = prefix + "b"
        func feed(_ entries: [[String: Any]]) -> Data { json(["schema": 1, "plugins": entries]) }
        let old = Listing.official(manifest(a)).entry
        let official = try? CatalogFiles.parse(feed([old]))
        expect(official?.first?.source == nil && official?.first?.manifest.hosts == nil && official?.count == 1, "entry without the new fields parses")
        var bad = Listing.official(manifest(b)).entry
        bad["sha256"] = "x"
        expect((try? CatalogFiles.parse(feed([old, bad]))) == nil, "one bad official entry rejects the file")

        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for name in ["catalog-v2.json", "catalog.json"] {
            let data = try? Data(contentsOf: repo.appendingPathComponent("modules/\(name)"))
            expect(data.flatMap { try? CatalogFiles.parse($0) } != nil, "modules/\(name) parses")
        }

        let good = Listing.community(manifest(a, "1.0", ["hosts": ["api.example.com"]])).entry
        var broken = manifest(b); broken["name"] = nil
        var elsewhere = Listing.community(manifest(prefix + "c")).entry
        elsewhere["path"] = "modules/community/\(a)/\(String(repeating: "a", count: 40))"
        let served = prefix + "f", asking = prefix + "g"
        let parsed = try? CatalogFiles.parseCommunity(feed([
            Listing.community(broken).entry, elsewhere, Listing.official(manifest(prefix + "d")).entry,
            Listing.community(manifest("aroha.fake")).entry, Listing.community(manifest("example.fake")).entry,
            Listing.community(manifest(prefix + "e", "1.0", ["hosts": ["192.168.1.1"]])).entry,
            Listing.community(manifest(served, "1.0", ["service": "ani-rss"])).entry,
            Listing.community(manifest(asking, "1.0", ["requires": ["service"]])).entry,
            good, Listing.community(manifest(a, "2.0"), repoId: 8).entry,
        ]))
        expect(parsed?.map(\.id) == [a] && parsed?.first?.manifest.version == "1.0", "bad community entries are skipped, the first of an id stays")

        for url in ["https://aroha.win/modules/community-ids.json", "http://aroha.win/modules/community.json",
                    "https://aroha.win.example.com/modules/community.json",
                    "https://aroha.win/modules/community/../\(String(repeating: "a", count: 40))/main.js"] {
            let error = await failure { _ = try await CatalogFiles.download(URL(string: url)!, limit: 10) }
            expect(error == .source, "never downloads \(url)")
        }
    }

    // MARK: Three lists, independent failures
    do {
        let one = prefix + "one", two = prefix + "two"
        let bench = Bench(newRoot()), catalog = bench.catalog, site = bench.site
        site.publish(officialPath, [.official(manifest(one))])
        await catalog.refresh()
        expect(catalog.plugins.map(\.id) == [one] && catalog.community.isEmpty && catalog.error == nil && catalog.communityError == nil,
               "a community feed that is not published yet is no error")
        site[communityPath] = .failure(CatalogError.source)
        await catalog.refresh()
        expect(catalog.plugins.count == 1 && catalog.error == nil && catalog.communityError != nil, "a community failure leaves official modules alone")
        site.publish(communityPath, [.community(manifest(two)), .community(manifest(one))])
        site[officialPath] = offline
        await catalog.refresh()
        expect(catalog.plugins.count == 1 && catalog.error != nil && catalog.community.map(\.id) == [two], "an official failure keeps the last list, official ids win")
    }

    // MARK: Install, consent, update, ownership
    do {
        let one = prefix + "install", two = prefix + "consent"
        let bench = Bench(newRoot()), catalog = bench.catalog, site = bench.site, host = bench.host
        let hosts = ["hosts": ["api.example.com"], "platforms": ["macos", "ios"], "minAppVersion": "2.0"] as [String: Any]
        site.publish(officialPath, [.official(manifest(one, "1.0", hosts))])
        site.publish(communityPath, [.community(manifest(two, "1.0", hosts))])
        await catalog.refresh()
        let official = catalog.plugins[0], first = catalog.community[0]
        expect(catalog.consent(for: official) == nil, "an official install asks nothing")
        let plain = await failure { try await catalog.install(official) }
        expect(plain == nil && host.isActive(one) && host.source(one) == nil, "an official module installs and starts")

        let consent = catalog.consent(for: first)
        expect(consent?.isUpdate == false && consent?.hosts == ["api.example.com"], "a community install lists its sites")
        let refused = await failure { try await catalog.install(first) }
        expect(refused == .consent && !fm.fileExists(atPath: bench.folder(two).path), "without consent nothing is installed")
        site.publish(communityPath, [.community(manifest(two, "1.0", hosts), stars: 99)])
        await catalog.refresh()
        let agreed = await failure { try await catalog.install(first, consent: consent) }
        expect(agreed == nil && host.isActive(two) && host.source(two)?.repoId == 7, "with consent it installs, whatever the star count does")
        let package = CatalogFiles.read(bench.folder(two))
        expect(package?.manifest == first.manifest && package?.receipt.catalogSource?.repo == "mira/tools", "manifest and receipt survive the disk")

        site.publish(communityPath, [.community(manifest(two, "1.1", hosts), commit: "b")])
        await catalog.refresh()
        host.setEnabled(two, false)
        while host.isActive(two) { await Task.yield() }
        let same = catalog.community[0]
        expect(catalog.status(same) == .update && catalog.consent(for: same) == nil, "an update with the same sites asks nothing")
        let updated = await failure { try await catalog.install(same) }
        expect(updated == nil && host.manifest(two)?.version == "1.1" && !host.isActive(two), "an update keeps the switch off")

        let more = hosts.merging(["hosts": ["api.example.com", "b.example.com"]]) { $1 }
        site.publish(communityPath, [.community(manifest(two, "1.2", more), commit: "c")])
        await catalog.refresh()
        let wider = catalog.community[0], added = catalog.consent(for: wider)
        expect(added?.isUpdate == true && added?.hosts == ["b.example.com"], "an update names only the new site")
        let silent = await failure { try await catalog.install(wider) }
        let stale = await failure { try await catalog.install(wider, consent: consent) }
        expect(silent == .consent && stale == .consent && host.manifest(two)?.version == "1.1", "it needs its own consent")
        let widened = await failure { try await catalog.install(wider, consent: added) }
        expect(widened == nil && host.manifest(two)?.version == "1.2", "and installs with it")

        site.publish(communityPath, [.community(manifest(two, "9.0", more), repoId: 8, commit: "d")])
        await catalog.refresh()
        let stranger = catalog.community[0]
        let taken = await failure { try await catalog.install(stranger, consent: catalog.consent(for: stranger)) }
        expect(catalog.status(stranger) == .conflict && taken == .conflict, "another repository cannot update it")

        site.publish(officialPath, [.official(manifest(two, "1.2", more))])
        await catalog.refresh()
        let promoted = catalog.plugins[0]
        expect(catalog.community.isEmpty && catalog.status(promoted) == .update, "an official module replaces the community one")
        let replaced = await failure { try await catalog.install(promoted) }
        expect(replaced == nil && host.source(two) == nil && catalog.status(promoted) == .installed && catalog.status(wider) == .conflict,
               "and is not replaced back")

        let three = prefix + "takeover"
        site.publish(officialPath, [])
        site.publish(communityPath, [.community(manifest(three, "2.0", hosts))])
        let high = await failure { try await bench.install(three) }
        host.setEnabled(three, false)
        while host.isActive(three) { await Task.yield() }
        site.publish(communityPath, [.community(manifest(three, "1.5", hosts), commit: "b")])
        await catalog.refresh()
        expect(high == nil && host.manifest(three)?.version == "2.0" && catalog.community.first.map(catalog.status) == .installed,
               "a lower unofficial version is no update")
        site.publish(officialPath, [.official(manifest(three, "1.5", hosts))])
        await catalog.refresh()
        let lower = catalog.plugins[0], offered = catalog.status(lower)
        let lowered = await failure { try await catalog.install(lower) }
        expect(offered == .update && lowered == nil && host.manifest(three)?.version == "1.5" && host.source(three) == nil,
               "an official module replaces an unofficial one with a higher version")
        expect(CatalogFiles.read(bench.folder(three))?.receipt.catalogSource == nil && !host.isSwitchedOn(three) && !host.isActive(three),
               "and keeps the user's switch")

        var wrong = Listing.official(manifest(prefix + "sha"))
        wrong.entry["sha256"] = String(repeating: "0", count: 64)
        site.publish(officialPath, [wrong])
        let checksum = await failure { try await bench.install(prefix + "sha") }
        expect(checksum == .checksum && !fm.fileExists(atPath: bench.folder(prefix + "sha").path), "a wrong SHA-256 writes nothing")

        // A program is asked for like a site, but only when an update brings it.
        let four = prefix + "service"
        site.publish(officialPath, [.official(manifest(four))])
        let before = await failure { try await bench.install(four) }
        let runs = ["requires": ["service"], "service": "ani-rss"] as [String: Any]
        site.publish(officialPath, [.official(manifest(four, "1.1", runs)), .official(manifest(prefix + "fresh", "1.0", runs))])
        await catalog.refresh()
        if let next = catalog.plugins.first(where: { $0.id == four }), let fresh = catalog.plugins.first(where: { $0.id == prefix + "fresh" }) {
            let asked = catalog.consent(for: next)
            expect(before == nil && asked?.isUpdate == true && asked?.service == "ani-rss" && asked?.hosts == [] && asked?.access == [],
                   "an update that runs a program asks for it")
            let silent = await failure { try await catalog.install(next) }
            let partial = await failure {
                try await catalog.install(next, consent: InstallConsent(plugin: next, isUpdate: true, hosts: [], access: []))
            }
            expect(silent == .consent && partial == .consent && host.manifest(four)?.version == "1.0", "and is not installed without a yes to it")
            expect(catalog.consent(for: fresh) == nil, "a new official module with a program asks nothing")
        } else {
            expect(false, "official modules with a program are listed")
        }
    }

    // MARK: Packages written by apps that did not know `hosts`
    do {
        let id = prefix + "old"
        let bench = Bench(newRoot())
        func leave(_ manifest: [String: Any]) {
            let folder = bench.folder(manifest["id"] as! String), script = Data("1;".utf8)
            try! fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try! json(manifest.merging(["catalogSHA256": CatalogFiles.hash(script)]) { $1 }).write(to: folder.appendingPathComponent("manifest.json"))
            try! script.write(to: folder.appendingPathComponent("main.js"))
        }
        leave(manifest(id))
        leave(manifest("aroha.aniskip", "1.1.0"))
        bench.catalog.discoverInstalled()
        expect(bench.host.manifest("aroha.aniskip")?.hosts == ["api.aniskip.com"], "an installed AniSkip keeps its site")
        bench.site.publish(officialPath, [.official(manifest(id, "1.0", ["hosts": ["api.example.com"]])),
                                          .official(manifest("aroha.aniskip", "1.1.0", ["hosts": ["api.aniskip.com"]]))])
        await bench.catalog.refresh()
        let status = bench.catalog.plugins.map(bench.catalog.status)
        expect(status == [.update, .installed], "a package that lost its hosts is offered again, AniSkip is not")
    }

    // MARK: Platform and app version
    do {
        let bench = Bench(newRoot())
        bench.site.publish(officialPath, [.official(manifest(prefix + "win", "1.0", ["platforms": ["windows"]])),
                                          .official(manifest(prefix + "mac", "1.0", ["platforms": ["macos"]])),
                                          .official(manifest(prefix + "new", "1.0", ["minAppVersion": "2.2.0"]))])
        await bench.catalog.refresh()
        expect(bench.catalog.plugins.map(\.id) == [prefix + "mac", prefix + "new"], "modules for other platforms are not listed")
        if let new = bench.catalog.plugins.last {
            let refused = await failure { try await bench.catalog.install(new) }
            expect(bench.catalog.status(new) == .unsupported && bench.catalog.unsupportedReason(new) == "需要 Aroha 2.2.0" && refused == .conflict,
                   "a module for a newer app is refused with the reason")
            let reasons = ["2.2.0-beta.1", "2.2", "2.10.1", nil].map { AppInfo(platform: "macos", version: $0).unsupportedReason(new.manifest) }
            expect(reasons.allSatisfy { $0 == nil }, "2.2.0-beta.1, 2.2, 2.10.1 and no version may run it")
        }
        let local = base.appendingPathComponent("local.arohaplugin", isDirectory: true)
        try! fm.createDirectory(at: local, withIntermediateDirectories: true)
        try! Data("1;".utf8).write(to: local.appendingPathComponent("main.js"))
        let development = PluginHost(startMarker: bench.marker, allowsLocalServices: true)
        func registers(_ extra: [String: Any]) -> Bool {
            try! json(manifest(prefix + "local", "1.0", extra)).write(to: local.appendingPathComponent("manifest.json"))
            return ScriptPlugins.registerFolder(local, host: development) != nil
        }
        expect(registers([:]) && !registers(["platforms": ["windows"]]) && !registers(["hosts": ["*.example.com"]]),
               "a local folder obeys the same fields")
        expect(registers(["service": "ani-rss", "requires": ["service"]]) && !registers(["service": "other"]) && !registers(["service": "Ani RSS"])
               && !registers(["service": ["ani-rss"]]), "in development a local folder may use a program this app knows")
    }

    // MARK: Takedowns
    do {
        let id = prefix + "down"
        let bench = Bench(newRoot()), catalog = bench.catalog, site = bench.site, host = bench.host
        let line: [String: Any] = ["id": id, "reason": "会上传观看记录"]
        site.publish(communityPath, [.community(manifest(id))])
        let installed = await failure { try await bench.install(id) }
        let listed = catalog.community[0]
        site.takeDown([line])
        await catalog.refresh()
        expect(installed == nil && !host.isActive(id) && !host.isEnabled(id) && host.takedown(id)?.reason == "会上传观看记录"
                && host.toast?.hasSuffix("已下架，已停用") == true, "a running module is stopped and the reason is kept")
        host.toast = nil
        host.setEnabled(id, true)
        await host.activate(id)
        expect(!host.isActive(id) && host.isSwitchedOn(id), "it cannot be switched on, the user's switch is untouched")
        host.uninstall(id)
        let again = await failure { try await catalog.install(listed, consent: InstallConsent(plugin: listed, isUpdate: false, hosts: [], access: [])) }
        expect(catalog.community.isEmpty && again == .conflict, "it cannot be installed again")

        // Next launch, offline: the cached list applies before anything starts.
        site.takeDown([])
        _ = await failure { try await bench.install(id) }
        site.takeDown([line])
        await catalog.refresh()
        site[takedownPath] = offline
        let next = Bench(bench.root, site: site)
        next.catalog.discoverInstalled()
        await next.host.activateEnabled()
        expect(next.host.takedown(id) != nil && !next.host.isActive(id), "the cached list holds at the next launch without network")

        site[takedownPath] = garbage
        await next.catalog.refresh()
        expect(next.host.takedown(id) != nil && TakedownFile(root: bench.root, download: site.download).cached()?.count == 1,
               "an unusable list keeps the old one")

        site.takeDown([])
        await next.catalog.refresh()
        for _ in 0..<200 where !next.host.isActive(id) { try? await Task.sleep(for: .milliseconds(10)) }
        expect(next.host.isActive(id), "off the list, it runs again as the user left it")

        site.takeDown([line.merging(["fixedIn": "1.1"]) { $1 }])
        site.publish(communityPath, [.community(manifest(id, "1.1"), commit: "b")])
        await next.catalog.refresh()
        let stopped = !next.host.isActive(id)
        let fixed = await failure { try await next.install(id) }
        expect(stopped && fixed == nil && next.host.takedown(id) == nil && next.host.isActive(id), "the fixed version installs and starts")

        let manual = PluginHost()
        manual.registerScript(listed.manifest, at: bench.folder(id), receipt: nil)
        manual.apply([Takedown(id: id, reason: "x", fixedIn: nil, repo: nil)])
        expect(manual.takedown(id) == nil, "a folder installed by hand is left alone")
        for host in [host, next.host] { host.deactivate(id) }
    }

    // MARK: Scripts that take the app down while they start
    do {
        let id = prefix + "start", broken = prefix + "broken"
        let bench = Bench(newRoot()), site = bench.site, host = bench.host, marker = bench.marker
        site.publish(officialPath, [.official(manifest(id), script: "aroha.toast('up');")])
        // The toast changes while the script runs: look at the disk at that moment.
        let seen = OSAllocatedUnfairLock<String?>(initialState: nil)
        withObservationTracking { _ = host.toast } onChange: {
            let name = try? String(contentsOf: marker, encoding: .utf8)
            seen.withLock { $0 = name }
        }
        let installed = await failure { try await bench.install(id) }
        let named = seen.withLock { $0 }
        expect(installed == nil && host.isActive(id) && named == id && !fm.fileExists(atPath: marker.path),
               "a script is named on disk only while it starts")
        site.publish(officialPath, [.official(manifest(broken), script: "throw new Error('x');")])
        let failed = await failure { try await bench.install(broken) }
        expect(failed == .activation && !fm.fileExists(atPath: marker.path), "a failed start leaves no marker")

        try! Data(id.utf8).write(to: marker)
        let next = Bench(bench.root, site: site)
        next.catalog.discoverInstalled()
        await next.host.activateEnabled()
        expect(next.host.manifest(id) != nil && !next.host.isActive(id) && !next.host.isSwitchedOn(id)
                && !fm.fileExists(atPath: marker.path) && next.host.toast == "「检查 \(id)」上次启动时出错，已停用",
               "after a crash the module is listed, switched off and named once")
        next.host.setEnabled(id, true)
        await next.host.activate(id)
        let last = Bench(bench.root, site: site)
        last.catalog.discoverInstalled()
        await last.host.activateEnabled()
        expect(next.host.isActive(id) && last.host.isActive(id) && last.host.toast == "up" && !fm.fileExists(atPath: marker.path),
               "switched on again, it starts now and at the next launch")
        for host in [host, next.host, last.host] { host.deactivate(id) }
    }

    // MARK: How often the list is fetched
    do {
        let site = Site(), root = newRoot()
        site.takeDown([["id": prefix + "x", "reason": "x"]])
        let file = TakedownFile(root: root, download: site.download)
        let cache = root.appendingPathComponent("takedowns.json").path
        func yesterday() { try? fm.setAttributes([.modificationDate: Date.now.addingTimeInterval(-25 * 3600)], ofItemAtPath: cache) }
        var lists = [await file.checkIfDue()]
        expect(lists[0] == nil && site.requests(takedownPath) == 0, "no catalog module, no request")
        try! fm.createDirectory(at: root.appendingPathComponent("x.arohaplugin"), withIntermediateDirectories: true)
        lists = [await file.checkIfDue(), await file.checkIfDue()]
        expect(lists[0]?.count == 1 && lists[1] == nil && site.requests(takedownPath) == 1, "one request a day")
        yesterday()
        site[takedownPath] = offline
        lists = [await file.checkIfDue(), await file.checkIfDue()]
        expect(site.requests(takedownPath) == 3 && file.wait == 0 && file.cached()?.count == 1, "being offline does not count as a check")
        site[takedownPath] = garbage
        lists = [await file.checkIfDue(), await file.checkIfDue()]
        expect(site.requests(takedownPath) == 4 && file.wait > 0 && file.cached()?.count == 1, "any answer counts")
        yesterday()
        site.takeDown([])
        lists = [await file.checkIfDue()]
        expect(lists[0]?.isEmpty == true && site.requests(takedownPath) == 5, "a day later it asks again")
    }
    return out
}
