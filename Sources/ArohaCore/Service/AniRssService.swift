#if os(macOS)
import Foundation
import Observation
import os

/// Installs, starts and watches ani-rss, which subscribes to shows, together with the downloader it uses. Or talks to an
/// ani-rss of the user's own, which is never started, stopped or changed from here.
///
/// Nothing is on disk until the user asks for it. What belongs to it lives in one folder, see `AniRssFiles`.
@MainActor @Observable
public final class AniRssService {
    public static let shared = AniRssService(.app)

    public enum State: String, Sendable { case none, installing, starting, running, failed }

    public struct Status: Equatable, Sendable {
        public var state = State.none
        /// Installed by Aroha.
        public var own = false
        /// MB. `done` < `total` together with `.failed`: the install did not finish.
        public var done = 0
        public var total = 0
        /// Why it failed.
        public var message: String?
        /// Something the user should know.
        public var notice: String?
        public init() {}
    }

    /// The window that asks for the address and the key.
    public struct ConnectPrompt: Identifiable, Equatable, Sendable {
        public let id = UUID()
        public var address: String
        /// What went wrong before, or what is still missing.
        public var message: String?
    }

    public private(set) var status = Status()
    public var prompt: ConnectPrompt?

    @ObservationIgnored private let options: AniRssOptions
    @ObservationIgnored private var files: AniRssFiles?
    @ObservationIgnored private var record = AniRssRecord()
    @ObservationIgnored private var lock: FileHandle?
    @ObservationIgnored private(set) var programs: AniRssPrograms?
    /// Set while requests may be sent.
    @ObservationIgnored private var client: AniRssClient?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var updating: Task<Void, Never>?
    @ObservationIgnored private var leaving: Task<Void, Never>?
    @ObservationIgnored private var ticks: Task<Void, Never>?
    @ObservationIgnored private var isAttached = false
    @ObservationIgnored private var wasAttached = false
    @ObservationIgnored private var lastCrash: ContinuousClock.Instant?
    /// Goes on by itself once the folder or the user's ani-rss is back.
    @ObservationIgnored private var isWaiting = false
    /// Only a new key helps.
    @ObservationIgnored private var needsKey = false
    /// The folder that the running programs use.
    @ObservationIgnored private var launched: URL?
    /// There was no room for downloads.
    @ObservationIgnored private var wasFull = false
    /// When the downloads were last looked at, see `tend`.
    @ObservationIgnored private var tended = ContinuousClock.now
    /// Those that had stopped then and were started again. `isBlocked`: that hasn't helped one of them.
    @ObservationIgnored private var started: Set<String> = []
    @ObservationIgnored private var isBlocked = false

    private enum Text {
        static let tunnel = "你开着网络加速工具，下载番剧会消耗它的流量。"
        static let key = "你的 ani-rss 不让连接了，请重新连接"
        static let away = "连不上你的 ani-rss，看看它是不是开着"
        static let blocked = "有几集存不进下载文件夹，过一会儿会再试"
    }

    public init(_ options: AniRssOptions) { self.options = options }

    // MARK: Module on and off

