import Foundation
import ArohaKit
import SwiftUI
import EmbyKit

/// Library state for the thinnest M1 path: 首页 → 详情 → 播放. Always draws the SQLite snapshot first,
/// then refreshes in the background — a cold start without network still shows 继续观看 instantly.
@MainActor
final class LibraryModel: ObservableObject {
    @Published var server: EmbyServer?
    @Published var home = HomeSnapshot()
    @Published var refreshing = false
    @Published var offline = false
    @Published var lastError: String?
    @Published var detail: SeriesDetail? { didSet { if detail == nil { wantedSeries = nil } } }
    private var wantedSeries: String?
    @Published var library: LibraryPage? { didSet { if library?.view.Id != oldValue?.view.Id { wantedSeries = nil } } }

    /// One step back: a shown or still-loading detail first, then the library page.
    func goBack() {
        if detail != nil || wantedSeries != nil { detail = nil; wantedSeries = nil } else { library = nil }
    }
    @Published var detailLoading = false
    @Published var hovered: EmbyItem?
    @Published var showLogin = false
    @Published var searchText = ""
    @Published var searchHits: [SearchHit]? = nil      // nil = not searching
    @Published var searching = false
    private var pendingOpen: EmbyItem?
    private var searchTask: Task<Void, Never>?

    struct SearchHit: Identifiable { let server: EmbyServer; let item: EmbyItem; var id: String { server.id + "/" + item.Id } }
    var servers: [EmbyServer] { ServerRegistry.shared.servers }

