import Foundation
import Observation
import ArohaCore
import ArohaPlayer

/// One downloaded (or downloading) movie / episode.
public struct DownloadRecord: Codable, Identifiable, Hashable {
    public enum State: String, Codable { case queued, downloading, paused, done, failed }
    public var ref: ItemRef
    public var id: String { ref.description }
    public var title: String
    public var subtitle: String?
    var fileName: String
    /// Folder the file lives in (the location setting when it started).
    var folder: String
    public var received: Int64 = 0
    public var total: Int64 = 0
    public var state: State = .queued
    public var error: String?
    var added = Date()
    public var item: MediaItem?

    public var fileURL: URL { URL(fileURLWithPath: folder).appendingPathComponent(fileName) }
    public var progress: Double { total > 0 ? min(1, Double(received) / Double(total)) : 0 }

    public var statusLine: String {
        let got = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
        let all = total > 0 ? ByteCountFormatter.string(fromByteCount: total, countStyle: .file) : "未知大小"
        switch state {
        case .done: return "已下载 · \(all)"
        case .downloading: return received == 0 ? "正在连接" : "下载中 \(Int(progress * 100))% · \(got) / \(all)"
        case .queued: return "等待中"
        case .paused: return "已暂停 · \(got) / \(all)"
        case .failed: return "失败：\(error ?? "未知错误")"
        }
    }
}

/// Offline downloads: what the item's source plays, fetched with `URLSession` download tasks (they copy files of a share
/// too), resumable (pause, app quit, network loss keep resume data). Index in the plugin data folder (`downloads.json`).
@MainActor @Observable
public final class DownloadsStore {
    public static let pluginId = "aroha.downloads"
    static let maxConcurrent = 2

    public private(set) var records: [DownloadRecord] = []
    /// Of a phone: whether downloads may use the cellular network. Counts for the next session.
    @ObservationIgnored public var allowsCellular = false
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
    @ObservationIgnored private var session: URLSession?
    @ObservationIgnored private let delegate = DownloadsSessionDelegate()
    @ObservationIgnored private var lastSave = Date.distantPast
    /// Resume data that is not written down, see `keepsOnDisk`.
    @ObservationIgnored private var held: [String: Data] = [:]

    @ObservationIgnored private let dataFolder: URL
    @ObservationIgnored private let folder: @MainActor () -> URL
    @ObservationIgnored private let client: @MainActor (String) -> (any MediaServerClient)?

    /// `folder`: where new downloads go. Each app has a `shared` one with its own.
    public init(dataFolder: URL = ArohaPaths.pluginData(DownloadsStore.pluginId), folder: @escaping @MainActor () -> URL,
                client: @escaping @MainActor (String) -> (any MediaServerClient)? = { ServerManager.shared.client($0) }) {
        self.dataFolder = dataFolder
        self.folder = folder
        self.client = client
    }

    /// What is on this device anyway needs no second copy.
    public func offers(_ item: MediaItem) -> Bool {
        !item.isLocalShow && client(item.ref.serverId)?.account.kind != .folder
    }

    private var indexURL: URL { dataFolder.appendingPathComponent("downloads.json") }
    private func resumeURL(_ id: String) -> URL {
        ArohaPaths.ensure(dataFolder.appendingPathComponent("resume", isDirectory: true))
            .appendingPathComponent(id.replacingOccurrences(of: "/", with: "_") + ".resume")
    }

    public var folderURL: URL { folder() }

    public func load() {
        guard !loaded else { return }
        loaded = true
        if let data = try? Data(contentsOf: indexURL), let list = try? JSONDecoder().decode([DownloadRecord].self, from: data) {
            records = list.map { r in
                var r = r
                #if os(iOS)
                // An update of the app moves its folders.
                r.folder = folderURL.path
                #endif
                // Interrupted by a quit: carry on from the resume data (or from scratch).
                if r.state == .downloading { r.state = .queued }
                if r.state == .done, !FileManager.default.fileExists(atPath: r.fileURL.path) { r.state = .failed; r.error = "文件已被移走或删除" }
                return r
            }
        }
    }

    private func save(force: Bool = true) {
        guard force || Date().timeIntervalSince(lastSave) > 2 else { return }
        lastSave = Date()
        if let data = try? JSONEncoder().encode(records) { try? data.write(to: indexURL, options: .atomic) }
    }

    public func record(_ ref: ItemRef) -> DownloadRecord? { records.first { $0.ref == ref } }

    /// The finished download of an item.
    public func file(of ref: ItemRef) -> URL? {
        guard let record = record(ref), record.state == .done, FileManager.default.fileExists(atPath: record.fileURL.path) else { return nil }
        return record.fileURL
    }