    /// The module was switched on.
    public func attach() {
        // It was only updated: everything still runs.
        if leaving != nil {
            leaving?.cancel()
            leaving = nil
            isAttached = true
            // Unless the folder was changed in between.
            guard let launched, launched != folder else { return }
            show(.starting)
            run { try await self.begin() }
            return
        }
        guard !isAttached else { return }
        isAttached = true
        do { try open(create: false) } catch { return fail(error) }
        // The page must not offer to install what is about to start.
        if record.address != nil { show(.starting) } else if record.isWanted { show(record.installed == nil ? .installing : .starting) } else { show(.none) }
        let delay = wasAttached ? .zero : options.startDelay
        wasAttached = true
        ticks = Task { [weak self] in
            while !Task.isCancelled {
                await self?.look()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        guard status.state != .none else { return }
        run {
            try await Task.sleep(for: delay)
            try await self.begin()
        }
    }

    /// The module was switched off, or is being replaced by a new version, which attaches at once.
    public func detach() {
        guard isAttached else { return }
        isAttached = false
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            leaving = nil
            rest()
            run(always: true) {
                await self.stop()
                self.show(.none)
            }
        }
    }

    private func rest() {
        ticks?.cancel()
        ticks = nil
        prompt = nil
    }

    /// The module was removed. The programs go; the subscriptions and the shows stay, for the day it comes back.
    public func uninstall() async {
        leaving?.cancel()
        leaving = nil
        isAttached = false
        rest()
        do { try open(create: false) } catch { return }
        guard let files else { return }
        do { try takeLock() } catch { return fail(error) }
        // Goes on when that can't be saved: on a full disk, removing it is what makes room.
        record.isWanted = false
        record.address = nil
        try? files.save(record)
        // At once, so that whatever comes next finds it gone. Only the programs take a moment.
        _ = options.keys.write(nil)
        options.folderChanged(nil)
        show(.none)
        await run(always: true) {
            await self.stopPrograms()
            // Whatever ran before may have given the lock back. What is in memory may not be on the disk.
            let record = self.record
            try self.takeLock()
            defer { self.lock = nil }
            self.record = record
            if !record.isWanted { self.show(.none) }
            self.record.installed = nil
            self.record.previous = nil
            try? files.save(self.record)
            // Unfinished downloads would lie there unseen for ever.
            let used: [String] = [self.folder.path]
            let folders = (used + record.earlier).map { URL(fileURLWithPath: $0, isDirectory: true) }
            let mark = record.ownsMark(AniRssSystem.hardwareID) ? record.mark : nil
            try await Task.detached {
                AniRssPrograms.stopLeftovers(files.root)
                if let mark { AniRssFiles.removeUnfinished(in: folders, mark) }
                try files.removePrograms()
            }.value
            try files.save(self.record)
        }.value
    }

    // MARK: From the page

    public func install() {
        guard status.state == .none || status.state == .failed else { return }
        do {
            try open(create: true)
            try change {
                $0.isWanted = true
                $0.address = nil
            }
        } catch { return fail(error) }
        show(record.installed == nil ? .installing : .starting)
        run { try await self.begin() }
    }

    /// Whatever helps: goes on installing, starts again, or asks for the key again.
    public func restart() {
        lastCrash = nil
        if let address = record.address {
            guard !needsKey else {
                prompt = ConnectPrompt(address: address, message: "密钥不对了，请重新填一次")
                return
            }
        } else if !record.isWanted {
            guard status.state == .failed else { return }
            // It couldn't be read, or not even that much could be saved.
            do { try open(create: false) } catch { return fail(error) }
            guard record.address != nil || record.isWanted else { return install() }
        }
        show(record.address == nil && record.installed == nil ? .installing : .starting)
        run { try await self.begin() }
    }

    /// Looks on this Mac, else asks.
    public func connect() async {
        guard !record.isWanted else { return }
        let (addresses, key) = AniRssSystem.ownInstallation(options.home)
        for address in addresses where await AniRssClient(address, key: nil, protocols: options.protocols).ping() {
            if let key, (try? await connect(address: address.absoluteString, key: key)) != nil { return }
            prompt = ConnectPrompt(address: address.absoluteString, message: "找到了 ani-rss，填一下它的密钥就好")
            return
        }
        prompt = ConnectPrompt(address: record.address ?? "", message: nil)
    }

    /// Asks once. The error is a sentence for the window.
    public func connect(address: String, key: String) async throws {
        guard let url = AniRssClient.address(address) else { throw AniRssProblem("地址要写成 http://192.168.1.5:7789 这样") }
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, AniRssClient.isKey(key) else { throw AniRssProblem("密钥不对，请重新复制一次") }
        let client = AniRssClient(url, key: key, protocols: options.protocols)
        guard await client.ping(timeout: 8) else { throw AniRssProblem("这个地址没有回应，看看 ani-rss 是不是开着") }
        do { try await client.check() } catch AniRssClient.Failure.forbidden {
            throw AniRssProblem("密钥不对，请重新复制一次")
        } catch { throw AniRssProblem("ani-rss 没有正常回应，稍后再试") }
        var problem: (any Error)?
        await run(always: true) {
            do {
                await self.stop()
                try self.open(create: true)
                try self.change { record in
                    guard self.options.keys.write(key) else { throw CocoaError(.fileWriteUnknown) }
                    record.address = url.absoluteString
                    record.isWanted = false
                }
                self.options.folderChanged(nil)
                self.prompt = nil
                self.show(.running)
                self.client = client
            } catch { problem = error }
        }.value
        if let problem { throw problem as? AniRssProblem ?? AniRssProblem("没能保存，看看磁盘是不是满了") }
    }

    public func openFolder() {
        guard status.own, FileManager.default.fileExists(atPath: folder.path) else { return }
        options.open(folder)
    }

    // MARK: Requests

    /// `data` of the answer as JSON. Only what `AniRssRequest` lets through.
    public func call(_ name: String, query: [String: String] = [:], body: Data? = nil, timeout: Double? = nil) async throws -> Data {
        let request = try AniRssRequest(name, query: query, body: body)
        guard status.state == .running, let client else { throw AniRssProblem("自动追番还没准备好") }
        if let programs, !programs.holds(record.port, "ani-rss") { throw AniRssProblem("没有收到回应，稍后再试") }
        // Once they are deleted, nothing tells any more where their episodes go.
        let seasons = name == "deleteAni" && status.own ? await seasons(of: request.body) : []
        do {
            let timeout = min(max(timeout ?? 30, 1), 180)
            guard !seasons.isEmpty else { return try await client.call(request, timeout: timeout) }
            // A task of its own: the module may be switched off or replaced once ani-rss has deleted the show, and its
            // downloads have to stop all the same.
            return try await Task {
                let answer = try await client.call(request, timeout: timeout)
                await stopDownloads(of: seasons)
                return answer
            }.value
        } catch AniRssClient.Failure.refused(let message) {
            throw AniRssProblem(message)
        } catch AniRssClient.Failure.forbidden {
            // Not one more request with this key.
            let problem = AniRssProblem(record.address == nil ? "自动追番出了点问题，请再试一次" : Text.key)
            if client == self.client {
                fail(problem)
                needsKey = record.address != nil
            }
            throw problem
        } catch AniRssClient.Failure.unreachable {
            if record.address != nil, await !client.ping(), client == self.client {
                fail(AniRssProblem(Text.away))
                isWaiting = true
            }
            throw AniRssProblem("没有收到回应，稍后再试")
        }
    }

    private func subscriptions() async throws -> [ShowDownload.Subscription] {
        guard let client else { throw AniRssClient.Failure.unreachable }
        return ShowDownload.Subscription.all(try await client.call(try AniRssRequest("listAni", query: [:], body: nil)))
    }

    private func seasons(of ids: Data?) async -> Set<String> {
        let ids = ids.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [Any] }?.compactMap { $0 as? String } ?? []
        guard !ids.isEmpty else { return [] }
        do { return Set(try await subscriptions().filter { ids.contains($0.id) }.map(\.folder)) } catch {
            Log.warn("ani-rss", "downloads of a deleted show go on: \(error)")
            return []
        }
    }

