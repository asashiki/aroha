import Foundation
import Observation
import ArohaCore
import ArohaPluginSDK

/// One downloaded (or downloading) movie / episode.
struct DownloadRecord: Codable, Identifiable, Hashable {
    enum State: String, Codable { case queued, downloading, paused, done, failed }
    var ref: ItemRef
    var id: String { ref.description }
    var title: String
    var subtitle: String?
    var fileName: String
    /// Folder the file lives in (the location setting when it started).
    var folder: String
    var received: Int64 = 0
    var total: Int64 = 0
    var state: State = .queued
    var error: String?
    var added = Date()
    var item: MediaItem?

    var fileURL: URL { URL(fileURLWithPath: folder).appendingPathComponent(fileName) }
    var progress: Double { total > 0 ? min(1, Double(received) / Double(total)) : 0 }
}

/// Offline downloads: the server's playback URL + headers fetched with background-friendly `URLSession` download tasks,
/// resumable (pause, app quit, network loss keep resume data). Index in the plugin data folder (`downloads.json`).
@MainActor @Observable
final class DownloadsStore {
    static let pluginId = "aroha.downloads"
    static let shared = DownloadsStore()
    static let maxConcurrent = 2

    private(set) var records: [DownloadRecord] = []
    @ObservationIgnored private let settings = PluginSettings(pluginId: DownloadsStore.pluginId)
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
    @ObservationIgnored private var session: URLSession?
    @ObservationIgnored private let delegate = DownloadsSessionDelegate()
    @ObservationIgnored private var lastSave = Date.distantPast

    private init() {}

    private var dataFolder: URL { ArohaPaths.pluginData(Self.pluginId) }
    private var indexURL: URL { dataFolder.appendingPathComponent("downloads.json") }
    private func resumeURL(_ id: String) -> URL {
        ArohaPaths.ensure(dataFolder.appendingPathComponent("resume", isDirectory: true))
            .appendingPathComponent(id.replacingOccurrences(of: "/", with: "_") + ".resume")
    }

    /// Where new downloads go: `~/Movies/Aroha` (default) or the plugin's data folder.
    var location: String {
        get { settings.string("location") ?? "movies" }
        set { settings.set("location", newValue) }
    }

    var folderURL: URL {
        if location == "plugin" { return ArohaPaths.ensure(dataFolder.appendingPathComponent("Files", isDirectory: true)) }
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        return ArohaPaths.ensure(movies.appendingPathComponent("Aroha", isDirectory: true))
    }

    func load() {
        guard !loaded else { return }
        loaded = true
        if let data = try? Data(contentsOf: indexURL), let list = try? JSONDecoder().decode([DownloadRecord].self, from: data) {
            records = list.map { r in
                var r = r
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

    func record(_ ref: ItemRef) -> DownloadRecord? { records.first { $0.ref == ref } }

    // MARK: Start / control

    func enqueue(_ item: MediaItem) {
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
    func enqueueAll(of item: MediaItem) async -> String {
        guard let client = ServerManager.shared.client(item.ref.serverId) else { return "服务器未登录" }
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

    func pause(_ id: String) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        if let t = tasks.removeValue(forKey: id) {
            let url = resumeURL(id)
            t.cancel(byProducingResumeData: { data in if let data { try? data.write(to: url) } })
        }
        records[i].state = .paused
        save()
        pump()
    }

    func resume(_ id: String) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        records[i].state = .queued
        records[i].error = nil
        save()
        pump()
    }

    /// Stops and forgets a download (file and partial data removed).
    func delete(_ id: String) {
        tasks.removeValue(forKey: id)?.cancel()
        if let r = records.first(where: { $0.id == id }) {
            try? FileManager.default.removeItem(at: r.fileURL)
        }
        try? FileManager.default.removeItem(at: resumeURL(id))
        records.removeAll { $0.id == id }
        save()
        pump()
    }

    /// Plugin switched off: pause what runs (resume data kept), drop the session.
    func suspendAll() {
        for (id, t) in tasks {
            let url = resumeURL(id)
            t.cancel(byProducingResumeData: { data in if let data { try? data.write(to: url) } })
        }
        tasks = [:]
        // Carried on when the plugin is switched on again.
        for i in records.indices where records[i].state == .downloading { records[i].state = .queued }
        save()
        session?.finishTasksAndInvalidate()
        session = nil
    }

    func startQueued() {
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
        delegate.onProgress = { id, received, total in
            Task { @MainActor in DownloadsStore.shared.progress(id, received, total) }
        }
        delegate.onFinish = { id, error, resumeData in
            Task { @MainActor in DownloadsStore.shared.finished(id, error: error, resumeData: resumeData) }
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
        let resume = resumeURL(id)
        if let data = try? Data(contentsOf: resume) {
            try? FileManager.default.removeItem(at: resume)
            let t = makeSession().downloadTask(withResumeData: data)
            delegate.register(t, id: id, destination: dest)
            tasks[id] = t
            t.resume()
            Log.info("downloads", "resuming \(r.title)")
            return
        }
        Task { @MainActor in
            do {
                guard let client = ServerManager.shared.client(r.ref.serverId) else { throw MediaServerError.notSignedIn }
                let item: MediaItem
                if let it = r.item { item = it } else { item = try await client.item(r.ref.itemId) }
                let source = try await client.playbackSource(for: item, startPosition: nil, audioStream: nil, subtitleStream: nil)
                guard let j = records.firstIndex(where: { $0.id == id }), records[j].state == .downloading else { return }
                // The real container, now that the source says it.
                if let ext = Self.ext(source.item.container) ?? Self.ext(source.url.pathExtension), records[j].received == 0 {
                    records[j].fileName = Self.fileName(item, ext: ext)
                }
                var request = URLRequest(url: source.url)
                for (k, v) in source.headers { request.setValue(v, forHTTPHeaderField: k) }
                let t = makeSession().downloadTask(with: request)
                delegate.register(t, id: id, destination: records[j].fileURL)
                tasks[id] = t
                t.resume()
                Log.info("downloads", "started \(r.title)")
            } catch {
                finished(id, error: error.localizedDescription, resumeData: nil)
            }
        }
    }

    private func progress(_ id: String, _ received: Int64, _ total: Int64) {
        guard let i = records.firstIndex(where: { $0.id == id }), records[i].state == .downloading else { return }
        records[i].received = received
        if total > 0 { records[i].total = total }
        save(force: false)
    }

    private func finished(_ id: String, error: String?, resumeData: Data?) {
        tasks[id] = nil
        guard let i = records.firstIndex(where: { $0.id == id }) else { pump(); return }
        if records[i].state == .paused { pump(); return }  // paused by the user: the resume data is already saved
        if let error {
            if let resumeData { try? resumeData.write(to: resumeURL(id)) }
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