    /// Searches every connected server at once; a server that is slow or offline just contributes nothing.
    func search(_ term: String) {
        searchTask?.cancel()
        let t = term.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { searchHits = nil; searching = false; return }
        searching = true
        let list = servers, cur = client
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)   // debounce typing
            if Task.isCancelled { return }
            let hits = await withTaskGroup(of: [SearchHit].self) { g -> [SearchHit] in
                for s in list {
                    g.addTask {
                        let c: EmbyClient?
                        if let cur, cur.server.id == s.id { c = cur }
                        else if case .ok(let x) = ServerRegistry.shared.client(for: s, timeout: 2) { c = x } else { c = nil }
                        guard let c, let items = try? await c.search(t) else { return [] }
                        return items.map { SearchHit(server: s, item: $0) }
                    }
                }
                var all: [SearchHit] = []
                for await h in g { all += h }
                return all
            }
            if Task.isCancelled { return }
            // current server first; inside a server keep Emby's own relevance order
            let cur = self.server?.id
            self.searchHits = hits.enumerated().sorted { ($0.element.server.id == cur ? 0 : 1, $0.offset) < ($1.element.server.id == cur ? 0 : 1, $1.offset) }.map(\.element)
            self.searching = false
        }
    }

    func clearSearch() { searchTask?.cancel(); searchText = ""; searchHits = nil; searching = false }

    func openHit(_ h: SearchHit) {
        if h.server.id == server?.id { open(h.item) } else { pendingOpen = h.item; select(h.server) }
    }

    private(set) var client: EmbyClient?
    var store: LibraryStore? { server.map { ServerRegistry.shared.store(for: $0) } }
    var onPlay: ((EmbyItem) -> Void)?

    init() {
        if let s = ServerRegistry.shared.servers.first { select(s) }
    }

    func select(_ s: EmbyServer) {
        server = s
        client = nil
        // 1) draw the local snapshot immediately (no token, no network)
        home = ServerRegistry.shared.store(for: s).get("home", as: HomeSnapshot.self) ?? HomeSnapshot()
        detail = nil; library = nil; searchHits = nil; searchText = ""
        // 2) fetch the token off the main thread, then refresh in the background
        Task.detached {
            var st = ServerRegistry.shared.client(for: s)
            if case .waitingForPermission = st {
                await MainActor.run { self.offline = true; self.lastError = "等待钥匙串授权（请在弹窗中选择「始终允许」）" }
                st = ServerRegistry.shared.client(for: s, timeout: 600)
            }
            let state = st
            await MainActor.run {
                guard self.server?.id == s.id else { return }
                switch state {
                case .ok(let c):
                    self.client = c; self.lastError = nil; self.refresh()
                    if let p = self.pendingOpen { self.pendingOpen = nil; self.open(p) }
                case .missing: self.offline = true; self.lastError = "钥匙串里没有可用的令牌，请重新登录"
                case .waitingForPermission: self.offline = true; self.lastError = "钥匙串授权超时，请重新登录"
                }
                Log.info("[aroha.lib] token for \(s.name): \(self.client == nil ? "unavailable" : "ok")")
            }
        }
    }

    func refresh() {
        guard let c = client, let st = store, !refreshing else { return }
        refreshing = true
        Task {
            do {
                let h = try await c.home()
                st.put("home", h)
                self.home = h; self.offline = false; self.lastError = nil
                await self.flushPending(c, st)
                await Self.prefetch(h, client: c)
            } catch {
                self.offline = true
                self.lastError = error.localizedDescription
                Log.info("[aroha.lib] refresh failed: \(error.localizedDescription)")
            }
            self.refreshing = false
        }
    }

    /// Warm the disk image cache for everything on the home screen (4 at a time), so the next cold or
    /// offline start draws real artwork immediately.
    nonisolated static func prefetch(_ h: HomeSnapshot, client: EmbyClient) async {
        var refs: [ImageRef] = []
        for it in h.resume { refs += [it.still(), it.backdrop(780), it.poster()].compactMap { $0 } }
        for it in h.latest { refs += [it.poster(), it.backdrop(780)].compactMap { $0 } }
        let todo = refs.filter { ImageCache.shared.cached($0) == nil }
        await withTaskGroup(of: Void.self) { g in
            var i = 0
            for r in todo {
                if i >= 4 { await g.next() } else { i += 1 }
                g.addTask { _ = await ImageCache.shared.load(r, client: client) }
            }
        }
    }

    func flushPending(_ c: EmbyClient, _ st: LibraryStore) async {
        for p in st.pending() {
            if await c.report(p.kind, itemId: p.itemId, ticks: p.ticks, playSession: p.session) { st.removePending(p.id) } else { break }
        }
    }

    func login(url: String, user: String, password: String) async -> String? {
        do {
            let (s, token) = try await EmbyClient.login(url: url, user: user, password: password)
            try await Task.detached { try ServerRegistry.shared.add(s, token: token) }.value
            select(ServerRegistry.shared.servers.first ?? s)
            showLogin = false
            return nil
        } catch { return error.localizedDescription }
    }

    /// `aroha emby import <file>`: the App reads {url, token, user} from a local 0600 file itself,
    /// so the token never travels through CLI arguments, logs or output.
    func importServer(file: String) async -> String? {
        guard let d = FileManager.default.contents(atPath: file),
              let j = try? JSONSerialization.jsonObject(with: d) else { return "读不到 \(file)" }
        let o = (j as? [[String: Any]])?.first ?? (j as? [String: Any]) ?? [:]
        guard let url = o["url"] as? String, let tok = o["token"] as? String, let uid = o["user"] as? String else { return "文件里缺少 url / token / user" }
        do {
            let s = try await EmbyClient.adopt(url: url, token: tok, userId: uid)
            try await Task.detached { try ServerRegistry.shared.add(s, token: tok) }.value
            select(ServerRegistry.shared.servers.first ?? s)
            return nil
        } catch { return error.localizedDescription }
    }

    func logout() {
        guard let s = server else { return }
        ServerRegistry.shared.remove(s)
        server = nil; client = nil; home = HomeSnapshot(); detail = nil; library = nil
        if let n = ServerRegistry.shared.servers.first { select(n) }
    }

    func open(_ item: EmbyItem) {
        if item.isPlayable && !item.isEpisode { onPlay?(item); return }   // movies / videos play directly
        let sid = item.isSeries ? item.Id : (item.SeriesId ?? item.Id)
        openSeries(sid)
    }

    func openLibrary(_ v: EmbyItem) {
        guard let st = store else { return }
        library = st.get("lib:\(v.Id)", as: LibraryPage.self) ?? LibraryPage(view: v, items: [])
        guard let c = client else { return }
        Task {
            if let pg = try? await c.libraryItems(v.Id) {
                let p = LibraryPage(view: v, items: pg.Items, total: pg.TotalRecordCount)
                st.put("lib:\(v.Id)", p)
                if self.library?.view.Id == v.Id { self.library = p }
            } else if self.library?.items.isEmpty ?? true { self.lastError = "无法加载媒体库（离线且没有缓存）" }
        }
    }

    private var loadingMore = false
    /// Next page when the grid nears its end. Only the first page is cached on disk.
    func loadMore() {
        guard let p = library, let c = client, !loadingMore, p.items.count < (p.total ?? 0) else { return }
        loadingMore = true
        Task {
            if let pg = try? await c.libraryItems(p.view.Id, start: p.items.count), self.library?.view.Id == p.view.Id {
                self.library?.items += pg.Items
                self.library?.total = pg.TotalRecordCount ?? p.total
            }
            self.loadingMore = false
        }
    }

    func openSeries(_ id: String) {
        guard let st = store else { return }
        detail = st.get("series:\(id)", as: SeriesDetail.self)
        wantedSeries = id
        detailLoading = true
        guard let c = client else { detailLoading = false; return }
        Task {
            if let d = try? await c.seriesDetail(id) {
                st.put("series:\(id)", d)
                if self.wantedSeries == id { self.detail = d }
            } else if self.wantedSeries == id && self.detail == nil { self.lastError = "无法加载详情（离线且没有缓存）" }
            self.detailLoading = false
        }
    }

    /// Next episode to continue in a series: first in-progress, else first unwatched.
    func nextUp(_ d: SeriesDetail) -> EmbyItem? {
        let all = d.seasons.flatMap { d.episodes[$0.Id] ?? [] } + (d.episodes["_"] ?? [])
        return all.first { $0.resumeSeconds > 0 && !($0.UserData?.Played ?? false) } ?? all.first { !($0.UserData?.Played ?? false) } ?? all.first
    }

    func image(_ ref: ImageRef?) async -> NSImage? {
        guard let r = ref else { return nil }
        guard let d = await ImageCache.shared.load(r, client: client) else { return nil }
        return NSImage(data: d)
    }
}