    /// ani-rss leaves the downloads of a deleted show running.
    private func stopDownloads(of seasons: Set<String>) async {
        _ = await dropUnfinished(of: seasons)
        // Once more at least: ani-rss may have been about to hand over another one. A check of a large file takes minutes.
        Task {
            for _ in 0..<60 {
                try? await Task.sleep(for: .seconds(10))
                guard await dropUnfinished(of: seasons) else { return }
            }
        }
    }

    /// true: it has to be done again, because one is still being checked or nobody answered.
    private func dropUnfinished(of seasons: Set<String>) async -> Bool {
        guard status.own, let mark = record.mark else { return false }
        // They start again after a crash or for another folder.
        guard let downloader, let folder = launched else { return true }
        do {
            let items = try await downloader.items().filter { seasons.contains($0.season) }
            guard !items.isEmpty else { return false }
            // Asked after the tasks: whatever a new subscription to the same show has begun since is not among them.
            let gone = seasons.subtracting(try await subscriptions().map(\.folder))
            for item in AniRssDownloader.unfinished(items, of: gone) {
                try await downloader.drop(item.hash)
                await Task.detached { AniRssFiles.removeUnfinished(item.hash, in: folder, mark) }.value
            }
            return items.contains { $0.isChecking && gone.contains($0.season) }
        } catch {
            Log.warn("ani-rss", "downloads of a deleted show can't be stopped: \(error)")
            return true
        }
    }

    // MARK: Downloads