    /// The same film from its download. Only in place of what comes from the item's source: a share's file has an address on
    /// this device too, and so has a copy that a module already chose.
    public func local(_ request: PlaybackRequest) -> PlaybackRequest? {
        guard let item = request.item, request.url == request.source?.url, let file = file(of: item.ref) else { return nil }
        var r = request
        r.url = file
        r.headers = [:]
        Log.info("downloads", "playing local download for \(item.id)")
        return r
    }

    // MARK: Start / control

    public func enqueue(_ item: MediaItem) {
        load()
        if let r = record(item.ref), r.state != .failed { return }
        records.removeAll { $0.ref == item.ref }
        records.insert(DownloadRecord(ref: item.ref, title: Self.title(item), subtitle: Self.subtitle(item),
                                      fileName: Self.fileName(item, ext: Self.ext(item.container) ?? "mkv"),
                                      folder: folderURL.path, item: item), at: 0)
        save()
        pump()
    }

    /// Every episode of a season / series.
    public func enqueueAll(of item: MediaItem) async -> String {
        guard let client = self.client(item.ref.serverId) else { return "服务器未登录" }
        do {
            let eps = item.kind == .season
                ? try await client.episodes(seriesId: item.seriesId ?? item.parentId ?? "", seasonId: item.ref.itemId)
                : try await client.episodes(seriesId: item.ref.itemId, seasonId: nil)
            for e in eps { enqueue(e) }
            return "已加入下载：\(eps.count) 集"
        } catch {
            return error.localizedDescription
        }
    }

