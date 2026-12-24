import Foundation
import os
import ArohaCore
@testable import ArohaPluginSDK

// The data a page may read and what has to be agreed to first. Records and links go to the shared stores of the
// isolated home, which other checks write too: every id, subject and title here is its own.

private let marker = "rules-"

/// An episode as the viewing history keeps it. `server: nil`: a file.
private func episode(_ series: String, _ number: Int, title: String, server: String? = "rules-one") -> ViewingMedia {
    ViewingMedia(id: "\(marker)\(server ?? "file")-\(series)-\(number)", title: "第 \(number) 话", kind: "episode",
                 seriesID: marker + series, seriesTitle: title, season: 1, episode: number, serverID: server,
                 itemID: server.map { _ in "\(marker)\(series)-\(number)" }, seriesItemID: server.map { _ in marker + series })
}

private func film(_ id: String, title: String, server: String? = "rules-one") -> ViewingMedia {
    ViewingMedia(id: marker + id, title: title, kind: "movie", serverID: server, itemID: server.map { _ in marker + id })
}

private func span(_ media: ViewingMedia, _ end: Date, _ seconds: Double, completed: Bool = false) -> ViewingSegment {
    ViewingSegment(sessionID: UUID(), media: media, start: end.addingTimeInterval(-seconds), end: end, wallSeconds: seconds,
                   contentSeconds: seconds, startPosition: 0, endPosition: seconds, speed: 1, completed: completed)
}