    private struct Move { var completed: Int64; var isQueued: Bool; var since: ContinuousClock.Instant }
    /// When each download last got anywhere.
    @ObservationIgnored private var moves: [String: Move] = [:]

    /// What is being downloaded now. `names`: by folder, for shows that ani-rss names differently or not at all any more.
    public func downloads(names: [String: ShowDownload.Name]) async throws -> [ShowDownload] {
        let tasks = ShowDownload.Task.unfinished(try await call("torrentsInfos")), now = ContinuousClock.now
        moves = Dictionary(tasks.map { task in
            let last = moves[task.hash], isSame = last?.completed == task.completed && last?.isQueued == task.isQueued
            return (task.hash, Move(completed: task.completed, isQueued: task.isQueued, since: isSame ? last?.since ?? now : now))
        }) { $1 }
        let isKnown = tasks.allSatisfy { names[$0.folder]?.title.isEmpty == false }
        let rows = ShowDownload.rows(tasks, names: names, subscriptions: isKnown ? [] : try await subscriptions())
        return rows.map { row in
            var row = row
            row.isIdle = !row.isQueued && moves[row.id].map { $0.since.duration(to: now) > .seconds(600) } ?? false
            return row
        }
    }

    // MARK: Folder

    /// Where the shows go.
    public var folder: URL { record.folder.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? options.shows }

    /// From now on. What is finished stays where it is, what isn't goes along.
    public func setFolder(_ url: URL) {
        guard record.isWanted, url.standardizedFileURL != folder.standardizedFileURL else { return }
        let shows = options.shows, new = url.standardizedFileURL == shows.standardizedFileURL ? shows.path : url.path
        do {
            try change { record in
                let left: String = record.folder ?? shows.path
                record.earlier = (record.earlier + [left]).filter { $0 != new }
                record.folder = new == shows.path ? nil : new
            }
        } catch { return fail(error) }
        options.folderChanged(folder)
        // Switched off, or not there yet: it counts from the next start.
        guard isAttached, status.state != .installing else { return }
        show(.starting)
        run { try await self.begin() }
    }

    /// A finished one is among the shows and has no files with the unfinished ones any more.
    private func isMoved(_ item: AniRssDownloader.Item, in folder: URL) -> Bool {
        item.progress == 1 && !item.isChecking && !AniRssFiles.hasFiles(item.hash, in: AniRssFiles.unfinished(in: folder, record.mark ?? ""))
    }

    /// At every start, before ani-rss runs. All else the downloader does itself: it reads what is there of an unfinished
    /// one, fetches the rest, moves it to its folder, never replaces a file there, and gives its own another name when one
    /// is taken.
    private func collect(_ items: [AniRssDownloader.Item], _ downloader: AniRssDownloader, _ files: AniRssFiles, in folder: URL) async throws {
        // Another folder may have been chosen in between. Then the next start does this.
        try Task.checkCancellation()
        let names = files.names()
        var lost: Set<String> = []
        for item in items {
            if isMoved(item, in: folder), item.isStuck {
                // Someone replaced or deleted the file, or its disk is away. That is no reason to fetch it again.
                files.settle(item.hash)
                try await downloader.drop(item.hash)
            } else if !item.isNameable(names, reserve: reserve) {
                lost.insert(item.hash)
            }
        }
        // First the notes: killed in between, the next start finds these again.
        files.forget(files.notes { lost.contains(AniRssFiles.hash($0)) })
        for hash in lost { try await downloader.drop(hash) }
        // The downloader has started all of them.
        (tended, started, isBlocked, wasFull) = (.now, [], false, false)
    }

    /// Until the next look, and a little more.
    private var reserve: Double { options.renewal / .seconds(1) + 300 }