    public func pause(_ id: String) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        if let t = tasks.removeValue(forKey: id) { stop(t, id) }
        records[i].state = .paused
        save()
        pump()
    }

    public func resume(_ id: String) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        records[i].state = .queued
        records[i].error = nil
        save()
        pump()
    }

    /// Stops and forgets a download (file and partial data removed).
    public func delete(_ id: String) {
        tasks.removeValue(forKey: id)?.cancel()
        if let r = records.first(where: { $0.id == id }) {
            try? FileManager.default.removeItem(at: r.fileURL)
        }
        try? FileManager.default.removeItem(at: resumeURL(id))
        held[id] = nil
        records.removeAll { $0.id == id }
        save()
        pump()
    }

    /// Stops what runs, to be carried on by `startQueued`: the module was switched off, or a phone's app left. The task ends
    /// when the resume data is kept.
    @discardableResult
    public func suspendAll() -> Task<Void, Never> {
        let stops = tasks.map { id, task in stop(task, id) }
        tasks = [:]
        for i in records.indices where records[i].state == .downloading { records[i].state = .queued }
        if loaded { save() }
        session?.finishTasksAndInvalidate()
        session = nil
        return Task { for stop in stops { await stop.value } }
    }

    public func startQueued() {
        load()
        pump()
    }

    // MARK: Engine

    private func makeSession() -> URLSession {
        if let session { return session }
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 7 * 24 * 3600
        config.httpMaximumConnectionsPerHost = Self.maxConcurrent
        #if os(iOS)
        config.waitsForConnectivity = true
        config.allowsExpensiveNetworkAccess = allowsCellular
        #endif
        delegate.onProgress = { [weak self] id, received, total in
            Task { @MainActor in self?.progress(id, received, total) }
        }
        delegate.onFinish = { [weak self] id, error, resumeData in
            Task { @MainActor in self?.finished(id, error: error, resumeData: resumeData) }
        }
        let s = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        session = s
        return s
    }

    private func pump() {
        let running = records.filter { $0.state == .downloading }.count
        guard running < Self.maxConcurrent, let next = records.last(where: { $0.state == .queued }) else { return }
        start(next)
        if running + 1 < Self.maxConcurrent { pump() }
    }

    private func start(_ r: DownloadRecord) {
        guard let i = records.firstIndex(where: { $0.id == r.id }) else { return }
        records[i].state = .downloading
        let id = r.id
        let dest = r.fileURL
        try? FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        Task { @MainActor in
            do {
                let client = self.client(r.ref.serverId)
                if client?.account.kind.isLibrary != true, let data = takeResumeData(id) {
                    begin(id, makeSession().downloadTask(withResumeData: data), dest, nil)
                    Log.info("downloads", "resuming \(r.title)")
                    return
                }
                guard let client else { throw MediaServerError.notSignedIn }
                let item: MediaItem
                if let it = r.item { item = it } else { item = try await client.item(r.ref.itemId) }
                let source = try await client.playbackSource(for: item, startPosition: nil, audioStream: nil, subtitleStream: nil)
                guard tasks[id] == nil, let j = records.firstIndex(where: { $0.id == id }), records[j].state == .downloading else { return }
                let access = FilmAccess(source)
                // The login is not in it, so a library is always asked first.
                if let data = takeResumeData(id) {
                    begin(id, makeSession().downloadTask(withResumeData: data), dest, access)
                    Log.info("downloads", "resuming \(r.title)")
                    return
                }
                // The real container, now that the source says it.
                if let ext = Self.ext(source.item.container) ?? Self.ext(source.url.pathExtension), records[j].received == 0 {
                    records[j].fileName = Self.fileName(item, ext: ext)
                }
                var request = URLRequest(url: source.url)
                for (k, v) in source.headers { request.setValue(v, forHTTPHeaderField: k) }
                begin(id, makeSession().downloadTask(with: request), records[j].fileURL, access)
                Log.info("downloads", "started \(r.title)")
            } catch {
                finished(id, error: error.localizedDescription, resumeData: nil)
            }
        }
    }

    private func begin(_ id: String, _ task: URLSessionDownloadTask, _ destination: URL, _ access: FilmAccess?) {
        delegate.register(task, id: id, destination: destination, access: access)
        tasks[id] = task
        task.resume()
    }

    @discardableResult
    private func stop(_ task: URLSessionDownloadTask, _ id: String) -> Task<Void, Never> {
        let url = keepsOnDisk(id, task) ? resumeURL(id) : nil
        let (answer, continuation) = AsyncStream.makeStream(of: Data?.self)
        task.cancel(byProducingResumeData: {
            continuation.yield($0)
            continuation.finish()
        })
        return Task {
            for await case let data? in answer {
                if let url { try? data.write(to: url) } else { held[id] = data }
            }
        }
    }

    /// Resume data has the address in it. Where a library's server points to a cloud drive, that address opens the film for
    /// anyone, so it lasts only as long as the app runs.
    private func keepsOnDisk(_ id: String, _ task: URLSessionTask?) -> Bool {
        guard let ref = records.first(where: { $0.id == id })?.ref, !ref.isOnServer else { return true }
        guard let account = client(ref.serverId)?.account, let server = URL(string: account.url),
              let place = task?.currentRequest?.url else { return false }
        return FilmAccess.isSameServer(server, place)
    }

    private func takeResumeData(_ id: String) -> Data? {
        if let data = held.removeValue(forKey: id) { return data }
        let url = resumeURL(id)
        guard let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.removeItem(at: url)
        return data
    }

    private func progress(_ id: String, _ received: Int64, _ total: Int64) {
        guard let i = records.firstIndex(where: { $0.id == id }), records[i].state == .downloading else { return }
        records[i].received = received
        if total > 0 { records[i].total = total }
        save(force: false)
    }

    private func finished(_ id: String, error: String?, resumeData: Data?) {
        let task = tasks.removeValue(forKey: id)
        guard let i = records.firstIndex(where: { $0.id == id }) else { pump(); return }
        if records[i].state == .paused { pump(); return }  // paused by the user: the resume data is already saved
        if let error {
            if let resumeData {
                if keepsOnDisk(id, task) { try? resumeData.write(to: resumeURL(id)) } else { held[id] = resumeData }
            }
            records[i].state = .failed
            records[i].error = error
            Log.warn("downloads", "\(records[i].title): \(error)")
        } else {
            records[i].state = .done
            if let size = (try? FileManager.default.attributesOfItem(atPath: records[i].fileURL.path)[.size]) as? Int64 {
                records[i].received = size
                records[i].total = size
            }
            Log.info("downloads", "done \(records[i].title)")
        }
        save()
        pump()
    }

    // MARK: Names

    static func ext(_ container: String?) -> String? {
        guard let c = container?.split(separator: ",").first.map(String.init)?.lowercased(), !c.isEmpty, c.count <= 5 else { return nil }
        return c == "matroska" ? "mkv" : c
    }

    static func title(_ item: MediaItem) -> String {
        item.kind == .episode ? (item.seriesTitle ?? item.title) : item.title
    }

    static func subtitle(_ item: MediaItem) -> String? {
        guard item.kind == .episode else { return item.year.map(String.init) }
        return [item.episodeLabel, item.title].compactMap { $0 }.joined(separator: " · ")
    }

    static func fileName(_ item: MediaItem, ext: String) -> String {
        var base: String
        if item.kind == .episode {
            let s = String(format: "S%02dE%02d", item.parentIndex ?? 1, item.index ?? 0)
            base = "\(item.seriesTitle ?? "") - \(s) - \(item.title)"
        } else {
            base = item.year.map { "\(item.title) (\($0))" } ?? item.title
        }
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t")
        base = base.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = item.ref.itemId }
        return "\(base.prefix(180)) [\(item.ref.itemId.suffix(8))].\(ext)"
    }
}
