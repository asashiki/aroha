import Foundation
import ImageIO
import SwiftUI
import os
import ArohaCore
import ArohaDesign
@testable import ArohaPluginSDK

// The two real page modules, installed from a made-up directory and driven the way a window would drive them.

private let scheduleURL = "https://aroha.win/data/schedule.json"
private let followedToday = "在追今天", followedChinese = "国产在追"

/// aroha.win as the directory sees it.
private final class Directory: Sendable {
    private let files = OSAllocatedUnfairLock(initialState: [String: Data]())

    func publish(_ names: [String], version: String? = nil) throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var entries: [[String: Any]] = [], scripts: [String: Data] = [:]
        for name in names {
            let folder = repo.appendingPathComponent("modules/\(name).arohaplugin")
            var manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("manifest.json"))) as! [String: Any]
            if let version { manifest["version"] = version }
            let script = try Data(contentsOf: folder.appendingPathComponent("main.js"))
            entries.append(["manifest": manifest, "path": "modules/\(name).arohaplugin", "sha256": CatalogFiles.hash(script)])
            scripts["modules/\(name).arohaplugin/main.js"] = script
        }
        let feed = try JSONSerialization.data(withJSONObject: ["schema": 1, "plugins": entries])
        files.withLock { [scripts] in
            $0.merge(scripts) { $1 }
            $0["modules/catalog-v2.json"] = feed
        }
    }

    @Sendable func download(_ url: URL, _ limit: Int) async throws -> Data {
        let path = String(url.absoluteString.dropFirst("https://aroha.win/".count))
        guard let data = files.withLock({ $0[path] }) else { throw CatalogError.missing }
        return data
    }
}

private func day(_ offset: Int, hour: Int = 0) -> Date {
    let calendar = Calendar(identifier: .gregorian)
    let date = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: .now))!
    return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: date)!
}

private func schedule() throws -> Data {
    func show(_ id: Int, _ title: String, _ offset: Int, region: String = "ja", watchers: Int = 10, dateOnly: Bool = false) -> [String: Any] {
        let date = day(offset, hour: 12)
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        let airing: [String: Any] = dateOnly ? ["date": String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!), "episode": 3]
            : ["at": ISO8601DateFormatter().string(from: date), "episode": 3]
        return ["id": id, "title": title, "image": "https://lain.bgm.tv/\(id).png", "region": region, "watchers": watchers, "eps": 12, "airings": [airing]]
    }
    var shows = (1...20).map { show($0, "热门\($0)", 0, watchers: 1000 - $0) }
    shows += [show(501, followedToday, 0), show(502, followedChinese, 2, region: "zh"), show(503, "国产路人", 0, region: "zh"),
              show(601, "前天的番", -2), show(602, "昨天的番", -1), show(603, "明天的番", 1), show(604, "时间未定番", 3, dateOnly: true)]
    return try JSONSerialization.data(withJSONObject: ["schema": 1, "shows": shows])
}

@MainActor private func parts(_ page: ScriptPage) -> [PagePart] {
    func all(_ list: [PagePart]) -> [PagePart] { list.flatMap { [$0] + all($0.children ?? []) } }
    return all(page.content?.parts ?? [])
}

/// Does something and waits for the next accepted page.
@MainActor private func redrawn(_ page: ScriptPage, _ action: () -> Void) async {
    let before = page.content?.revision ?? -1
    action()
    await settle(3) { page.content.map { $0.revision != before } == true }
}

@MainActor private func click(_ page: ScriptPage, _ index: Int?, _ value: String? = nil) {
    guard let index, let revision = page.content?.revision else { return }
    page.send(revision, index, value)
}

/// One watched stretch, and what the statistics should make of it.
private struct Watched {
    var title: String
    var episode: Int?
    var offset: Int
    var hour: Int
    var minutes: Double
    var media: ViewingMedia
    var completed = true
}