    /// What goes wrong with downloads while all runs. This is the only request to the downloader that comes again and again:
    /// one every 45 minutes, and one when a full disk has room again.
    ///
    /// One that couldn't be written, or not moved to the shows, has stopped and doesn't go on by itself. And ani-rss knows
    /// the name of an episode for an hour only: a link that nobody has sent the content of by then would become a file
    /// without a number, so it is handed over again in time.
    private func tend(_ files: AniRssFiles, in folder: URL) async {
        // Without an answer the next minute is soon enough.
        guard let downloader, let items = try? await downloader.items().filter({ !isMoved($0, in: folder) }) else { return }
        let stopped = Set(items.filter(\.isStuck).map(\.hash))
        do {
            for hash in stopped { try await downloader.start(hash) }
        } catch { return Log.warn("ani-rss", "stopped downloads can't go on: \(error)") }
        isBlocked = !started.isDisjoint(with: stopped)
        (tended, started, wasFull) = (.now, stopped, false)

        let names = files.names(), lost = Set(items.filter { !$0.isNameable(names, reserve: reserve) }.map(\.hash))
        let notes = files.notes { lost.contains(AniRssFiles.hash($0)) }, ended = files.ended(notes)
        do {
            if !ended.isEmpty { _ = try await call("batchEnable", query: ["value": "true"], body: try JSONEncoder().encode(ended)) }
            files.forget(notes, isRunning: true)
            for hash in lost { try await downloader.drop(hash) }
        } catch { Log.warn("ani-rss", "downloads can't be handed over again: \(error)") }
    }

    /// nil: it doesn't run, or another program answers on its port.
    private var downloader: AniRssDownloader? {
        guard let programs, programs.holds(record.controlPort, "downloader") else { return nil }
        return AniRssDownloader(port: record.controlPort, password: record.password)
    }

    // MARK: Showing

    /// Takes numbers and messages with it: each state starts clean.
    private func show(_ state: State) {
        var next = Status()
        next.state = state
        next.own = record.isWanted && record.address == nil
        next.notice = status.state == state ? status.notice : nil
        if state == .installing {
            next.total = Self.megabytes(options.java.size + options.jar.size)
            if let files { next.done = Self.megabytes(PinnedDownload.present(options.java, in: files.downloads) + PinnedDownload.present(options.jar, in: files.downloads)) }
        }
        if state != .running { client = nil }
        needsKey = false
        isWaiting = false
        if status != next { status = next }
        if state == .none || state == .running { Task { await look() } }
    }

    private func fail(_ error: any Error) {
        client = nil
        isWaiting = false
        if !(error is AniRssProblem) { Log.error("ani-rss", "\(error)") }
        var next = status
        next.own = record.isWanted && record.address == nil
        // Kept apart from an install that didn't finish.
        if next.state != .installing { (next.done, next.total) = (0, 0) }
        next.state = .failed
        next.message = (error as? AniRssProblem)?.errorDescription ?? "出了点问题，请再试一次"
        next.notice = nil
        status = next
    }

    nonisolated private static func megabytes(_ bytes: Int64) -> Int { Int((Double(bytes) / 1_000_000).rounded()) }

    /// Once a minute, and whenever the state changes.
    private func look() async {
        guard isAttached else { return }
        let isOwn = record.address == nil, folder = folder
        switch status.state {
        case .none:
            let notice = AniRssSystem.usesTunnel() ? Text.tunnel : nil
            if status.notice != notice { status.notice = notice }
        case .running where isOwn:
            if let problem = AniRssFiles.problem(with: folder, canCreate: record.folder == nil) {
                run {
                    await self.stop()
                    self.fail(problem)
                    self.isWaiting = true
                }
                return
            }
            let measure = options.space
            let space = await Task.detached { measure(folder) }.value
            guard status.state == .running else { return }
            if let space, space < 1_000_000_000 { wasFull = true }
            let hasRoom = wasFull && space ?? 0 > 2_000_000_000
            if let files, hasRoom || tended.duration(to: .now) >= options.renewal {
                await tend(files, in: folder)
                guard status.state == .running else { return }
            }
            let isLow = space ?? .max < 10_000_000_000
            let notice = isLow ? "磁盘只剩\(AniRssSystem.gigabytes(space ?? 0))，快放不下了。" : isBlocked ? Text.blocked : nil
            if status.notice != notice { status.notice = notice }
        case .failed where isWaiting:
            if isOwn {
                guard AniRssFiles.problem(with: folder, canCreate: record.folder == nil) == nil else { return }
            } else {
                // Needs no key, so it can't lock anyone out.
                guard let address = record.address.flatMap(URL.init(string:)),
                      await AniRssClient(address, key: nil, protocols: options.protocols).ping(), isWaiting else { return }
            }
            restart()
        default: break
        }
    }

    // MARK: Work

