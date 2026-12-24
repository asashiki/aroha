import Foundation
@preconcurrency import JavaScriptCore
import ArohaDesign
@testable import ArohaCore
import ArohaPlayer
@testable import ArohaPluginSDK

private let first = 900001, continued = 900003, secondPart = 900006

private func requests() async throws -> [[String: Any]] { try await control("requests") as! [[String: Any]] }
private func asked(_ list: [[String: Any]], _ path: String) -> [[String: Any]] { list.filter { $0["path"] as? String == path } }

/// A part of a step. What goes wrong in it is recorded, and the next one still runs.
@MainActor func part(_ step: Int, _ app: App, _ body: () async throws -> Void) async {
    if let why = noRoom() {
        say("FAIL step \(step): stopped before it: \(why)")
        _ = await app.quit()
        exit(3)
    }
    do { try await body() } catch {
        say("FAIL step \(step): stopped: \(error)")
        if PlayerModel.shared.isActive { PlayerModel.shared.stop() }
        try? await setRate(0)
        try? await hold(1)
        if app.service.status.state == .failed { app.service.restart() }
        _ = await app.running()
    }
}

// MARK: Step 1 and 2: install

@MainActor func installAndDie(_ app: App) async throws {
    app.forgetSettings()
    try app.pointAtFixture()
    try await setRate(4_000_000)
    await app.launch()
    try await app.install()
    try await app.openPage()
    try require(2, "没装: the page offers 开始使用", app.service.status.state == .none && app.parts.contains { $0.title == "开始使用" }, app.problem)
    say("     page: \(app.pageText)")
    try require(2, "开始使用 is clicked", app.click(title: "开始使用"), app.problem)
    _ = await until(10) { app.pageText.contains("正在准备") && app.parts.contains { $0.type == "progress" } }
    try require(2, "准备中 with a progress bar", app.pageText.contains("正在准备") && app.parts.contains { $0.type == "progress" }, app.problem)
    // Past the stalling address and the dropped connection, in the middle of Java.
    _ = await until(120) { app.service.status.total > 0 && app.service.status.done * 100 >= app.service.status.total * 35 }
    let status = app.service.status
    try require(1, "download under way", status.state == .installing && status.done > 0 && status.done < status.total, "\(status)")
    say("     \(status.done) of \(status.total) MB, page: \(app.pageText)")
    let list = try await requests()
    let stalled = asked(list, "/dl/stall/jre.tar.gz"), dropped = asked(list, "/dl/drop/jre.tar.gz"), good = asked(list, "/dl/ok/jre.tar.gz")
    expect(1, "the first address stalls, the next one is used", !stalled.isEmpty && !dropped.isEmpty, "stall \(stalled.count), drop \(dropped.count)")
    expect(1, "after the dropped connection the download goes on from where it was",
           (good.first?["range"] as? String).map { $0.hasPrefix("bytes=") && $0 != "bytes=0-" } == true,
           "requests to the next address: \(good.map { $0["range"] as? String ?? "no range" })")
    killApp()
}

@MainActor func use(_ app: App) async throws {
    let before = try await requests().count
    await app.launch()
    try await app.openPage()
    _ = await until(20) { app.service.status.state != .none }
    try require(1, "a new app process goes on installing by itself", [.installing, .starting].contains(app.service.status.state), "\(app.service.status)")
    let isUp = await app.running(300)
    try require(1, "installed and started", isUp, "\(app.service.status) \(app.problem)")
    let list = Array(try await requests().dropFirst(before))
    let ranges = list.filter { ($0["path"] as? String)?.hasSuffix("jre.tar.gz") == true }.compactMap { $0["range"] as? String }
    expect(1, "Java goes on from the part that was there", ranges.contains { $0 != "bytes=0-" }, "ranges \(ranges)")
    expect(1, "the file with the wrong checksum is thrown away and fetched again",
           !asked(list, "/dl/bad/ani-rss.jar").isEmpty && !asked(list, "/dl/ok/ani-rss.jar").isEmpty,
           "bad \(asked(list, "/dl/bad/ani-rss.jar").count), ok \(asked(list, "/dl/ok/ani-rss.jar").count)")
    let jar = try? AniRssDownload.hash(URL(fileURLWithPath: app.root + "/app/ani-rss.jar"))
    expect(1, "the installed program has the pinned checksum", jar == AniRssPackage.jar.sha256, jar ?? "no file")
    expect(1, "the downloads are removed", !FileManager.default.fileExists(atPath: app.root + "/dl"))
    _ = await until(10) { app.parts.contains { $0.label == "打开下载文件夹" } }
    try require(2, "可用", app.parts.contains { $0.label == "打开下载文件夹" }, app.problem)
    say("     page: \(app.pageText.prefix(200))")
    try require(2, "one of each program, on the recorded ports", app.healthy() == nil, app.healthy() ?? "")
    let downloader = app.programs().downloader[0]
        let sockets = openSockets(downloader)
        expect(2, "the downloader listens on this Mac only", !sockets.isEmpty && sockets.allSatisfy { $0.hasPrefix("127.0.0.1:") || $0.hasPrefix("[::1]:") },
               "\(sockets)")

    try await features(app)
}

/// Steps 3 to 7.
@MainActor func features(_ app: App) async throws {
    // In a part that begins here there is no page yet.
    try await app.openPage()
    if wanted.contains(3) { await part(3, app) { try await subscribeWatched(app) } }
    if wanted.contains(4) { await part(4, app) { try await newEpisode(app) } }
    if wanted.contains(5) { await part(5, app) { try await playAndMark(app) } }
    if wanted.contains(6) {
        await part(6, app) { try await continuedNumbers(app) }
        await part(6, app) { try await secondHalf(app) }
        await part(6, app) { try await countedFromZero(app) }
        await part(6, app) { try await specialZero(app) }
    }
    if wanted.contains(7) { await part(7, app) { try await noSource(app) } }
    try outside(app)
    expect(8, "switching off before the next phase stops everything", await app.quit(), "\(app.programs())")
}

private func openSockets(_ pid: Int32) -> [String] {
    let lsof = Process()
    lsof.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
    lsof.arguments = ["-nP", "-a", "-p", String(pid), "-i", "-Fn"]
    let pipe = Pipe()
    lsof.standardOutput = pipe
    try! lsof.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    lsof.waitUntilExit()
    return String(decoding: data, as: UTF8.self).split(separator: "\n").filter { $0.hasPrefix("n") }.map { String($0.dropFirst()) }
}

/// Only the home of this check and /tmp.
@MainActor private func outside(_ app: App) throws {
    let p = app.programs()
    let own: [Int32] = [getpid()]
    let ids = own + p.aniRss + p.downloader + p.watchdog
    let paths = ids.flatMap(written)
    let strays = paths.filter { !$0.hasPrefix(app.real(work) + "/") && !$0.hasPrefix("/private/tmp/") && !$0.hasPrefix("/dev/") }
    // ani-rss always has its log open: nothing at all means lsof told nothing.
    expect(10, "no file open for writing outside the isolated home and /tmp", !paths.isEmpty && strays.isEmpty, "\(paths.count) files, \(Set(strays))")
}

// MARK: Step 3