private func history() -> [Watched] {
    func episode(_ server: String, _ show: String, _ tmdb: String, _ number: Int) -> ViewingMedia {
        ViewingMedia(id: "\(server)-\(show)-\(number)", title: "第 \(number) 集", kind: "episode", seriesID: "\(server)-\(show)", seriesTitle: show,
                     season: 1, episode: number, serverID: server, itemID: "\(show)\(number)", seriesItemID: show, seriesProviderIDs: ["tmdb": tmdb])
    }
    let film = ViewingMedia(id: "a-film", title: "长夜车站", kind: "movie", serverID: "a", itemID: "film", providerIDs: ["tmdb": "222"])
    // Names of downloads run longer than a line on a share card may be.
    let name = "周末录像" + String(repeating: " 很长的文件名", count: 20)
    let file = ViewingMedia.external(URL(fileURLWithPath: "/tmp/aroha-pages/\(name).mkv"))
    let show = "星之旅人"
    return [
        Watched(title: show, episode: 1, offset: 0, hour: 10, minutes: 24, media: episode("a", show, "111", 1)),
        Watched(title: show, episode: 1, offset: 0, hour: 11, minutes: 24, media: episode("a", show, "111", 1)),
        Watched(title: show, episode: 2, offset: -1, hour: 20, minutes: 23, media: episode("b", show, "111", 2)),
        Watched(title: "长夜车站", offset: -3, hour: 21, minutes: 100, media: film),
        Watched(title: name, offset: -40, hour: 15, minutes: 31, media: file, completed: false),
        Watched(title: "旧日物语", episode: 5, offset: -400, hour: 10, minutes: 50, media: episode("a", "旧日物语", "333", 5)),
    ]
}

private struct Expected {
    var minutes = 0.0, days = 0, episodes = 0
    var works: [(title: String, minutes: Double)] = []
}

private func expected(_ records: [Watched], unit: String, back: Int) -> Expected {
    var calendar = Calendar(identifier: .gregorian)
    calendar.firstWeekday = 2
    let today = day(0)
    var from = day(-100_000), to = today
    if unit != "all" {
        let component: Calendar.Component = unit == "week" ? .weekOfYear : unit == "month" ? .month : .year
        let now = calendar.date(byAdding: component, value: -back, to: today)!
        let range = calendar.dateInterval(of: component, for: now)!
        from = range.start
        to = range.end.addingTimeInterval(-1)
    }
    let inside = records.filter { day($0.offset) >= from && day($0.offset) <= to }
    var out = Expected()
    out.minutes = inside.reduce(0) { $0 + $1.minutes }
    out.days = Set(inside.map(\.offset)).count
    out.episodes = Set(inside.filter { $0.completed && $0.episode != nil }.map { "\($0.title) \($0.episode!)" }).count
    out.works = Dictionary(grouping: inside, by: \.title).map { ($0.key, $0.value.reduce(0) { $0 + $1.minutes }) }
        .sorted { $0.minutes > $1.minutes }
    return out
}