    /// One thing at a time: a new one cancels the one before and waits until that has ended. `always`: also when a third
    /// one has already taken its place.
    @discardableResult
    private func run(always: Bool = false, _ work: @escaping @MainActor () async throws -> Void) -> Task<Void, Never> {
        updating?.cancel()
        updating = nil
        let before = job
        before?.cancel()
        let task = Task {
            await before?.value
            guard always || !Task.isCancelled else { return }
            do { try await work() } catch {
                if !Task.isCancelled { fail(error) }
            }
        }
        job = task
        return task
    }

    private func open(create: Bool) throws {
        if files == nil {
            guard create || FileManager.default.fileExists(atPath: options.root.path) else { return }
            files = try AniRssFiles(options.root)
        }
        // With the lock, what is in memory is newer.
        if lock == nil { read() }
        if record.isWanted { options.folderChanged(folder) }
    }

    private func read() {
        guard let files else { return }
        record = files.load()
        if record.folder == options.shows.path { record.folder = nil }
    }

    /// Nothing is changed without it. Another Aroha may have changed something before.
    private func takeLock() throws {
        guard lock == nil, let files else { return }
        lock = files.lock()
        guard lock != nil else { throw AniRssProblem("另一个 Aroha 正在用自动追番，先退出那一个") }
        read()
    }

    private func change(_ edit: (inout AniRssRecord) throws -> Void) throws {
        let wasFree = lock == nil
        try takeLock()
        defer { if wasFree { lock = nil } }
        var new = record
        try edit(&new)
        try files?.save(new)
        record = new
    }

    /// Whatever the record says should be there.
    private func begin() async throws {
        if let address = record.address { return await reach(address) }
        guard record.isWanted, let files else { return show(.none) }
        try takeLock()
        // Connected or removed there.
        if let address = record.address {
            options.folderChanged(nil)
            return await reach(address)
        }
        guard record.isWanted else {
            lock = nil
            return show(.none)
        }
        options.folderChanged(folder)
        await stopPrograms()
        await Task.detached { _ = AniRssPrograms.stopLeftovers(files.root) }.value

        if let previous = record.previous {
            // Aroha ended before the new version had proven itself.
            if files.hasBackup { try await Task.detached { try files.restore() }.value }
            record.installed = previous
            record.previous = nil
            try files.save(record)
        }
        files.dropBackup()
        let current = AniRssRecord.Programs(java: options.java.sha256, jar: options.jar.sha256)
        if record.installed == nil || !files.hasPrograms {
            record.installed = nil
            show(.installing)
            let (java, jar) = try await fetch(files, having: nil, isQuiet: false)
            try await files.install(java: java, jar: jar)
            record.installed = current
            try files.save(record)
            files.dropDownloads()
        }
        guard try canStart() else { return }
        guard let old = record.installed, old != current, !record.rejected.contains(current) else { return try await start(files) }
        if let (java, jar) = await prepare(files, from: old, to: current) { return try await update(files, from: old, to: current, java: java, jar: jar) }
        try Task.checkCancellation()
        try await start(files)
        // Fetched while the old version works, put in place at the next launch: nothing is interrupted.
        updating = Task { _ = try? await self.fetch(files, having: old, isQuiet: true) }
    }

    private func reach(_ address: String) async {
        await stop()
        guard let url = URL(string: address) else { return }
        let client = AniRssClient(url, key: options.keys.read(), protocols: options.protocols)
        do {
            guard client.key != nil else { throw AniRssClient.Failure.forbidden }
            try await client.check()
            show(.running)
            self.client = client
        } catch AniRssClient.Failure.forbidden {
            fail(AniRssProblem(Text.key))
            needsKey = true
        } catch {
            guard !Task.isCancelled else { return }
            fail(AniRssProblem(Text.away))
            isWaiting = true
        }
    }