private func local(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private struct Answer {
    var value: Any?
    var error: String?
    var object: [String: Any] { value as? [String: Any] ?? [:] }
}

/// Calls a reader inside the plugin and waits for its Promise.
@MainActor private func ask(_ plugin: ScriptPlugin, _ call: String) async -> Answer {
    plugin.jsContext?.evaluateScript("""
        globalThis.rulesOut = null;
        \(call).then(v => { rulesOut = JSON.stringify({ value: v }) },
                     e => { rulesOut = JSON.stringify({ error: e instanceof Error ? e.message : 'not an Error: ' + e }) });
        """)
    var out = "null"
    await settle(5) {
        out = plugin.jsContext?.evaluateScript("rulesOut")?.toString() ?? "null"
        return out != "null"
    }
    guard let object = (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [String: Any] else {
        return Answer(error: "no answer: \(plugin.lastError ?? out)")
    }
    return Answer(value: object["value"], error: object["error"] as? String)
}

private func summaryCall(_ from: String? = nil, _ to: String? = nil) -> String {
    let range = [from.map { "from: '\($0)'" }, to.map { "to: '\($0)'" }].compactMap { $0 }.joined(separator: ", ")
    return "aroha.history.summary({ \(range) })"
}

private func number(_ value: Any?) -> Double { (value as? NSNumber)?.doubleValue ?? -1 }
private func near(_ value: Any?, _ want: Double) -> Bool { abs(number(value) - want) < 0.001 }

@MainActor func pageRulesCheck() async throws -> [String] {
    var out: [String] = []
    func expect(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        out.append(ok ? "ok   rules: \(name)" : "FAIL rules: \(name): \(detail())")
    }
    let history = ViewingHistory.shared, works = WorkStore.shared

    // MARK: following

    let now = Date()
    func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86400) }
    var records: [ViewingSegment] = []
    /// A watched episode of a season linked to `subject`. With `offset` the season is a later part of a longer numbering:
    /// episode `offset + 1` of the season is episode 1 of the subject.
    func watch(_ series: String, _ number: Int, subject: Int?, days: Double = 1, server: String = "rules-one", finish: Bool = false,
               offset: Int = 0) {
        let title = "规则 \(series)"
        records.append(span(episode(series, number, title: title, server: server), ago(days), 600, completed: finish))
        if let subject {
            works.link(WorkPlace(server: server, series: marker + series, season: 1), subject: subject, origin: .manual,
                       title: title, seriesTitle: title, episodes: offset == 0 ? nil : (offset + 1)...(offset + 12), offset: offset)
        }
        guard finish else { return }
        var item = MediaItem(ref: ItemRef(serverId: server, itemId: "\(marker)\(series)-\(number)"), kind: .episode, title: title)
        item.seriesId = marker + series
        item.seriesTitle = title
        item.parentIndex = 1
        item.index = number
        works.setWatched([item], true, at: ago(days))
    }

    watch("shared", 3, subject: 9_100_001)
    watch("twice-a", 2, subject: 9_100_010, days: 3)
    watch("twice-b", 4, subject: 9_100_010, days: 2, server: "rules-two")
    watch("cour-done", 24, subject: 9_100_024, finish: true, offset: 12)
    watch("cour-middle", 12, subject: 9_100_025, finish: true, offset: 6)
    watch("done", 12, subject: 9_100_020, finish: true)
    watch("unknown", 12, subject: 9_100_021, finish: true)
    watch("middle", 5, subject: 9_100_022, finish: true)
    watch("unfinished-last", 12, subject: 9_100_023)
    watch("recent", 1, subject: 9_100_030, days: 59)
    watch("stale", 1, subject: 9_100_031, days: 61)
    watch("nosubject", 1, subject: nil)
    records.append(span(film("film", title: "规则剧场版"), ago(1), 600))
    works.link(WorkPlace(server: "rules-one", series: marker + "film", season: nil), subject: 9_100_040, origin: .manual, title: "规则剧场版")
    try await history.save(records)

    let rig = PageRig()
    let reader = try rig.start("", id: "rules.reader", ["access": ["library", "history"]])
    defer { reader.deactivate() }
    let tracker = PluginContext(pluginId: "rules.tracker", host: rig.host)
    let listed = [FollowedWork(subject: 9_100_002, title: "清单乙"), FollowedWork(subject: 9_100_001, title: "清单甲")]
    let counts = [9_100_010: 12, 9_100_020: 12, 9_100_022: 12, 9_100_023: 12, 9_100_024: 12, 9_100_025: 12, 9_100_030: 12, 9_100_031: 12]
    tracker.add(Watchlist(id: "rules", works: { listed }, episodes: { counts[$0] }, locate: { _ in nil }))

    let following = await ask(reader, "aroha.library.following()")
    let shows = (following.value as? [[String: Any]] ?? []).map { (subject: Int(number($0["subject"])), title: $0["title"] as? String ?? "") }
    let mine = shows.filter { (9_100_000..<9_200_000).contains($0.subject) }
    let subjects = mine.map(\.subject)
    func has(_ subject: Int) -> Bool { subjects.contains(subject) }
    let got = following.error ?? "\(mine)"
    expect("following starts with the watchlist in its order", Array(shows.prefix(2).map(\.subject)) == [9_100_002, 9_100_001]
           && shows.prefix(2).map(\.title) == ["清单乙", "清单甲"], got)
    expect("following has one entry per subject", Set(subjects).count == subjects.count && has(9_100_001) && has(9_100_010), got)
    expect("a history entry carries a title", mine.first { $0.subject == 9_100_010 }?.title.hasPrefix("规则 twice") == true, got)
    expect("a watched last episode finishes a show", following.error == nil && !has(9_100_020), got)
    expect("an unknown number of episodes keeps a show", has(9_100_021), got)
    expect("a watched middle episode keeps a show", has(9_100_022), got)
    expect("a last episode that is not finished keeps a show", has(9_100_023), got)
    expect("sixty days end it", has(9_100_030) && !has(9_100_031), got)
    expect("films and records without a subject are left out", following.error == nil && !has(9_100_040)
           && !shows.contains { $0.title.contains("nosubject") || $0.title.contains("剧场版") }, got)
    expect("a later part counts in the season's own numbers", following.error == nil && !has(9_100_024) && has(9_100_025), got)
    expect("nothing else comes along", Set(subjects) == [9_100_001, 9_100_002, 9_100_010, 9_100_021, 9_100_022, 9_100_023, 9_100_025, 9_100_030], got)
    tracker.tearDown()

    // MARK: summary

    let show = { (n: Int) in episode("summary-a", n, title: "规则甲番") }
    let movie = film("summary-film", title: "规则长片")
    try await history.save([
        span(film("ancient", title: "规则远古", server: nil), local(2001, 3, 4), 60),
        span(film("eve", title: "规则前夜", server: nil), local(2011, 5, 9, 23, 0), 100),
        span(show(1), local(2011, 5, 10, 12, 30), 90, completed: true),
        span(show(1), local(2011, 5, 10, 13, 30), 60, completed: true),
        span(movie, local(2011, 5, 11, 0, 10), 1200, completed: true),
        span(show(2), local(2011, 5, 11, 20, 30), 600),
        span(episode("summary-b", 7, title: "规则乙番"), local(2011, 5, 12, 23, 59), 60, completed: true),
        span(film("after", title: "规则次日", server: nil), local(2011, 5, 13, 0, 5), 300),
    ])

    func entries(_ answer: Answer) -> [[String: Any]] { answer.object["works"] as? [[String: Any]] ?? [] }
    func titles(_ answer: Answer) -> Set<String> { Set(entries(answer).compactMap { $0["title"] as? String }) }
    func describe(_ answer: Answer) -> String { answer.error ?? String(describing: answer.value ?? "nil").prefix(600).description }

    let three = await ask(reader, summaryCall("2011-05-10", "2011-05-12"))
    let total = three.object
    expect("both ends of a range are inclusive", titles(three) == ["规则长片", "规则甲番", "规则乙番"] && near(total["minutes"], 33.5), describe(three))
    let byDay = total["byDay"] as? [String: Any] ?? [:]
    expect("minutes are split at midnight and not rounded", byDay.count == 3 && near(byDay["2011-05-10"], 12.5)
           && near(byDay["2011-05-11"], 20) && near(byDay["2011-05-12"], 1) && near(total["days"], 3), describe(three))
    let hours = (total["byHour"] as? [Any] ?? []).map { number($0) }
    var wanted = Array(repeating: 0.0, count: 24)
    wanted[0] = 10; wanted[12] = 1.5; wanted[13] = 1; wanted[20] = 10; wanted[23] = 11
    expect("24 hours of minutes", hours.count == 24 && zip(hours, wanted).allSatisfy { abs($0 - $1) < 0.001 }, "\(hours)")
    let listedWorks = entries(three)
    expect("works by minutes, with distinct finished episodes", listedWorks.map { $0["title"] as? String } == ["规则长片", "规则甲番", "规则乙番"]
           && zip(listedWorks, [(20.0, 0.0), (12.5, 1), (1, 1)]).allSatisfy { near($0["minutes"], $1.0) && near($0["episodes"], $1.1) }
           && listedWorks.allSatisfy { ($0["work"] as? String)?.isEmpty == false } && near(total["episodes"], 2), describe(three))
    expect("first is the earliest record, outside the range too", total["first"] as? String == "2001-03-04", describe(three))

    let one = await ask(reader, summaryCall("2011-05-10", "2011-05-10"))
    expect("one day", near(one.object["minutes"], 12.5) && near(one.object["days"], 1) && near(one.object["episodes"], 1)
           && titles(one) == ["规则长片", "规则甲番"], describe(one))
    let since = await ask(reader, summaryCall("2011-05-12"))
    expect("only a start", titles(since).isSuperset(of: ["规则乙番", "规则次日"])
           && titles(since).isDisjoint(with: ["规则甲番", "规则长片", "规则前夜", "规则远古"]), describe(since))
    let until = await ask(reader, summaryCall(nil, "2011-05-10"))
    expect("only an end", titles(until).isSuperset(of: ["规则远古", "规则前夜", "规则甲番", "规则长片"])
           && titles(until).isDisjoint(with: ["规则乙番", "规则次日"]), describe(until))
    let everything = await ask(reader, summaryCall())
    expect("no range at all", everything.error == nil && number(everything.object["minutes"]) >= number(total["minutes"]) + 7, describe(everything))
    let empty = await ask(reader, summaryCall("2005-01-01", "2005-12-31"))
    expect("an empty range", near(empty.object["minutes"], 0) && near(empty.object["days"], 0) && near(empty.object["episodes"], 0)
           && entries(empty).isEmpty && (empty.object["byDay"] as? [String: Any])?.isEmpty == true
           && (empty.object["byHour"] as? [Any])?.count == 24 && empty.object["first"] as? String == "2001-03-04", describe(empty))

    for (from, to) in [("2011-5-1", nil), ("2011-02-30", nil), ("2011-13-01", nil), ("2011/05/10", nil), ("2011-05-10T00:00:00", nil),
                       (" 2011-05-10", nil), ("", nil), (nil, "tomorrow"), (nil, "2011-05-32"),
                       ("2011-05-11", "2011-05-10")] as [(String?, String?)] {
        let answer = await ask(reader, summaryCall(from, to))
        expect("summary rejects from '\(from ?? "-")' to '\(to ?? "-")'",
               answer.value == nil && answer.error?.isEmpty == false && answer.error?.hasPrefix("no") == false, describe(answer))
    }

    // 205 works in one month; the shortest five fall off the list but not off the total.
    try await history.save((1...205).map {
        span(film("many-\($0)", title: "规则多 \($0)", server: nil), local(2012, 3, 1 + $0 % 28, 12), Double($0 * 6))
    })
    let many = await ask(reader, summaryCall("2012-03-01", "2012-03-31"))
    let top = entries(many).map { number($0["minutes"]) }
    expect("at most 200 works, the longest ones", top.count == 200 && zip(top, top.dropFirst()).allSatisfy { $0 >= $1 }
           && titles(many).contains("规则多 205") && titles(many).contains("规则多 6") && !titles(many).contains("规则多 5"),
           "\(top.count) works \(many.error ?? "")")
    expect("the total counts every work", near(many.object["minutes"], Double((1...205).reduce(0, +)) / 10), "\(many.object["minutes"] ?? "nil")")

    // MARK: Access

    let readers = [("library", "aroha.library.following()"), ("history", summaryCall("2011-05-10", "2011-05-12"))]
    for (index, access) in [[], ["library"], ["history"]].enumerated() {
        let plugin = try rig.start("", id: "rules.access\(index)", access.isEmpty ? [:] : ["access": access])
        defer { plugin.deactivate() }
        for (value, call) in readers {
            let answer = await ask(plugin, call)
            let with = "with access \(access)"
            if access.contains(value) {
                expect("\(value) opens \(with)", answer.value != nil && answer.error == nil, describe(answer))
            } else {
                expect("\(value) is refused \(with), naming what is missing", answer.value == nil
                       && answer.error?.contains("access") == true && answer.error?.contains("\"\(value)\"") == true, describe(answer))
            }
        }
    }

    out += try await consentRules()
    return out
}