@MainActor func pageModulesCheck() async throws -> [String] {
    var out: [String] = []
    func expect(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        out.append((ok ? "ok   " : "FAIL ") + "pages: " + name + (ok ? "" : ": \(detail())"))
    }
    func note(_ text: String) { out.append("     " + text) }

    StubSite.reset()
    let rig = PageRig(), host = rig.host, directory = Directory()
    let root = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("page-modules/Catalog", isDirectory: true)
    try FileManager.default.createDirectory(at: root.deletingLastPathComponent(), withIntermediateDirectories: true)
    let catalog = PluginCatalog(host: host, root: root, app: AppInfo(platform: "macos", version: "2.1.0"), download: directory.download)
    var asked = 0
    PluginContext(pluginId: "check.watchlist", host: host).add(Watchlist(id: "check", works: {
        asked += 1
        return [FollowedWork(subject: 501, title: followedToday), FollowedWork(subject: 502, title: followedChinese)]
    }, episodes: { _ in nil }, locate: { _ in nil }))
    let ids = ["aroha.schedule", "aroha.stats"]
    defer {
        ids.forEach(host.deactivate)
        StubSite.reset()
        for key in UserDefaults.standard.dictionaryRepresentation().keys where ids.contains(where: { key.hasPrefix("plugin.\($0).") }) {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    func page(_ id: String) -> ScriptPage? { host.instance(ScriptPlugin.self, id: id)?.pages.first }

    // MARK: Install
    try directory.publish(["schedule", "stats"])
    await catalog.refresh()
    for (id, pageId, title, symbol) in [("aroha.schedule", "week", "时间表", "calendar"), ("aroha.stats", "stats", "观看统计", "chart.bar")] {
        guard let entry = catalog.plugins.first(where: { $0.id == id }) else {
            expect("\(id) is listed", false, catalog.error ?? "not in the feed")
            return out
        }
        expect("\(id) installs without consent", catalog.consent(for: entry) == nil)
        try await catalog.install(entry)
        let sidebar = host.sidebarPages.filter { $0.pluginId == id }
        expect("\(id) adds its sidebar page", sidebar.map(\.id) == ["\(id).\(pageId)"] && sidebar.first?.title == title && sidebar.first?.symbol == symbol
                && page(id)?.id == pageId, "\(sidebar.map { "\($0.id) \($0.title) \($0.symbol)" }) \(host.instance(ScriptPlugin.self, id: id)?.lastError ?? "")")
    }

    // MARK: Schedule
    guard let week = page("aroha.schedule") else { return out }
    let problem = { week.error ?? host.instance(ScriptPlugin.self, id: "aroha.schedule")?.lastError ?? "no error" }
    func labels() -> [String] { parts(week).compactMap { $0.onTap != nil ? $0.label : nil } }
    func cards() -> [String] { parts(week).compactMap { $0.width == 138 && $0.onTap != nil ? $0.label : nil } }
    func strip() -> [PagePart.Day] { parts(week).first { $0.type == "week" }?.days ?? [] }
    func button(_ prefix: String) -> PagePart? { parts(week).first { $0.type == "button" && $0.title?.hasPrefix(prefix) == true } }
    func picker() -> PagePart? { parts(week).first { $0.type == "picker" } }

    StubSite.answer(scheduleURL, status: 500, Data())
    week.appear(width: 1180)
    await settle(3) { week.error != nil }
    expect("a failed first download shows the error", week.error == "时间表暂时打不开，请稍后再试" && week.content == nil, problem())
    StubSite.answer(scheduleURL, try schedule())
    await redrawn(week) { week.reload() }
    expect("重试 recovers", week.content != nil && week.error == nil, problem())
    expect("the width is the content's, in steps of 20", week.width == 1100, "\(week.width)")
    note("schedule 1180 wide: page.width \(Int(week.width)), \(strip().count) days in the strip, dots \(strip().map { $0.dots ?? 0 }), cards \(cards()), \(labels().count) shows, button \(button("还有")?.title ?? "none")")
    expect("followed shows are the cards", cards() == [followedToday, followedChinese], "\(cards())")
    expect("and are counted in the strip", strip().map { $0.dots ?? 0 } == [0, 0, 1, 0, 1, 0, 0, 0, 0], "\(strip().map { $0.dots ?? 0 })")
    expect("the picker offers 全部 and 在追", picker()?.options?.map(\.label) == ["全部", "在追"] && picker()?.selected == "all")
    expect("an unfollowed Chinese show is left out", !labels().contains("国产路人"))
    expect("a crowded day is cut", labels().count(where: { $0.hasPrefix("热门") }) == 7 && button("还有")?.title == "还有 13 部", "\(labels()) \(button("还有")?.title ?? "")")
    let lists = parts(week).filter { $0.type == "row" && $0.gap == 24 }.map { $0.children?.count ?? 0 }
    expect("a short day keeps its empty columns, in line with the others", lists == [2, 3, 3], "\(lists)")

    await redrawn(week) { click(week, button("还有")?.onTap) }
    expect("还有 N 部 expands", labels().count(where: { $0.hasPrefix("热门") }) == 20 && button("收起") != nil, "\(labels())")

    await redrawn(week) { click(week, picker()?.onChange, "mine") }
    expect("在追 leaves only the followed shows", Set(labels()) == [followedToday, followedChinese] && picker()?.selected == "mine", "\(labels())")
    await redrawn(week) { click(week, picker()?.onChange, "all") }
    expect("全部 brings the others back", labels().contains("明天的番"), "\(labels())")

    await redrawn(week) { click(week, strip().count == 9 ? strip()[4].onTap : nil) }
    await settle { week.scroll != nil }
    expect("a day in the strip scrolls after the redraw", week.scroll?.target == "d2" && parts(week).contains { $0.id == "d2" },
           "\(week.scroll?.target ?? "nil")")

    let card = parts(week).first { $0.label == followedToday && $0.onTap != nil }
    click(week, card?.onTap)
    await settle(5) { !rig.opened.isEmpty }
    try await Task.sleep(for: .milliseconds(300))
    expect("a card opens bgm.tv once", rig.opened.map(\.absoluteString) == ["https://bgm.tv/subject/501"], "\(rig.opened) \(problem())")

    // The module keeps a download for an hour.
    func reopen() {
        week.disappear()
        week.appear(width: 1180)
    }
    var downloads = StubSite.requests(scheduleURL)
    await redrawn(week) { reopen() }
    expect("coming back soon downloads nothing", StubSite.requests(scheduleURL) == downloads, "\(StubSite.requests(scheduleURL) - downloads)")
    host.instance(ScriptPlugin.self, id: "aroha.schedule")?.jsContext?.evaluateScript("loaded.at = 0")
    StubSite.answer(scheduleURL, status: 500, Data())
    await redrawn(week) { reopen() }
    expect("coming back later keeps the page while the site is down", StubSite.requests(scheduleURL) == downloads + 1 && labels().contains("明天的番")
            && week.error == nil, "\(StubSite.requests(scheduleURL) - downloads) \(problem())")

    downloads = StubSite.requests(scheduleURL)
    let calls = asked
    week.reload()
    await settle(3) { week.error != nil }
    expect("⌘R always downloads and says when that fails", StubSite.requests(scheduleURL) == downloads + 1 && asked == calls + 1
            && labels().contains("明天的番") && week.error == "时间表暂时打不开，请稍后再试", "\(StubSite.requests(scheduleURL) - downloads) \(asked - calls) \(problem())")
    StubSite.answer(scheduleURL, try schedule())
    await redrawn(week) { week.reload() }
    expect("and the error goes once it works", StubSite.requests(scheduleURL) == downloads + 2 && week.error == nil, problem())

    await redrawn(week) { week.resize(500) }
    await settle { strip().count == 7 }
    expect("a narrow window gives the narrow layout", week.width == 420 && strip().count == 7, "\(week.width), \(strip().count) days")
    expect("which lists today whole", strip().map { $0.selected == true } == [false, false, true, false, false, false, false]
            && labels().count(where: { $0.hasPrefix("热门") }) == 20 && labels().contains(followedToday) && button("还有") == nil, "\(labels())")
    await redrawn(week) { click(week, strip().count == 7 ? strip()[3].onTap : nil) }
    expect("a day in it shows that day alone", labels() == ["明天的番"] && strip().firstIndex { $0.selected == true } == 3, "\(labels())")
    await redrawn(week) { click(week, picker()?.onChange, "mine") }
    expect("在追 may leave a day empty", labels().isEmpty && parts(week).contains { $0.title == "这天没有在追的动画播出" }, "\(labels())")
    await redrawn(week) { click(week, picker()?.onChange, "all") }
    note("schedule 500 wide: page.width \(Int(week.width)), \(strip().count) days in the strip")

    // MARK: Dragging
    await redrawn(week) { week.resize(1500) }
    let start = week.content?.revision ?? 0, began = ContinuousClock.now
    for i in 0..<200 {
        week.resize(1400 - 900 * CGFloat(i) / 199)
        try await Task.sleep(for: .milliseconds(5))
    }
    let dragged = ContinuousClock.now - began
    await settle { week.width == 420 && strip().count == 7 }
    try await Task.sleep(for: .milliseconds(200))
    let redraws = (week.content?.revision ?? 0) - start
    note("200 resizes in \(dragged): \(redraws) redraws")
    expect("dragging redraws seldom", redraws >= 1 && redraws <= Int(dragged / .milliseconds(50)) + 2, "\(redraws) in \(dragged)")
    expect("and ends at the last width", week.width == 420 && strip().count == 7, "\(week.width), \(strip().count) days")

    let slow = PageRig()
    let slowPlugin = try slow.start("""
        globalThis.draws = 0;
        aroha.pages.add({ id: "slow", title: "慢" }, (page) => page.show(() => {
          draws++;
          const t = Date.now();
          while (Date.now() - t < 100) {}
          return { type: "text", text: String(page.width) };
        }));
        """, id: "arohacheck.slowdraw")
    defer { slowPlugin.deactivate() }
    func draws() -> Int { Int(slowPlugin.jsContext?.evaluateScript("draws").toInt32() ?? 0) }
    if let heavy = slowPlugin.pages.first {
        heavy.appear(width: 1400)
        await settle { draws() > 0 }
        let before = draws(), began = ContinuousClock.now
        for i in 0..<200 {
            heavy.resize(1400 - 900 * CGFloat(i) / 199)
            try await Task.sleep(for: .milliseconds(5))
        }
        let elapsed = ContinuousClock.now - began, during = draws() - before
        await settle { parts(heavy).first?.text == "420" }
        note("200 resizes with a 100 ms draw: \(during) draws in \(elapsed)")
        expect("a slow draw leaves the main thread free", during >= 1 && .milliseconds(100) * during <= elapsed * 0.6, "\(during) draws in \(elapsed)")
        expect("and still shows the last width", parts(heavy).first?.text == "420", parts(heavy).first?.text ?? heavy.error ?? "nil")
    } else {
        expect("slow page", false, slowPlugin.lastError ?? "no page")
    }

    // MARK: Statistics
    guard var stats = page("aroha.stats") else { return out }
    func buttonNamed(_ label: String) -> PagePart? { parts(stats).first { $0.type == "button" && $0.label == label } }
    func unitPicker() -> PagePart? { parts(stats).first { $0.type == "picker" } }
    func texts() -> [String] { parts(stats).compactMap(\.text) }
    func emptyTitle() -> String? { parts(stats).first { $0.type == "empty" }?.title }
    func ranked() -> [(key: String, title: String)] {
        parts(stats).compactMap { row in
            guard row.type == "row", let children = row.children, children.first?.type == "poster", case .work(let key) = children.first?.image,
                  let title = children.last?.children?.first?.children?.first?.text else { return nil }
            return (key, title)
        }
    }
    func columns() -> String? { parts(stats).first { $0.gap == 72 || $0.gap == 36 }?.type }

    await redrawn(stats) { stats.appear(width: 1180) }
    expect("an empty history says so", emptyTitle() == "还没有观看记录" && buttonNamed("分享")?.disabled == true && buttonNamed("往前")?.disabled == true,
           "\(emptyTitle() ?? "nil") \(stats.error ?? "")")

    let records = history()
    for record in records {
        let start = day(record.offset, hour: record.hour), seconds = record.minutes * 60
        try await ViewingHistory.shared.save(ViewingSegment(sessionID: UUID(), media: record.media, start: start, end: start + seconds,
                                                            wallSeconds: seconds, contentSeconds: seconds, startPosition: 0, endPosition: seconds,
                                                            speed: 1, completed: record.completed))
    }
    await redrawn(stats) { stats.reload() }

    /// The page against the records, for the unit and the step back it shows.
    func compare(_ unit: String, back: Int = 0) {
        let want = expected(records, unit: unit, back: back), name = back == 0 ? unit : "\(unit) -\(back)"
        let minutes = parts(stats).first { $0.type == "duration" }?.minutes ?? 0
        let titles = ranked().map(\.title)
        let bars = parts(stats).first { $0.type == "bars" }?.values?.compactMap { $0 }.reduce(0, +) ?? 0
        note("stats \(name): \(Int(minutes.rounded())) min, \(texts().first { $0.contains("天里看了") } ?? emptyTitle() ?? "-"), \(titles)")
        expect("\(name): unit and step back", unitPicker()?.selected == unit && (unit == "all" || buttonNamed("往后")?.disabled == (back == 0)),
               "\(unitPicker()?.selected ?? "nil") \(stats.error ?? "")")
        if want.minutes == 0 {
            expect("\(name): empty", emptyTitle() == "这段时间没有观看记录", emptyTitle() ?? "not empty, \(minutes) min")
            return
        }
        let summary = "\(want.days) 天里看了 \(want.works.count) 部作品" + (want.episodes > 0 ? "，共 \(want.episodes) 集" : "")
        expect("\(name): minutes", abs(minutes - want.minutes) < 0.01 && abs(bars - want.minutes) < 0.01, "\(minutes), bars \(bars), want \(want.minutes)")
        expect("\(name): days, works and episodes", texts().contains(summary), "want \(summary)")
        expect("\(name): works by time", titles == want.works.map(\.title), "\(titles), want \(want.works.map(\.title))")
    }

    compare("month")
    expect("an earlier record lets the view go back", buttonNamed("往前")?.disabled == false)
    expect("a wide window puts the lists side by side", columns() == "row", columns() ?? "nil")
    for unit in ["week", "year", "all"] {
        await redrawn(stats) { click(stats, unitPicker()?.onChange, unit) }
        compare(unit)
    }

    expect("all has no way back", buttonNamed("往前") == nil && buttonNamed("往后") == nil)

    // Sharing, while everything is in view.
    let all = expected(records, unit: "all", back: 0), lead = ranked().first
    click(stats, buttonNamed("分享")?.onTap)
    await settle { stats.shared != nil }
    if let card = stats.shared {
        let facts = (card.facts ?? []).map { "\($0.value) \($0.label)" }
        note("share card: \(card.title), \(Int(card.minutes.rounded())) min, lead \(card.lead?.title ?? "-") \(Int(card.lead?.minutes ?? 0)) min, \(facts)")
        expect("share card: title and time", texts().contains(card.title) && abs(card.minutes - all.minutes) < 0.01, "\(card.title) \(card.minutes)")
        expect("share card: the most watched work", card.lead?.title == all.works[0].title && abs((card.lead?.minutes ?? 0) - all.works[0].minutes) < 0.01
                && card.image == lead.map { .work($0.key) }, "\(card.lead?.title ?? "nil")")
        expect("share card: numbers", facts.prefix(3) == ["\(all.works.count) 部作品", "\(all.episodes) 集", "\(all.days) 天"] && facts.last?.hasSuffix("最常看") == true, "\(facts)")
        expect("share card: the other works and the chart", (card.items ?? []).map(\.title) == all.works.dropFirst().map { String($0.title.prefix(100)) }
                && abs((card.bars?.values.compactMap { $0 }.reduce(0, +) ?? 0) - all.minutes) < 0.01, "\((card.items ?? []).map(\.title))")
        let bright = HDRArtwork()
        let untouched = ImageRenderer(content: ShareCardView(card, pictures: Dictionary(card.images.map { ($0, bright.poster) }, uniquingKeysWith: { a, _ in a }), icon: nil))
        note("share card with HDR posters left as they are: \(untouched.cgImage?.bitsPerComponent ?? 0) bits")
        let png = await SharePicture.make(card, bright)?.png
        let info = png.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
            .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
        let (width, height) = (info[kCGImagePropertyPixelWidth] as? Int ?? 0, info[kCGImagePropertyPixelHeight] as? Int ?? 0)
        let (depth, profile) = (info[kCGImagePropertyDepth] as? Int ?? 0, info[kCGImagePropertyProfileName] as? String ?? "no profile")
        expect("the shared picture is 1080 × 1620 in plain sRGB, whatever its posters are",
               width == 1080 && height == 1620 && depth == 8 && profile.contains("sRGB"), "\(width) × \(height), \(depth) bits, \(profile)")
        stats.shared = nil
    } else {
        expect("the share button hands over a card", false, stats.error ?? host.instance(ScriptPlugin.self, id: "aroha.stats")?.lastError ?? "no card")
    }

    for unit in ["week", "month", "year"] {
        await redrawn(stats) { click(stats, unitPicker()?.onChange, unit) }
        await redrawn(stats) { click(stats, buttonNamed("往前")?.onTap) }
        compare(unit, back: 1)
        await redrawn(stats) { click(stats, buttonNamed("往后")?.onTap) }
        compare(unit)
    }

    await redrawn(stats) { stats.resize(500) }
    await settle { columns() == "column" }
    expect("a narrow window stacks the lists", stats.width == 420 && columns() == "column", "\(stats.width) \(columns() ?? "nil")")
    let revision = stats.content?.revision
    await redrawn(stats) { stats.reload() }
    expect("reload draws the statistics again", stats.content != nil && stats.content?.revision != revision)

    // MARK: Record changes
    let before = [week.content?.revision ?? 0, stats.content?.revision ?? 0], calledBefore = asked
    for _ in 0..<5 {
        week.recordsChanged()
        stats.recordsChanged()
    }
    try await Task.sleep(for: .milliseconds(2600))
    expect("several record changes reload once", [week.content?.revision ?? 0, stats.content?.revision ?? 0] == before.map { $0 + 1 } && asked == calledBefore + 1,
           "\(before) → \([week.content?.revision ?? 0, stats.content?.revision ?? 0]), \(asked - calledBefore) calls")

    // The new instances download again.
    StubSite.answer(scheduleURL, try schedule())

    // MARK: Off, on, update
    for id in ids {
        guard let old = page(id) else { continue }
        host.setEnabled(id, false)
        await settle { !host.isActive(id) }
        expect("\(id) off: page and content are gone", !host.sidebarPages.contains { $0.pluginId == id } && old.content == nil && !old.isOpen)
        host.setEnabled(id, true)
        await settle { host.isActive(id) }
        expect("\(id) on again: the page is back", host.sidebarPages.contains { $0.pluginId == id } && page(id) != nil && page(id) !== old)
    }
    guard let weekOn = page("aroha.schedule"), let statsOn = page("aroha.stats") else { return out }
    stats = statsOn
    await redrawn(weekOn) { weekOn.appear(width: 1180) }
    await redrawn(stats) { stats.appear(width: 1180) }
    expect("both show content after being switched on", weekOn.content != nil && stats.content != nil, "\(weekOn.error ?? "") \(stats.error ?? "")")

    try directory.publish(["schedule", "stats"], version: "99.0")
    await catalog.refresh()
    let onScreen = ids.map(page)
    await catalog.updateInstalled()
    expect("a page on screen is not replaced", zip(ids.map(page), onScreen).allSatisfy { $0 === $1 })
    for entry in catalog.plugins {
        guard let old = page(entry.id) else { continue }
        let sidebar = host.sidebarPages.map(\.id)
        let status = catalog.status(entry)
        try await catalog.install(entry)
        expect("\(entry.id) updates while running", status == .update && page(entry.id) != nil && page(entry.id) !== old && old.content == nil
                && host.sidebarPages.map(\.id) == sidebar, "\(status) \(host.sidebarPages.map(\.id))")
        if let new = page(entry.id) {
            await redrawn(new) { new.appear(width: 1180) }
            expect("\(entry.id) shows content after the update", new.content != nil, new.error ?? "nil")
        }
    }
    return out
}

/// Every poster in HDR.
@MainActor private final class HDRArtwork: PageArtwork {
    let poster: NSImage

    init() {
        let width = 90, height = 135
        let picture = CGImage(width: width, height: height, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: width * 8,
                              space: CGColorSpace(name: CGColorSpace.itur_2100_PQ)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                              provider: CGDataProvider(data: Data(repeating: 0x90, count: width * height * 8) as CFData)!,
                              decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        poster = NSImage(cgImage: picture, size: .zero)
    }

    func cached(_ image: PageImage, width: CGFloat) -> NSImage? { poster }
    func load(_ image: PageImage, width: CGFloat) async -> NSImage? { poster }
}