    /// What differs from `have`, checked. nil: nothing new.
    private func fetch(_ files: AniRssFiles, having have: AniRssRecord.Programs?, isQuiet: Bool) async throws -> (java: URL?, jar: URL?) {
        let isThere = [(options.java, have?.java), (options.jar, have?.jar)].allSatisfy { $0.sha256 == $1 || PinnedDownload.isFetched($0, in: files.downloads) }
        if !isThere {
            let measure = options.space
            let space = await Task.detached { measure(files.root) }.value
            guard space ?? .max >= 2_000_000_000 else { throw AniRssProblem("磁盘空间不够，至少要空出 2 GB") }
        }
        let shown = OSAllocatedUnfairLock(initialState: -1)
        /// `rest`: what is there of the other file.
        func get(_ package: PinnedFile, rest: Int64) async throws -> URL {
            try await PinnedDownload.fetch(package, into: files.downloads, stall: options.stall, protocols: options.protocols) { bytes in
                let done = Self.megabytes(bytes + rest)
                guard !isQuiet, shown.withLock({ last in
                    defer { last = done }
                    return last != done
                }) else { return }
                Task { @MainActor [weak self] in
                    if let self, status.state == .installing, status.done != done { status.done = done }
                }
            }
        }
        let java = have?.java == options.java.sha256 ? nil
            : try await get(options.java, rest: PinnedDownload.present(options.jar, in: files.downloads))
        let jar = have?.jar == options.jar.sha256 ? nil : try await get(options.jar, rest: options.java.size)
        if !isQuiet { status.done = status.total }
        return (java, jar)
    }

    /// false: it goes on by itself once the folder is back.
    private func canStart() throws -> Bool {
        guard FileManager.default.isExecutableFile(atPath: options.helper.path) else { throw AniRssProblem("Aroha 缺了一部分，请重新下载安装") }
        guard let problem = AniRssFiles.problem(with: folder, canCreate: record.folder == nil) else { return true }
        fail(problem)
        isWaiting = true
        return false
    }

    private func start(_ files: AniRssFiles) async throws {
        show(.starting)
        for attempt in 1...2 {
            do {
                try await launch(files)
                return show(.running)
            } catch {
                await stopPrograms()
                try Task.checkCancellation()
                Log.warn("ani-rss", "start \(attempt) failed: \(error.localizedDescription)")
                // Once more: something may have taken a port in between.
                if attempt == 2 { throw error }
            }
        }
    }

    private func launch(_ files: AniRssFiles) async throws {
        AniRssPrograms.choosePorts(&record)
        // New ones each time: whoever caught the last ones has nothing.
        record.key = AniRssRecord.random(32)
        record.password = AniRssRecord.random(24)
        let mark = record.claimMark(AniRssSystem.hardwareID), marker = "." + AniRssRecord.random(8)
        try files.save(record)
        files.forgetLostTasks()
        let folder = folder, earlier = record.earlier, used = record.used
        let count = try files.configure(record, folder: folder, proxy: options.proxy(), isLoopbackOnly: options.isLoopbackOnly)
        try await Task.detached { try files.bringUnfinished(to: folder, earlier: earlier, used: used, mark, marker: marker) }.value
        // Saved before anything there is removed: from now on the files in the new folder are the ones that count.
        record.used = folder.path
        try files.save(record)
        try await Task.detached { try files.redirect(to: folder, from: earlier) }.value
        let done = await Task.detached { files.removeEarlier(earlier, than: folder, mark, marker: marker) }.value
        let programs = try AniRssPrograms(root: files.root, helper: options.helper, port: record.port)
        self.programs = programs
        launched = folder
        let client = AniRssClient(URL(string: "http://127.0.0.1:\(record.port)")!, key: record.key)
        let start = ContinuousClock.now
        /// Asks only once the program started here holds the port.
        func wait(for name: String, on port: Int, _ isReady: () async -> Bool) async throws {
            while true {
                let isOurs = programs.holds(port, name)
                if isOurs, await isReady() { return }
                // ani-rss ends when its port is taken. The downloader goes on without one.
                let isTaken = !isOurs && name == "downloader" && start.duration(to: .now) > .seconds(5)
                    && !AniRssPrograms.isFree(port, isPeer: false) && !programs.holds(port, name)
                guard !programs.hasExited, !isTaken else { throw AniRssProblem("自动追番没能启动，请再试一次") }
                guard start.duration(to: .now) < options.patience else { throw AniRssProblem("启动花了太久，请再试一次") }
                try await Task.sleep(for: .milliseconds(200))
            }
        }
        let downloader = AniRssDownloader(port: record.controlPort, password: record.password)
        var items: [AniRssDownloader.Item] = [], tasks = AniRssReadiness(count: files.tasks.count), isWhole = false
        try await wait(for: "downloader", on: record.controlPort) {
            let found = try? await downloader.items()
            let verdict = tasks.hear(found.map { .count($0.count) } ?? .none)
            guard let found, verdict != .wait else { return false }
            items = found
            isWhole = verdict == .loaded
            return true
        }
        if !isWhole {
            Log.warn("ani-rss", "the downloader does not load all its tasks")
            files.dropUnread(loaded: Set(items.map(\.hash)))
        }
        try await collect(items, downloader, files, in: folder)
        record.earlier.removeAll(where: done.contains)
        try files.save(record)
        // Not before: it sends the downloader's password, and gives up for 15 minutes when nobody answers.
        programs.goOn()
        var readiness = AniRssReadiness(count: count)
        try await wait(for: "ani-rss", on: record.port) {
            var answer = AniRssReadiness.Answer.none
            do {
                let found = try await client.check()
                // None at all looks the same before and after loading. What tells is the list it writes then.
                answer = files.hasList ? .count(found) : .refused
            } catch AniRssClient.Failure.refused { answer = .refused } catch {}
            let verdict = readiness.hear(answer)
            guard verdict != .wait else { return false }
            if verdict == .different { Log.warn("ani-rss", "it does not show the \(count) subscriptions on the disk") }
            files.keepList(isLoaded: verdict == .loaded)
            return true
        }
        guard !programs.hasExited else { throw AniRssProblem("自动追番没能启动，请再试一次") }
        self.client = client
        Task { [weak self] in
            for await name in programs.exits {
                self?.crashed(programs, name)
                break
            }
        }
    }