// MARK: - Consent

@MainActor private func consentRules() async throws -> [String] {
    var out: [String] = []
    func expect(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        out.append(ok ? "ok   rules: \(name)" : "FAIL rules: \(name): \(detail())")
    }

    // The format a manifest may use.
    func manifest(_ access: [String]?) -> PluginManifest {
        var m = PluginManifest(id: "a.b", name: "", summary: "", symbol: "", tint: "", config: [])
        m.access = access
        return m
    }
    let letters = "abcdefghijklmnopq".map { "a\($0)" }
    for access in [nil, [], ["library", "history"], ["contacts"], ["abcdefghijklmnop"], Array(letters.prefix(16))] as [[String]?] {
        expect("accepts access \(access?.joined(separator: ",") ?? "nil")", HostAccess.valid(manifest(access)))
    }
    for access in [["a"], ["abcdefghijklmnopq"], ["Library"], ["read-all"], ["a1"], [""], ["library", "library"], letters] {
        expect("refuses access \(access.joined(separator: ","))", !HostAccess.valid(manifest(access)))
    }
    expect("access labels", manifest(nil).accessLabels(["library", "history"]) == ["能看到你在追的作品", "能看到你的观看记录"],
           "\(manifest(nil).accessLabels(["library", "history"]))")

    let prefix = "arohacheck.rules."
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-rules-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.removeItem(at: base)
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("plugin." + prefix) {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    let files = OSAllocatedUnfairLock(initialState: [String: Data]())
    let host = PluginHost(startMarker: base.appendingPathComponent("starting"))
    let catalog = PluginCatalog(host: host, root: base.appendingPathComponent("Catalog", isDirectory: true),
                                app: AppInfo(platform: "macos", version: "9.0.0")) { url, _ in
        let path = String(url.absoluteString.dropFirst("https://aroha.win/".count))
        guard let data = files.withLock({ $0[path] }) else { throw CatalogError.missing }
        return data
    }
    var feeds: [Bool: [String: [String: Any]]] = [false: [:], true: [:]]
    /// Puts one version of a module into the official or the community feed and reads both again.
    func publish(_ name: String, _ version: String, access: [String]?, community: Bool) async -> CatalogPlugin? {
        let id = prefix + name
        var m: [String: Any] = ["id": id, "name": "检查 \(name)", "summary": "", "symbol": "star", "tint": "#112233",
                                "version": version, "kind": "script", "enabledByDefault": true, "config": [Any](),
                                "category": "工具", "hosts": ["api.example.com"]]
        m["access"] = access
        let script = Data("aroha.log('\(name) \(version)');".utf8)
        let commit = String(repeating: version.hasSuffix("0") ? "a" : version.hasSuffix("1") ? "b" : "c", count: 40)
        let path = community ? "modules/community/\(id)/\(commit)" : "modules/\(name)-\(version.replacingOccurrences(of: ".", with: "-")).arohaplugin"
        var entry: [String: Any] = ["manifest": m, "path": path, "sha256": CatalogFiles.hash(script)]
        if community {
            entry["source"] = ["repo": "mira/rules", "repoId": 7, "commit": commit, "stars": 1, "license": "MIT"]
        }
        feeds[community]![id] = entry
        for (isCommunity, file) in [(false, "modules/catalog-v2.json"), (true, "modules/community.json")] {
            let data = try! JSONSerialization.data(withJSONObject: ["schema": 1, "plugins": Array(feeds[isCommunity]!.values)])
            files.withLock { $0[file] = data }
        }
        files.withLock { $0[path + "/main.js"] = script }
        await catalog.refresh()
        return (community ? catalog.community : catalog.plugins).first { $0.id == id }
    }
    func refusal(_ plugin: CatalogPlugin, _ consent: InstallConsent?) async -> CatalogError? {
        do { try await catalog.install(plugin, consent: consent); return nil } catch { return error as? CatalogError }
    }
    defer { for entry in host.entries { host.setEnabled(entry.id, false) } }

    guard let first = await publish("unofficial", "1.0", access: ["library"], community: true) else {
        expect("the community module is listed", false, "\(catalog.communityError ?? "not there")")
        return out
    }
    let ask = catalog.consent(for: first)
    expect("an unofficial install asks with its sites and what it reads",
           ask?.isUpdate == false && ask?.hosts == ["api.example.com"] && ask?.access == ["library"], "\(String(describing: ask?.access))")
    let none = await refusal(first, nil)
    expect("no consent, no install", none == .consent && host.manifest(first.id) == nil, "\(String(describing: none))")
    let agreed = await refusal(first, ask)
    expect("with consent it installs", agreed == nil && host.manifest(first.id)?.access == ["library"], "\(String(describing: agreed))")

    if let next = await publish("unofficial", "1.1", access: ["library", "history"], community: true) {
        let added = catalog.consent(for: next)
        expect("an update asks with only what is new", added?.isUpdate == true && added?.access == ["history"] && added?.hosts == [],
               "\(String(describing: added?.access)) \(String(describing: added?.hosts))")
        let silent = await refusal(next, nil)
        expect("an update without consent throws", silent == .consent, "\(String(describing: silent))")
        let old = await refusal(next, ask)
        expect("consent from an older version throws", old == .consent && host.manifest(next.id)?.version == "1.0", "\(String(describing: old))")
        let done = await refusal(next, added)
        expect("the agreed update installs", done == nil && host.manifest(next.id)?.access == ["library", "history"], "\(String(describing: done))")
    } else {
        expect("the update is listed", false, "missing")
    }

    // Official modules never ask when new, but do when an update reads more.
    if let plain = await publish("official", "1.0", access: nil, community: false) {
        let done = await refusal(plain, nil)
        expect("an official install asks nothing", catalog.consent(for: plain) == nil && done == nil, "\(String(describing: done))")
        // What an app that did not know `access` left behind: the same version without it.
        if let same = await publish("official", "1.0", access: ["history"], community: false) {
            expect("the same version installed without access is an update", catalog.status(same) == .update, "\(catalog.status(same))")
            let more = catalog.consent(for: same)
            let silent = await refusal(same, nil)
            expect("an official update that reads more asks", more?.isUpdate == true && more?.access == ["history"] && silent == .consent,
                   "\(String(describing: more?.access)) \(String(describing: silent))")
            let updated = await refusal(same, more)
            expect("and then reads it", updated == nil && catalog.status(same) == .installed && host.manifest(same.id)?.access == ["history"],
                   "\(String(describing: updated))")
        }
    } else {
        expect("the official module is listed", false, "\(catalog.error ?? "not there")")
    }
    if let fresh = await publish("readsfirst", "1.0", access: ["library", "history"], community: false) {
        expect("a new official module with access asks nothing", catalog.consent(for: fresh) == nil)
    }

    if let odd = await publish("unknown", "1.0", access: ["library", "contacts"], community: true) {
        let thrown = await refusal(odd, catalog.consent(for: odd))
        expect("an unknown access value is unsupported", catalog.status(odd) == .unsupported
               && catalog.unsupportedReason(odd) == "需要更新 Aroha" && thrown != nil && host.manifest(odd.id) == nil,
               "\(catalog.status(odd)) \(catalog.unsupportedReason(odd) ?? "nil")")
    } else {
        expect("a module with an unknown access value is listed", false, "missing")
    }
    return out
}