@MainActor private func subscribeWatched(_ app: App) async throws {
    WorkStore.shared.setWatched(subject: first, episode: 1, true)
    let seen = await app.script("aroha.library.watched([\(first)])")
    try require(3, "episode 1 counts as watched before subscribing", seen == #"ok {"\#(first)":[1]}"#, seen)
    try await setRate(600_000)
    try await app.openPage()
    try require(3, "订阅 is clicked on the show", await app.subscribe("星屑邮差"), app.problem)
    _ = await until(120, every: 300) { app.parts.contains { $0.label == "现在就检查新集" } }
    let sub = try await app.subscription(first)
    try require(3, "subscribed by the Bangumi subject alone", sub != nil, "\(app.card("星屑邮差")) \(app.problem)")
    expect(3, "episode 1 is marked as not to download", (sub?["notDownload"] as? [NSNumber])?.map(\.intValue).contains(1) == true,
           "\(sub?["notDownload"] ?? "none")")
    let two = try await releases(first).filter { $0.group == "lolihouse" }
    let one = two.first { $0.episode == 1 }!, second = two.first { $0.episode == 2 }!
    _ = await until(120, every: 500) { app.downloaded().contains { $0.sha256 == second.sha256 && $0.path.contains("S01E02") } }
    let files = app.downloaded()
    let listed = await app.torrents().map { "\($0["name"] ?? "") \($0["progress"] ?? "")" }
    try require(3, "episode 2 is downloaded and named S01E02", files.contains { $0.sha256 == second.sha256 && $0.path.contains("S01E02") },
                "files \(files.map(\.path)), tasks \(listed)")
    let fetched = try await requests().filter { ($0["path"] as? String)?.contains(one.hash) == true }
    let tasks = await app.torrents()
    expect(3, "episode 1 is not downloaded", !files.contains { $0.sha256 == one.sha256 || $0.path.contains("S01E01") }
           && fetched.isEmpty && !tasks.contains { $0["hash"] as? String == one.hash }, "files \(files.map(\.path)), \(fetched.count) requests")
}

// MARK: Step 4

@MainActor private func newEpisode(_ app: App) async throws {
    // A check that started before the episode was out would not see it, and a second one is refused while it runs.
    func isIdle() async -> Bool { ((try? await app.call("rssStatus")) as? [String: Any])?["running"] as? Bool == false }
    let idle = await until(120, every: 1000, isIdle)
    try require(4, "ani-rss is not checking already", idle)
    // Slow enough to see several steps of it.
    try await setRate(40_000)
    _ = try await control("episode?subject=\(first)", post: true)
    let third = try await releases(first).filter { $0.group == "lolihouse" }.max { $0.episode < $1.episode }!
    try await app.openPage()
    _ = await until(30) { app.parts.contains { $0.label == "现在就检查新集" && $0.busy != true } }
    // When the module reads the tasks. Its interface is an ordinary object, so the calls can be noted on the way.
    app.plugin?.jsContext?.evaluateScript("""
        globalThis.e2eCalls = [];
        globalThis.e2eOthers = [];
        { const call = aroha.service.call; aroha.service.call = (name, options) => { if (name === "torrentsInfos") e2eCalls.push(Date.now()); else e2eOthers.push([name, Date.now()]); return call(name, options); }; }
        """)
    let begin = Date.now
    func at(_ date: Date = .now) -> String { String(format: "%.1f", date.timeIntervalSince(begin)) }
    var drawn: [String] = [], shown = "", downloading: (from: Date, to: Date)?
    var loose: Set<String> = [], listedHidden: Set<String> = []
    var pairs: [String] = []
    try require(4, "现在就检查新集 is clicked", app.click(label: "现在就检查新集"), app.problem)
    var progress: Set<Double> = []
    var isListed = false
    var reported: [Int] = []
    _ = await until(200, every: 200) {
        let ownValue = await ownProgress(app, third.hash)
        let value = (await app.torrents().first { $0["hash"] as? String == third.hash }?["progress"] as? NSNumber)?.intValue
        if let value, value != reported.last { reported.append(value) }
        if let value, value < 100 {
            downloading = (downloading?.from ?? .now, .now)
            loose.formUnion(app.unfinishedInShows())
            listedHidden.formUnion(((try? LocalShows.shared.files()) ?? []).map(\.path).filter { $0.contains(".aroha-") })
            let pair = "\(value)/\(ownValue)"
            if pairs.last != pair { pairs.append(pair) }
        }
        if let section = app.section("正在下载") {
            func values(_ part: PagePart) -> [Double] {
                var found: [Double] = part.type == "progress" ? [part.value ?? -1] : []
                for child in part.children ?? [] { found += values(child) }
                return found
            }
            progress.formUnion(values(section).filter { $0 > 0 && $0 < 1 })
            isListed = isListed || App.words(section).contains("星屑邮差")
        }
        let now = "r\(app.page?.content?.revision ?? -1) \(app.section("正在下载").map { App.words($0).filter { $0.hasSuffix("%") }.joined() } ?? "-")"
        if now != shown { (shown, drawn) = (now, drawn + ["\(at()) \(now)"]) }
        return app.downloaded().contains { $0.sha256 == third.sha256 && $0.path.contains(String(format: "S01E%02d", third.episode)) }
    }
    let calls = (app.plugin?.jsContext?.evaluateScript("e2eCalls")?.toArray() as? [NSNumber] ?? []).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
    say("     s after the click; module read torrentsInfos at \(calls.map { at($0) }), page (revision, percent): \(drawn)")
    let other = app.plugin?.jsContext?.evaluateScript("e2eOthers")?.toArray() as? [[Any]] ?? []
    say("     its other requests: \(other.map { "\($0[0]) \(at(Date(timeIntervalSince1970: (($0[1] as? NSNumber)?.doubleValue ?? 0) / 1000)))" })")
    say("     the app's records changed at: \(app.changes.filter { $0 >= begin }.map { at($0) })")
    if let downloading {
        // Between these the task was there and unfinished.
        var marks: [Date] = [downloading.from]
        marks += calls.filter { $0 > downloading.from && $0 < downloading.to }
        marks.append(downloading.to)
        let gap = zip(marks, marks.dropFirst()).map { $1.timeIntervalSince($0) }.max() ?? 0
        expect(4, "the module reads the progress every 3 s while it downloads", gap <= 4.5,
               "\(String(format: "%.1f", gap)) s without a read, downloading from \(at(downloading.from)) to \(at(downloading.to))")
    }
    say("     percent by ani-rss/by the downloader: \(pairs)")
    let ranges = (try await requests()).filter { ($0["path"] as? String)?.removingPercentEncoding?.hasSuffix(third.name) == true }
        .map { $0["range"] as? String ?? "whole" }
    say("     ranges asked of the web seed: \(ranges.count), first \(ranges.prefix(6))")
    expect(4, "no unfinished file is among the shows while it downloads", downloading != nil && loose.isEmpty, "seen downloading \(downloading != nil), \(loose)")
    expect(4, "the hidden folder is not listed", downloading != nil && listedHidden.isEmpty, "seen downloading \(downloading != nil), \(listedHidden)")
    let between = Set(reported.filter { $0 > 0 && $0 < 100 })
    expect(4, "ani-rss reports at least three values between 0 and 100", between.count >= 3, "\(reported)")
    expect(4, "the open page under 正在下载 shows more than one of them", isListed && progress.count >= 2, "listed \(isListed), values \(progress)")
    say("     progress on the page: \(progress.sorted().map { Int($0 * 100) }), from ani-rss: \(reported)")
    try require(4, "the new episode is downloaded", app.downloaded().contains { $0.sha256 == third.sha256 }, "files \(app.downloaded().map(\.path))")
    // One row for the show: its earliest unwatched episode, and how many follow.
    let row = earliest(app)
    let number = row.first.flatMap { $0.split(separator: " ").dropLast().last.flatMap { Int($0) } } ?? 0
    let after = Set(app.downloaded().compactMap { file in
        file.path.hasPrefix("星屑邮差") ? file.path.firstMatch(of: /S01E(\d+)\./).flatMap { Int($0.1) } : nil
    }.filter { $0 > number }).count
    func isReady() -> Bool {
        app.ready.filter { $0.hasPrefix("播放 星屑邮差 第 ") } == row
            && app.section("可以看了").map { App.words($0).contains("第 \(number) 集，后面还有 \(after) 集") } == true
    }
    let alone = await until(45, every: 500, isReady)
    expect(4, "the open page moves it to 可以看了 by itself", alone, "after 45 s: ready \(app.ready), page: \(app.pageText)")
    if !alone { try await app.openPage() }
    _ = await until(15, isReady)
    try require(4, "the show is under 可以看了 with the episode after it", isReady(), "ready \(app.ready), page: \(app.pageText)")
}

// MARK: Step 5

/// Clicks the row, checks what the player got, and watches to the end of the last tenth.
@MainActor private func watch(_ app: App, step: Int, title: String, subject: Int, season: Int, number: Int) async throws {
    let player = PlayerModel.shared
    app.host.toast = nil
    try require(step, "\(title) 第 \(number) 集 is clicked", app.click(label: app.readyLabel(title, number)), "ready \(app.ready)")
    _ = await until(30) { player.request?.item?.index == number && player.duration > 0 && player.position > 0.3 }
    guard let item = player.request?.item, player.position > 0.3 else {
        try require(step, "it plays", false, "phase \(player.phase), toast \(app.host.toast ?? "none"), script \(app.plugin?.lastError ?? "no error")")
        return
    }
    try require(step, "the played item carries subject, title, season and number",
                item.ref.serverId == LocalShows.serverId && item.ref.itemId == "bgm\(subject)-\(season)-\(number)" && item.kind == .episode
                && item.seriesTitle == title && item.parentIndex == season && item.index == number,
                "\(item.ref) \(item.seriesTitle ?? "no title") season \(item.parentIndex ?? -1) number \(item.index ?? -1)")
    expect(step, "not watched at the start", !WorkStore.shared.watchedEpisodes(subject: subject).contains(number))
    player.seek(to: player.duration * 0.87)
    let isWatched = await until(30) { WorkStore.shared.watchedEpisodes(subject: subject).contains(number) }
    try require(step, "watched by the 90% rule", isWatched, "at \(player.position) of \(player.duration), phase \(player.phase)")
    say("     watched at \(Int(player.position * 100 / player.duration))% of \(Int(player.duration)) s")
    let mark = ContinuousClock.now, revision = app.page?.content?.revision ?? -1
    player.stop()
    await PlaybackLauncher.shared.flushReports()
    // As ScriptPageView does when the player closes.
    await Task.yield()
    app.page?.recordsChanged()
    func isRedrawn() -> Bool { (app.page?.content?.revision ?? -1) > revision && !app.ready.contains(app.readyLabel(title, number)) }
    let byItself = await until(30, isRedrawn)
    let delay = (ContinuousClock.now - mark).components
    let seconds = Double(delay.seconds) + Double(delay.attoseconds) * 1e-18
    expect(step, "the open page drops 第 \(number) 集 by itself within 5 s of the mark", byItself && seconds <= 5,
           byItself ? "after \(String(format: "%.1f", seconds)) s" : "not within 30 s: ready \(app.ready), revision \(revision) → \(app.page?.content?.revision ?? -1)")
    if byItself { say("     the open page changed \(String(format: "%.1f", seconds)) s after the mark") } else { try await app.openPage() }
}

/// The row 可以看了 has to show for 星屑邮差 now: its earliest downloaded episode that was not watched.
@MainActor private func earliest(_ app: App) -> [String] {
    let seen = WorkStore.shared.watchedEpisodes(subject: first)
    let left = app.downloaded().compactMap { file in
        file.path.hasPrefix("星屑邮差") ? (file.path.firstMatch(of: /S01E(\d+)\./).flatMap { Int($0.1) }) : nil
    }.filter { !seen.contains($0) }
    return left.min().map { [app.readyLabel("星屑邮差", $0)] } ?? []
}

@MainActor private func playAndMark(_ app: App) async throws {
    func rows() -> [String] { app.ready.filter { $0.hasPrefix("播放 星屑邮差 第 ") } }
    try await watch(app, step: 5, title: "星屑邮差", subject: first, season: 1, number: 2)
    let seen = await app.script("aroha.library.watched([\(first)])")
    expect(5, "library.watched contains it", seen == #"ok {"\#(first)":[1,2]}"#, seen)
    expect(5, "nothing for aroha-downloads waits to be sent", WorkStore.shared.pending(server: LocalShows.serverId).isEmpty,
           "\(WorkStore.shared.pending(server: LocalShows.serverId))")
    expect(5, "aroha-downloads is in no server list",
           !ServerManager.shared.accounts.contains { $0.id == LocalShows.serverId }
           && !ServerManager.shared.allClients.contains { $0.account.id == LocalShows.serverId }
           && ServerManager.shared.client(LocalShows.serverId) != nil)
    expect(5, "episode 2 leaves 可以看了, the next one takes its place", rows() == earliest(app), "\(rows()), want \(earliest(app))")
    try await watch(app, step: 5, title: "星屑邮差", subject: first, season: 1, number: 3)
    expect(5, "episode 3 leaves too\(earliest(app).isEmpty ? ", and with nothing left the show" : "")", rows() == earliest(app),
           "\(rows()), want \(earliest(app))")
}

// MARK: Step 6

@MainActor private func continuedNumbers(_ app: App) async throws {
    try await setRate(0)
    let title = "潮汐图书馆 第二季", name = "潮汐图书馆"
    try require(6, "订阅 is clicked on the second season", await app.subscribe(title), app.problem)
    let list = try await releases(continued).filter { $0.group == "lolihouse" }
    _ = await until(120, every: 500) {
        let files = app.downloaded()
        return list.allSatisfy { release in files.contains { $0.sha256 == release.sha256 && $0.path.contains("S02E0\(release.episode)") } }
    }
    let files = app.downloaded().filter { $0.path.contains("潮汐") }
    say("     files: \(files.map(\.path))")
    try require(6, "files start at E01 although the group says 13 and 14",
                files.count == 2 && list.allSatisfy { release in files.contains { $0.sha256 == release.sha256 && $0.path.contains("S02E0\(release.episode)") } },
                "\(files.map(\.path)) \(app.card(title)) \(app.problem)")
    let sub = try await app.subscription(continued)
    expect(6, "the subscription counts from 13", (sub?["offset"] as? NSNumber)?.intValue == -12, "offset \(sub?["offset"] ?? "none")")
    try await app.openPage()
    _ = await until(15) { app.ready.contains { $0.contains("第 1 集") } }
    // The page shows the schedule's name; what plays is the name without the season.
    try require(6, "the second season is under 可以看了 from 第 1 集", app.ready.contains(app.readyLabel(title, 1)), "\(app.ready)")
    app.host.toast = nil
    try require(6, "第 1 集 is clicked", app.click(label: app.readyLabel(title, 1)), "\(app.ready)")
    let player = PlayerModel.shared
    _ = await until(30) { player.request?.item?.ref.itemId == "bgm\(continued)-2-1" && player.duration > 0 && player.position > 0.3 }
    let item = player.request?.item
    try require(6, "it plays as ep 1 of the second season's subject",
                item?.ref.itemId == "bgm\(continued)-2-1" && item?.parentIndex == 2 && item?.index == 1 && item?.seriesTitle == name,
                "\(item.map { "\($0.ref.itemId) \($0.seriesTitle ?? "") \($0.parentIndex ?? -1) \($0.index ?? -1)" } ?? "nothing"), toast \(app.host.toast ?? "none")")
    player.seek(to: player.duration * 0.87)
    _ = await until(30) { !WorkStore.shared.watchedEpisodes(subject: continued).isEmpty }
    player.stop()
    await PlaybackLauncher.shared.flushReports()
    let seen = await app.script("aroha.library.watched([\(continued)])")
    expect(6, "Bangumi ep 1 is what counts as watched", seen == #"ok {"\#(continued)":[1]}"#, seen)
}

/// Two subjects of one season: TMDB names them alike, but their files and what was watched of them stay apart.
@MainActor private func secondHalf(_ app: App) async throws {
    let title = "潮汐图书馆 第二季 下半", subject = secondPart
    let earlier = app.downloaded().filter { $0.path.contains("潮汐") }
    try await app.openPage()
    try require(6, "订阅 is clicked on the second half", await app.subscribe(title), app.problem)
    let list = try await releases(subject).filter { $0.group == "lolihouse" }
    _ = await until(120, every: 500) {
        let files = app.downloaded()
        return list.allSatisfy { release in files.contains { $0.sha256 == release.sha256 && $0.path.contains("E0\(release.episode)") } }
    }
    let files = app.downloaded()
    let own = list.compactMap { release in files.first { $0.sha256 == release.sha256 } }
    say("     files of the second half: \(own.map(\.path))")
    try require(6, "the second half is downloaded", own.count == 2, "\(files.map(\.path)) \(app.card(title)) \(app.problem)")
    let folder = { (path: String) in (path as NSString).deletingLastPathComponent }
    let one = try await app.subscription(continued), two = try await app.subscription(subject)
    say("     titles: \(one?["title"] ?? "none") / \(two?["title"] ?? "none")")
    expect(6, "the two halves never share a folder or a file",
           Set(own.map { folder($0.path) }).isDisjoint(with: earlier.map { folder($0.path) })
           && earlier.allSatisfy { old in files.contains { $0.path == old.path && $0.sha256 == old.sha256 } },
           "first half \(earlier.map(\.path)), second \(own.map(\.path))")
    try await watchSecondHalf(app)
}

@MainActor private func watchSecondHalf(_ app: App) async throws {
    let title = "潮汐图书馆 第二季 下半", subject = secondPart
    for number in [1, 2] {
        try await app.openPage()
        _ = await until(20) { app.ready.contains(app.readyLabel(title, number)) }
        try require(6, "the second half offers 第 \(number) 集", app.ready.contains(app.readyLabel(title, number)), "\(app.ready)")
        // What plays is named without the season; here the name ends in 下半, so it stays whole.
        try await watch(app, step: 6, title: title, subject: subject, season: 2, number: number)
    }
    let seen = await app.script("aroha.library.watched([\(continued), \(subject)])")
    expect(6, "an episode of the second half is not recorded for the first",
           seen == #"ok {"\#(continued)":[1],"\#(subject)":[1,2]}"#, seen)
}

/// Waits until each release of the show is there under its Bangumi number, and says what is.
@MainActor private func numbered(_ app: App, _ list: [Release]) async -> (all: Bool, files: [String]) {
    func there() -> Bool {
        let files = app.downloaded()
        return list.allSatisfy { release in
            files.contains { $0.sha256 == release.sha256 && $0.path.contains(String(format: "E%02d.", release.episode)) }
        }
    }
    _ = await until(120, every: 500, there)
    let ours = Set(list.map(\.sha256))
    return (there(), app.downloaded().filter { ours.contains($0.sha256) }.map(\.path))
}

/// Bangumi's `sort` starts at 0 and the group counts 00, 01, 02: its 00 is ep 1.
@MainActor private func countedFromZero(_ app: App) async throws {
    let subject = 900007, title = "零号信箱"
    try await app.openPage()
    try require(6, "订阅 is clicked on the show counted from 00", await app.subscribe(title), app.problem)
    // The files may be there from before, so wait for the subscription itself.
    _ = await until(120, every: 500) { (try? await app.subscription(subject)) != nil }
    // `episode` of a release is Bangumi's ep; its name says one less.
    let list = try await releases(subject).filter { $0.group == "lolihouse" }
    let got = await numbered(app, list)
    say("     counted from 00: \(got.files)")
    expect(6, "the group's 00 becomes E01, 01 becomes E02, 02 becomes E03", got.all && got.files.count == 3, "\(got.files) \(app.card(title)) \(app.problem)")
    guard got.all else { return }
    for number in [1, 2] {
        try await app.openPage()
        _ = await until(20) { app.ready.contains(app.readyLabel(title, number)) }
        try require(6, "\(title) offers 第 \(number) 集", app.ready.contains(app.readyLabel(title, number)), "\(app.ready)")
        try await watch(app, step: 6, title: title, subject: subject, season: 1, number: number)
    }
    let seen = await app.script("aroha.library.watched([\(subject)])")
    expect(6, "watching the group's 01 records ep 2", seen == #"ok {"\#(subject)":[1,2]}"#, seen)
}

/// A special numbered 00 is no episode: the third of three must still come, and the show is not finished before.
@MainActor private func specialZero(_ app: App) async throws {
    let subject = 900008, title = "三夜灯会"
    try await app.openPage()
    try require(6, "订阅 is clicked on the show with a special 00", await app.subscribe(title), app.problem)
    _ = await until(120, every: 500) { (try? await app.subscription(subject)) != nil }
    let two = try await releases(subject).filter { $0.group == "lolihouse" && $0.episode > 0 && $0.episode < 3 }
    let got = await numbered(app, two)
    try require(6, "the first two of three are downloaded", got.all, "\(got.files) \(app.card(title)) \(app.problem)")
    try await app.openPage()
    let sub = try await app.subscription(subject)
    expect(6, "with two of three the show is not 已下完", sub?["enable"] as? Bool == true && !app.parts.contains { $0.badge == "已下完" && $0.label == title },
           "enable \(sub?["enable"] ?? "none"), page: \(app.pageText)")
    if try await releases(subject).filter({ $0.group == "lolihouse" }).allSatisfy({ $0.episode < 3 }) {
        _ = try await control("episode?subject=\(subject)", post: true)
    }
    let third = try await releases(subject).first { $0.group == "lolihouse" && $0.episode == 3 }!
    try await app.openPage()
    _ = await until(30) { app.parts.contains { $0.label == "现在就检查新集" && $0.busy != true } }
    try require(6, "现在就检查新集 is clicked for the third", app.click(label: "现在就检查新集"), app.problem)
    let last = await numbered(app, [third])
    let after = try await app.subscription(subject)
    expect(6, "the third episode is downloaded", last.all, "\(app.downloaded().map(\.path).filter { $0.contains("三") }), enable \(after?["enable"] ?? "none"), current \(after?["currentEpisodeNumber"] ?? "none")")
}

// MARK: Step 7

@MainActor private func noSource(_ app: App) async throws {
    try await app.openPage()
    let before = try await app.subscriptions().count
    for (subject, title, sentence) in [(900004, "灯塔看守的假日", "只有整季合集，暂不支持"), (900005, "无名之星", "暂时没有可用的资源")] {
        try require(7, "订阅 is clicked on \(title)", await app.subscribe(title), app.problem)
        _ = await until(120, every: 300) { app.card(title).contains { $0 != title && $0 != "订阅" && $0 != "处理中" } }
        expect(7, "\(title) says \(sentence)", app.card(title).contains(sentence), "\(app.card(title))")
        let sub = try await app.subscription(subject)
        expect(7, "\(title) is not subscribed", sub == nil)
    }
    let count = try await app.subscriptions().count
    expect(7, "the list still opens", count == before, "\(count) subscriptions, \(before) before")
}

// MARK: Steps 5 and 6 again

/// On a kept installation: the videos are there, so only the marks are taken back.
@MainActor func watchAgain(_ app: App) async throws {
    if wanted.contains(5) { for number in [2, 3] { WorkStore.shared.setWatched(subject: first, episode: number, false) } }
    if wanted.contains(6) { for number in [1, 2] { for subject in [secondPart, 900007] { WorkStore.shared.setWatched(subject: subject, episode: number, false) } } }
    // Subscribed when the show had fewer episodes: once more, which keeps the files.
    if let sub = try await app.subscription(first), (sub["totalEpisodeNumber"] as? Int ?? 0) < 60 {
        _ = await app.script("aroha.service.call('deleteAni', { body: ['\(sub["id"] as? String ?? "")'] })")
        try await app.openPage()
        try require(3, "订阅 is clicked again", await app.subscribe("星屑邮差"), app.problem)
        _ = await until(120, every: 500) { (try? await app.subscription(first)) != nil }
    }
    try await app.openPage()
    if wanted.contains(4) { await part(4, app) { try await newEpisode(app) } }
    if wanted.contains(5) { await part(5, app) { try await playAndMark(app) } }
    if wanted.contains(6) {
        await part(6, app) {
            if try await app.subscription(secondPart) != nil { return try await watchSecondHalf(app) }
            try await continuedNumbers(app)
            try await secondHalf(app)
        }
        // Step 4 slowed the downloads down.
        try? await setRate(0)
        // Once more from the subscription on, which keeps the files.
        func unsubscribe(_ subject: Int) async throws {
            guard let id = try await app.subscription(subject)?["id"] as? String else { return }
            _ = await app.script("aroha.service.call('deleteAni', { body: ['\(id)'] })")
            try await app.openPage()
        }
        await part(6, app) {
            // Files an older module numbered wrongly stay, and would be taken for the episodes they are named after.
            let list = try await releases(900007).filter { $0.group == "lolihouse" }
            let wrong = app.downloaded().filter { file in
                list.contains { $0.sha256 == file.sha256 && !file.path.contains(String(format: "E%02d.", $0.episode)) }
            }
            if !wrong.isEmpty {
                return say("     the show counted from 00 has wrongly numbered files of an earlier module, only a new run checks it: \(wrong.map(\.path))")
            }
            try await unsubscribe(900007)
            try await countedFromZero(app)
        }
        // Its check needs the third episode not to be there yet.
        await part(6, app) {
            if app.downloaded().contains(where: { $0.path.hasPrefix("三夜灯会") && $0.path.contains("E03.") }) {
                return say("     the show with a special 00 has all it gets: not subscribed again")
            }
            try await unsubscribe(900008)
            try await specialZero(app)
        }
    }
    try outside(app)
    expect(8, "switching off stops everything", await app.quit(), "\(app.programs())")
}

// MARK: Step 8

private enum Victim: String { case watchdog, aniRss = "ani-rss", downloader }

/// Publishes the next episode and returns it once it is being downloaded.
@MainActor private func startDownload(_ app: App) async throws -> Release {
    try await setRate(100_000)
    let before = try await releases(first).filter { $0.group == "lolihouse" }.map(\.episode).max()!
    _ = try await control("episode?subject=\(first)", post: true)
    let next = try await releases(first).first { $0.group == "lolihouse" && $0.episode == before + 1 }!
    let id = try await app.subscription(first)?["id"] as? String ?? ""
    var progress: [String] = []
    var refused = ""
    var isServing = false
    _ = await until(90, every: 500) {
        let task = await app.torrents().first { $0["hash"] as? String == next.hash }
        // Refused while ani-rss is busy, so asked until the task is there.
        if task == nil { do { _ = try await app.call("refreshAni", body: ["id": id]) } catch { refused = error.localizedDescription } }
        let value = "\((task?["progress"] as? NSNumber)?.intValue ?? -1)/\(await ownProgress(app, next.hash))"
        if value != progress.last { progress.append(value) }
        isServing = ((try? await requests()) ?? []).contains { ($0["path"] as? String)?.hasPrefix("/files/") == true
            && ($0["path"] as? String)?.removingPercentEncoding?.hasSuffix(next.name) == true }
        return task != nil && isServing
    }
    await pause(4)
    let done = app.downloaded().contains { $0.sha256 == next.sha256 }
    say("     episode \(next.episode), percent by ani-rss/by the downloader: \(progress)")
    try require(8, "episode \(next.episode) is in the middle of downloading", isServing && !done, "served \(isServing), finished \(done), \(progress) \(refused)")
    return next
}

/// What the downloader itself says, to tell its numbers from ani-rss's.
@MainActor private func ownProgress(_ app: App, _ hash: String) async -> Int {
    let record = app.record()
    var request = URLRequest(url: URL(string: "http://127.0.0.1:\(record["controlPort"] as? Int ?? 0)/transmission/rpc")!, timeoutInterval: 10)
    request.httpMethod = "POST"
    request.setValue("Basic " + Data("aroha:\(record["password"] as? String ?? "")".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
    request.httpBody = Data(#"{"jsonrpc":"2.0","id":1,"method":"torrent_get","params":{"fields":["hash_string","percent_done"]}}"#.utf8)
    guard var (data, response) = try? await URLSession.shared.data(for: request) else { return -1 }
    if let session = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-Transmission-Session-Id"), (response as? HTTPURLResponse)?.statusCode == 409 {
        request.setValue(session, forHTTPHeaderField: "X-Transmission-Session-Id")
        data = (try? await URLSession.shared.data(for: request).0) ?? Data()
    }
    let result = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["result"] as? [String: Any]
    let task = (result?["torrents"] as? [[String: Any]])?.first { $0["hash_string"] as? String == hash }
    return (task?["percent_done"] as? NSNumber).map { Int($0.doubleValue * 100) } ?? -1
}

@MainActor private func finished(_ app: App, _ release: Release, _ name: String) async {
    try? await setRate(0)
    let found = await until(150, every: 500) { app.downloaded().contains { $0.sha256 == release.sha256 } }
    let tasks = await app.torrents().map { "\($0["name"] ?? "") \($0["state"] ?? "") \($0["progress"] ?? "")" }
    expect(8, "\(name): the download goes on and ends with the served file", found, "tasks \(tasks), files \(app.downloaded().map(\.path))")
}

@MainActor private func end(_ app: App, _ victim: Victim, midDownload: Bool) async throws {
    let name = "\(victim.rawValue) killed \(midDownload ? "mid-download" : "idle")"
    let release = midDownload ? try await startDownload(app) : nil
    try require(8, "\(name): healthy before", app.healthy() == nil, app.healthy() ?? "")
    let old = app.programs()
    let pid = switch victim {
    case .watchdog: old.watchdog[0]
    case .aniRss: old.aniRss[0]
    case .downloader: old.downloader[0]
    }
    kill(pid, SIGKILL)
    let all = old.watchdog + old.aniRss + old.downloader
    func replaced() -> Bool {
        app.service.status.state == .running && all.allSatisfy { kill($0, 0) != 0 } && app.healthy() == nil
    }
    var clicked = false
    let end = ContinuousClock.now + .seconds(150)
    while !replaced(), ContinuousClock.now < end {
        if app.service.status.state == .failed, !clicked {
            // A second end within ten minutes waits for the user.
            try await app.openPage()
            _ = await until(10) { app.parts.contains { $0.title == "重新启动" } }
            clicked = app.click(title: "重新启动")
            try require(8, "\(name): the page offers 重新启动", clicked, "\(app.service.status) \(app.problem)")
        }
        await pause(0.5)
    }
    let left = all.filter { kill($0, 0) == 0 }
    try require(8, "\(name): usable again\(clicked ? " after 重新启动" : " by itself")", replaced(),
                "\(app.service.status), still alive \(left), \(app.healthy() ?? "healthy")")
    let count = try await app.subscriptions().count
    expect(8, "\(name): answers, nothing left over", count >= 1 && left.isEmpty, "\(count) subscriptions, alive \(left)")
    if let release { await finished(app, release, name) }
}

@MainActor func killPrograms(_ app: App) async throws {
    // What an earlier try left there must not pass for this one's.
    try Data().write(to: URL(fileURLWithPath: work + "/interrupted"))
    await app.launch()
    let isUp = await app.running()
    try require(8, "after the app was killed idle: usable again", isUp && app.healthy() == nil, app.healthy() ?? "\(app.service.status)")
    let count = try await app.subscriptions().count
    let before = try String(contentsOfFile: work + "/subscriptions", encoding: .utf8)
    expect(8, "after the app was killed idle: subscriptions there", "\(count)" == before, "\(count), \(before) before")
    for midDownload in [false, true] {
        for victim in [Victim.watchdog, .aniRss, .downloader] { await part(8, app) { try await end(app, victim, midDownload: midDownload) } }
    }
    await part(8, app) { try await lostTask(app) }
    await part(8, app) {
        let release = try await startDownload(app)
        try Data("\(release.sha256)\n".utf8).write(to: URL(fileURLWithPath: work + "/interrupted"))
    }
    killApp()
}

/// A task the downloader lost starts over. Files that are someone else's stay, also when the folder changes.
@MainActor private func lostTask(_ app: App) async throws {
    try app.plantForeign()
    let release = try await startDownload(app)
    try require(8, "lost task: healthy before", app.healthy() == nil, app.healthy() ?? "")
    let old = app.programs()
    let resume = app.root + "/transmission/resume/\(release.hash).resume"
    let logged = { ((try? String(contentsOf: Log.fileURL, encoding: .utf8)) ?? "").components(separatedBy: "episodes start over").count }
    let before = logged()
    kill(old.downloader[0], SIGKILL)
    // Without it the task counts as lost. Moved aside, the next start doesn't find it.
    if FileManager.default.fileExists(atPath: resume) { try FileManager.default.moveItem(atPath: resume, toPath: resume + ".aside-\(getpid())") }
    let all = old.watchdog + old.aniRss + old.downloader
    var clicked = false
    let isBack = await until(150, every: 500) {
        if app.service.status.state == .failed, !clicked {
            try? await app.openPage()
            clicked = app.click(title: "重新启动")
        }
        return app.service.status.state == .running && all.allSatisfy { kill($0, 0) != 0 } && app.healthy() == nil
    }
    try require(8, "lost task: usable again", isBack, "\(app.service.status), \(app.healthy() ?? "healthy")")
    expect(8, "lost task: it was taken for lost", logged() > before, "nothing in the log")
    await finished(app, release, "lost task")
    app.expectForeign(8, after: "lost task")

    // With a task under way, so that there is something to move.
    let moving = try await startDownload(app)
    let other = app.home.appendingPathComponent("Movies/换个地方", isDirectory: true)
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    app.service.setFolder(other)
    let isUp = await app.running()
    try require(8, "another folder: running", isUp && LocalShows.shared.root?.lastPathComponent == other.lastPathComponent,
                "\(app.service.status), \(LocalShows.shared.root?.path ?? "no folder")")
    await finished(app, moving, "another folder")
    app.expectForeign(8, after: "another folder")
    expect(8, "another folder: no hidden folder is left in the old one", app.hidden(in: app.shows).isEmpty, "\(app.hidden(in: app.shows))")
    app.service.setFolder(app.shows)
    let isThere = await app.running()
    try require(8, "the folder of before: running", isThere && app.healthy() == nil, app.healthy() ?? "\(app.service.status)")
    app.expectForeign(8, after: "the folder of before")
    expect(8, "the folder of before: no hidden folder is left in the other one", app.hidden(in: other).isEmpty, "\(app.hidden(in: other))")
}

/// ani-rss takes the key before it has read its subscriptions. One added in that moment must not replace the others.
@MainActor private func subscribeAsSoonAsUsable(_ app: App) async throws {
    let title = "潮汐图书馆 第二季 下半"
    func ids() async throws -> Set<String> { Set(try await app.subscriptions().compactMap { $0["id"] as? String }) }
    func unsubscribe(_ subject: Int) async throws {
        guard let id = try await app.subscription(subject)?["id"] as? String else { return }
        _ = await app.script("aroha.service.call('deleteAni', { body: ['\(id)'] })")
    }
    for sub in try await app.subscriptions() {
        let subject = (sub["bgmUrl"] as? String)?.split(separator: "/").last.flatMap { Int($0) } ?? 0
        if subject != first, subject != continued { try await unsubscribe(subject) }
    }
    if try await app.subscription(continued) == nil {
        try await app.openPage()
        _ = await app.subscribe("潮汐图书馆 第二季")
        _ = await until(120, every: 500) { (try? await app.subscription(continued)) != nil }
    }
    let two = try await ids()
    try require(8, "race: two subscriptions to start with", two.count == 2, "\(two.count)")

    // Five rounds by the button on the page. The button's subscription reaches ani-rss seconds later, after it has
    // looked the show up, so five more send a ready one the moment ani-rss is called usable.
    var ready: Data?
    for round in 1...10 {
        let isDirect = round > 5
        let kind = isDirect ? "addAni sent at once" : "订阅 clicked on the page"
        try await app.openPage()
        let old = app.programs().aniRss
        try require(8, "race \(round): one ani-rss to kill", old.count == 1, "\(old)")
        kill(old[0], SIGKILL)
        _ = await until(20, every: 10) { app.service.status.state != .running }
        var clicked = false
        _ = await until(150, every: 10) {
            if app.service.status.state == .failed, !clicked {
                try? await app.openPage()
                clicked = app.click(title: "重新启动")
            }
            return app.service.status.state == .running
        }
        let usable = ContinuousClock.now
        func since() -> Int {
            let d = (ContinuousClock.now - usable).components
            return Int(d.seconds * 1000 + d.attoseconds / 1_000_000_000_000_000)
        }
        try require(8, "race \(round): usable again", app.service.status.state == .running, "\(app.service.status)")
        if isDirect {
            let body = ready!
            var answer = "ok"
            let sent = since()
            do { _ = try await app.service.call("addAni", body: body) } catch { answer = error.localizedDescription }
            say("     race \(round): addAni sent \(sent) ms after it was usable: \(answer)")
        } else {
            try await app.openPage()
            let isClicked = await app.subscribe(title)
            try require(8, "race \(round): 订阅 is clicked at once", isClicked, app.problem)
            say("     race \(round): clicked \(since()) ms after it was usable\(clicked ? " (重新启动)" : "")")
            _ = await until(120, every: 300) { !app.card(title).contains("处理中") && (app.card(title).isEmpty || app.card(title).count > 2) }
        }
        _ = await until(10) { (try? await app.subscription(secondPart)) != nil }
        let three = try await ids()
        try require(8, "race \(round), \(kind): all three subscriptions are there", three.count == 3 && two.isSubset(of: three),
                    "\(three.count), \(two.subtracting(three).count) of the old two gone; card \(app.card(title))")
        if ready == nil, let added = try await app.subscription(secondPart) { ready = try JSONSerialization.data(withJSONObject: added) }

        let isUp = await app.restartModule()
        let after = isUp ? try await ids() : []
        try require(8, "race \(round): all three after one more restart", after == three, "running \(isUp), \(after.count)")
        try await app.openPage()
        try await unsubscribe(secondPart)
        let left = try await ids()
        try require(8, "race \(round): back to two", left == two, "\(left.count)")
    }
}

/// The race on its own: with the kills before it, step 8 would not fit into one part of a run.
@MainActor func race(_ app: App) async throws {
    await part(8, app) { try await subscribeAsSoonAsUsable(app) }
    expect(8, "switched off after the race", await app.quit(), "\(app.programs())")
}

// MARK: Step 8, files of others

/// Shows that no other step subscribes: one of them gets files of others before anything of it is downloaded.
private let spare = [(900002, "避雨研究社"), (900009, "雨天的备用钥匙"), (900010, "屋顶观测站")]

private func hold(_ share: Double) async throws { _ = try await control("hold?share=\(share)", post: true) }

/// The name ani-rss gives an episode.
private func finalName(_ title: String, season: Int, _ release: Release) -> String {
    String(format: "[LoliHouse] %@ S%02dE%02d.%@", title, season, release.episode, (release.name as NSString).pathExtension)
}

@MainActor func others(_ app: App) async throws {
    await part(8, app) { try await beforeSubscribing(app) }
    await part(8, app) { try await underWay(app) }
    try? await hold(1)
    app.expectForeign(8, after: "after all downloads with files of others")
    expect(8, "switched off after the files of others", await app.quit(), "\(app.programs())")
}

/// Files with a torrent's own name, finished and not, are there before the show is subscribed; so are unfinished ones
/// with the name ani-rss will give. A finished one with that name would rightly count as the episode, so there is none.
@MainActor private func beforeSubscribing(_ app: App) async throws {
    var chosen: (subject: Int, title: String)?
    for (subject, title) in spare where chosen == nil {
        let isSubscribed = try await app.subscription(subject) != nil
        if !isSubscribed, !FileManager.default.fileExists(atPath: app.shows.appendingPathComponent("\(title) (2026)").path) {
            chosen = (subject, title)
        }
    }
    guard let (subject, title) = chosen else { throw Stop("every spare show of this installation was used already") }
    func ofGroup() async throws -> [Release] { try await releases(subject).filter { $0.group == "lolihouse" } }
    while try await ofGroup().count < 2 { _ = try await control("episode?subject=\(subject)", post: true) }
    let list = try await ofGroup().filter { $0.episode <= 2 }
    let folder = "\(title) (2026)/Season 1", season = app.shows.appendingPathComponent(folder, isDirectory: true)
    for release in list {
        // Over the two episodes: small and large, each with and without .part.
        let isLarge = release.episode == 2
        try app.plant(season.appendingPathComponent(release.name), isLarge: isLarge)
        try app.plant(season.appendingPathComponent(release.name + ".part"), isLarge: !isLarge)
        try app.plant(season.appendingPathComponent(finalName(title, season: 1, release) + ".part"), isLarge: !isLarge)
    }
    try await setRate(0)
    try await app.openPage()
    try require(8, "files there first: 订阅 is clicked on \(title)", await app.subscribe(title), app.problem)
    var files: [(path: String, sha256: String)] = []
    func isThere(_ release: Release) -> Bool {
        files.contains { $0.sha256 == release.sha256 && $0.path.hasPrefix(folder + "/") && $0.path.contains(String(format: "S01E%02d", release.episode)) }
    }
    _ = await until(150, every: 500) {
        files = app.downloaded()
        return list.allSatisfy(isThere)
    }
    expect(8, "files there first: both episodes are downloaded whole beside them", list.count == 2 && list.allSatisfy(isThere),
           "\(files.map(\.path).filter { $0.hasPrefix(folder) }) \(app.problem)")
    app.expectForeign(8, after: "files there first")
}

/// Files that appear while an episode is half way, and others just before it ends, under both names it could take.
@MainActor private func underWay(_ app: App) async throws {
    guard let old = app.downloaded().first(where: { $0.path.hasPrefix("星屑邮差") && $0.path.contains("/Season 1/") }) else {
        throw Stop("no episode of the first show to find its folder by")
    }
    let season = app.shows.appendingPathComponent(old.path).deletingLastPathComponent()
    // The fixture sends only this much until the files are there.
    // Each request the fixture holds back may cost up to 256 KiB of what it already sent, hence the margins.
    for (moment, share, reported, isLarge) in [("put there half way", 0.5, 35, false), ("put there at the end", 0.97, 80, true)] {
        try await hold(share)
        let release = try await startDownload(app)
        // Judged by what the downloader reports: it keeps up to 4 MB in memory, so the disk says nothing yet.
        var progress = -1
        let isHeld = await until(90, every: 200) {
            progress = await ownProgress(app, release.hash)
            let state = (try? await control("hold")) as? [String: Any]
            return progress >= reported && (state?["waiting"] as? [String])?.contains(release.hash) == true
        }
        say("     \(moment): the downloader reports \(progress)%")
        try require(8, "\(moment): the download waits there, unfinished", isHeld && !app.downloaded().contains { $0.sha256 == release.sha256 }, "\(progress)%")
        let final = finalName("星屑邮差", season: 1, release)
        let names: [(String, Bool)] = [(release.name, isLarge), (release.name + ".part", !isLarge), (final, !isLarge), (final + ".part", isLarge)]
        let files = names.map { (url: season.appendingPathComponent($0.0), isLarge: $0.1) }
        let taken = files.filter { FileManager.default.fileExists(atPath: $0.url.path) }.map(\.url.lastPathComponent)
        try require(8, "\(moment): nothing of the unfinished episode is in its final folder", taken.isEmpty, "\(taken)")
        for file in files { try app.plant(file.url, isLarge: file.isLarge) }
        try await hold(1)
        await finished(app, release, moment)
        let numbered = (final as NSString).deletingPathExtension + " (2)." + (final as NSString).pathExtension
        var paths: [String] = []
        let isNumbered = await until(45, every: 500) {
            paths = app.downloaded().filter { $0.sha256 == release.sha256 }.map(\.path)
            return paths.contains { $0.hasSuffix("/" + numbered) }
        }
        expect(8, "\(moment): ours takes the number, the name being taken", isNumbered, "ours is at \(paths), want \(numbered)")
        app.expectForeign(8, after: moment)
    }
}

// MARK: Steps 9 and 10

@MainActor func finish(_ app: App) async throws {
    await app.launch()
    let isUp = await app.running()
    if wanted.contains(8) {
        await part(8, app) {
            try require(8, "after the app was killed mid-download: usable again", isUp && app.healthy() == nil, app.healthy() ?? "\(app.service.status)")
            let sha = try String(contentsOfFile: work + "/interrupted", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            // The fixture lives as long as the run, so what it published is still there.
            let found = try await releases(first).first { $0.sha256 == sha }
            try require(8, "a download was under way when the app was killed", found != nil, "none noted")
            let release = found!
            await finished(app, release, "app killed mid-download")
        }
    }
    if wanted.contains(9) {
        await part(9, app) {
            try await secrets(app)
            try outside(app)
        }
    }
    if wanted.contains(10) { await part(10, app) { try await switchAndReinstall(app) } }
    // Already off when step 10 ran to its end.
    if !app.nothingRuns { expect(8, "switched off at the end", await app.quit(), "\(app.programs())") }
}

private func status(_ url: String, headers: [String: String] = [:], body: String = "") async -> (http: Int, code: Int) {
    var request = URLRequest(url: URL(string: url)!, timeoutInterval: 20)
    request.httpMethod = "POST"
    request.httpBody = Data(body.utf8)
    headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
    guard let (data, response) = try? await URLSession.shared.data(for: request) else { return (0, 0) }
    let code = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["code"] as? Int
    return ((response as! HTTPURLResponse).statusCode, code ?? 0)
}

@MainActor private func secrets(_ app: App) async throws {
    let record = app.record()
    let key = record["key"] as? String ?? "", password = record["password"] as? String ?? ""
    try require(9, "there is a key and a password to look for", key.count >= 32 && password.count >= 32)
    let port = record["port"] as! Int, control = record["controlPort"] as! Int

    let api = "http://127.0.0.1:\(port)/api/listAni"
    let none = await status(api), wrong = await status(api, headers: ["api-key": String(repeating: "0", count: key.count)])
    let right = await status(api, headers: ["api-key": key])
    expect(9, "ani-rss refuses no key and a wrong key", none.code != 200 && wrong.code != 200 && right.code == 200,
           "none \(none), wrong \(wrong), right code \(right.code)")
    let rpc = "http://127.0.0.1:\(control)/transmission/rpc"
    let open = await status(rpc), guess = await status(rpc, headers: ["Authorization": "Basic " + Data("aroha:wrong".utf8).base64EncodedString()])
    expect(9, "the downloader refuses no password and a wrong one", open.http == 401 && guess.http == 401, "none \(open.http), wrong \(guess.http)")

    func holds(_ text: String) -> Bool { text.contains(key) || text.contains(password) }

    var logs: [URL] = []
    for case let file as URL in FileManager.default.enumerator(at: app.home, includingPropertiesForKeys: nil)?.allObjects ?? []
    where file.pathExtension == "log" || file.path.contains("/logs/") || file.path.contains("/Logs/") {
        if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { logs.append(file) }
    }
    let leaking = logs.filter { holds(String(decoding: (try? Data(contentsOf: $0)) ?? Data(), as: UTF8.self)) }
    say("     logs searched: \(logs.map(\.lastPathComponent).sorted())")
    expect(9, "no log file has the key or the password", !logs.isEmpty && leaking.isEmpty, "\(leaking.map(\.lastPathComponent))")

    try await app.openPage()
    var seen = app.pageText
    for call in ["aroha.service.status()", "aroha.service.files()", "aroha.service.call('listAni')", "aroha.service.call('torrentsInfos')",
                 "aroha.service.call('rssStatus')", "aroha.settings.get('folders')", "Object.entries(aroha.service).map(([k, v]) => k + v)"] {
        let answer = await app.script(call)
        expect(9, "the script gets an answer from \(call)", answer.hasPrefix("ok "), String(answer.prefix(200)))
        seen += answer
    }
    let config = await app.script("aroha.service.call('config')")
    seen += config
    expect(9, "the script may not read the settings", config.hasPrefix("no "), "answered")
    expect(9, "no value the script can see has the key or the password", !holds(seen))

    let commands = processes()
    let exposed = commands.filter { holds($0.command) }.map(\.pid)
    expect(9, "no process has them in its arguments", exposed.isEmpty, "processes \(exposed)")
}

@MainActor private func switchAndReinstall(_ app: App) async throws {
    let all = Set(try await app.subscriptions().compactMap { $0["id"] as? String })
    let videos = Set(app.downloaded().map(\.path))
    // Unsubscribing never takes the videos along, whatever a script asks for.
    // A part that repeats this step finds the first show unsubscribed already.
    var subscribed = try await app.subscription(first)
    if subscribed == nil { subscribed = try await app.subscriptions().first }
    let dropped = subscribed?["id"] as? String ?? ""
    try await app.openPage()
    let answer = await app.script("aroha.service.call('deleteAni', { query: { deleteFiles: true }, body: ['\(dropped)'] })")
    let remaining = Set(try await app.subscriptions().compactMap { $0["id"] as? String })
    expect(10, "unsubscribed with deleteFiles: true asked for", !dropped.isEmpty && remaining == all.subtracting([dropped]), "\(answer), \(remaining.count) left")
    await pause(3)
    expect(10, "the videos are still there", Set(app.downloaded().map(\.path)) == videos && !videos.isEmpty, "\(app.downloaded().count) of \(videos.count)")
    let ids = Set(try await app.subscriptions().compactMap { $0["id"] as? String })
    if !wanted.contains(8) { try app.plantForeign() }
    let files = Set(app.downloaded().map(\.path))
    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: app.root + "/" + path) }
    app.page?.disappear()

    let isUp = await app.restartModule()
    try require(10, "switched off and on: the programs stop and run again", isUp && app.healthy() == nil, app.healthy() ?? "\(app.service.status)")
    let after = Set(try await app.subscriptions().compactMap { $0["id"] as? String })
    expect(10, "switched on: the same subscriptions", after == ids, "\(after.count) of \(ids.count)")

    // Everything in the data folder and below the download folder, to say what the uninstall took.
    func everything() -> Set<String> {
        func list(_ folder: String, _ label: String, deep: Bool) -> [String] {
            let manager = FileManager.default
            let paths = deep ? (manager.enumerator(atPath: folder)?.allObjects as? [String] ?? []) : ((try? manager.contentsOfDirectory(atPath: folder)) ?? [])
            return paths.map { "\(label)/\($0)" }
        }
        return Set(list(app.root, "data", deep: false) + list(app.shows.path, "shows", deep: true))
    }
    let beforeUninstall = everything(), before = app.downloaded()
    try require(10, "uninstalled", app.host.uninstall(moduleId))
    let gone = await until(60, every: 500) { app.nothingRuns && !exists("jre") && !exists("app") }
    expect(10, "uninstall removes the programs", gone && !exists("dl") && !exists("logs"),
           "\(app.programs()), \((try? FileManager.default.contentsOfDirectory(atPath: app.root)) ?? [])")
    // Without the module the app lists no downloads, so the videos are looked at on the disk.
    let intact = before.filter { (try? AniRssDownload.hash(app.shows.appendingPathComponent($0.path))) == $0.sha256 }.count
    expect(10, "uninstall keeps subscriptions and shows", exists("ani-rss/ani.v2.json") && intact == files.count
           && !files.isEmpty, "\(intact) of \(files.count) videos")

    let afterUninstall = everything()
    say("     uninstall removed: \(beforeUninstall.subtracting(afterUninstall).sorted())")
    say("     uninstall kept: \(beforeUninstall.intersection(afterUninstall).sorted())")
    expect(10, "below the download folder only hidden folders went", beforeUninstall.subtracting(afterUninstall)
        .allSatisfy { !$0.hasPrefix("shows/") || $0.hasPrefix("shows/.aroha-") }, "\(beforeUninstall.subtracting(afterUninstall))")
    app.expectForeign(10, after: "uninstall")
    expect(10, "uninstall leaves no hidden folder among the shows", app.hidden(in: app.shows).isEmpty, "\(app.hidden(in: app.shows))")
    // The last run on a kept installation ends here: the reinstall is the complete run's, and the programs stay gone.
    if environment["E2E_LAST"] == "1" {
        say("     not installed again: the last run on this installation")
        return
    }
    try await setRate(0)
    try await app.install()
    try await app.openPage()
    try require(10, "installed again: 开始使用 is clicked", app.click(title: "开始使用"), app.problem)
    let isBack = await app.running(300)
    try require(10, "installed again: running", isBack && app.healthy() == nil, app.healthy() ?? "\(app.service.status)")
    let back = Set(try await app.subscriptions().compactMap { $0["id"] as? String })
    expect(10, "installed again: the subscriptions are there", back == ids, "\(back.count) of \(ids.count)")
    expect(10, "installed again: the shows are there", Set(app.downloaded().map(\.path)) == files)
    say("     refused requests of the module: \(Bridge.refused.withLock { $0 })")
    expect(10, "switched off at the end: nothing runs", await app.quit(), "\(app.programs())")
}