    private func crashed(_ programs: AniRssPrograms, _ name: String) {
        guard programs === self.programs, let files else { return }
        Log.warn("ani-rss", "\(name) ended unexpectedly")
        let isRepeated = lastCrash.map { $0.duration(to: .now) < .seconds(600) } ?? false
        lastCrash = .now
        show(.starting)
        run {
            await self.stopPrograms()
            guard !isRepeated else { throw AniRssProblem("自动追番意外停止了") }
            guard try self.canStart() else { return }
            try await self.start(files)
        }
    }

    /// The new version, checked, and a way back. nil: it isn't there yet, or something went wrong; then nothing has changed.
    private func prepare(_ files: AniRssFiles, from old: AniRssRecord.Programs, to new: AniRssRecord.Programs) async -> (java: URL?, jar: URL?)? {
        do {
            let java = old.java == new.java ? nil : try await PinnedDownload.fetched(options.java, in: files.downloads)
            let jar = old.jar == new.jar ? nil : try await PinnedDownload.fetched(options.jar, in: files.downloads)
            guard old.java == new.java || java != nil, old.jar == new.jar || jar != nil else { return nil }
            try await Task.detached { try files.backUp() }.value
            record.previous = old
            record.installed = new
            try files.save(record)
            return (java, jar)
        } catch {
            Log.warn("ani-rss", "the new version has to wait: \(error)")
            record.previous = nil
            record.installed = old
            files.dropBackup()
            return nil
        }
    }

    /// Tries a new version. If it doesn't start, the old one comes back, together with the subscriptions as they were.
    private func update(_ files: AniRssFiles, from old: AniRssRecord.Programs, to new: AniRssRecord.Programs, java: URL?, jar: URL?) async throws {
        var isInPlace = false
        do {
            try await files.install(java: java, jar: jar)
            isInPlace = true
            try await start(files)
        } catch {
            // Aroha is leaving. The next launch takes it back and tries again.
            try Task.checkCancellation()
            Log.warn("ani-rss", "the new version doesn't start, going back")
            try await Task.detached { try files.restore() }.value
            record.installed = old
            record.previous = nil
            try files.save(record)
            try await start(files)
            // Only now is it clear that the new version was the reason, unless it never got there.
            if isInPlace { record.rejected.append(new) }
        }
        record.previous = nil
        try? files.save(record)
        files.dropBackup()
        files.dropDownloads()
    }

    private func stopPrograms() async {
        // Forgotten first, so that their end is not taken for a crash.
        let running = programs
        programs = nil
        launched = nil
        await running?.stop()
    }

    private func stop() async {
        client = nil
        await stopPrograms()
        lock = nil
    }
}
#endif
