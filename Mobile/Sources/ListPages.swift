import ArohaCore
import ArohaDesign
import ArohaPages
import ArohaPlayer
import SwiftUI

/// Covers in as many columns as fit, three on an iPhone.
struct PosterGrid: View {
    let items: [MediaItem]
    var note: (MediaItem) -> String? = { _ in nil }
    var reachedEnd: () -> Void = {}

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 98, maximum: 160), spacing: 12, alignment: .top)], spacing: 18) {
            ForEach(items) { item in
                PosterTile(item: item, note: note(item)).onAppear { if item.id == items.last?.id { reachedEnd() } }
            }
        }
        .padding(.horizontal, 20).padding(.top, 6)
    }
}

struct Page<Content: View>: View {
    struct Tool { let glyph: Glyph.Kind, label: String, action: @MainActor () -> Void }

    let title: String
    /// It lies over the page the bottom bar leads to.
    var isPushed = false
    var needsServer = true
    var tool: Tool?
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(title: title, isPushed: isPushed)
                if needsServer, ServerManager.shared.accounts.isEmpty { NoServer() } else { content }
            }
            .padding(.bottom, 110)
            .tucksBar(!isPushed)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .background(PageBackground().ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            if let tool { RoundButton(tool.glyph, tool.label, action: tool.action).padding(.trailing, 14).padding(.top, 6) }
        }
    }
}

struct WatchingPage: View {
    private var home: HomeModel { .shared }

    var body: some View {
        let next = home.merged(.nextUp)
        Page(title: "追番") {
            if next.isEmpty {
                if home.anyLoading || !home.everLoaded {
                    LoadingStateView().frame(height: 240)
                } else {
                    EmptyStateView(symbol: "play.square.stack", title: "没有等着看的下一集").frame(height: 320)
                }
            } else {
                PosterGrid(items: next, note: \.nextNote)
            }
        }
        .refreshable { await home.load(force: true) }
        .task { await home.load(force: false, silent: home.everLoaded) }
    }
}

struct ItemsPage: View {
    let title: String
    let items: [MediaItem]
    var body: some View { Page(title: title, isPushed: true) { PosterGrid(items: items) } }
}

/// Everything begun and not finished.
struct ResumePage: View {
    private var home: HomeModel { .shared }

    var body: some View {
        let items = home.merged(.continueWatching)
        Page(title: "继续观看", isPushed: true) {
            if items.isEmpty {
                EmptyStateView(symbol: "play.circle", title: "没有看到一半的").frame(height: 320)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12, alignment: .top)], spacing: 18) {
                    ForEach(items) { ResumeTile(item: $0, width: nil) }
                }
                .padding(.horizontal, 20).padding(.top, 6)
            }
        }
        .refreshable { await home.load(force: true) }
    }
}

struct LibrariesPage: View {
    private var store: LibraryStore { .shared }

    var body: some View {
        Page(title: "媒体库", tool: ServerManager.shared.accounts.isEmpty ? nil : .init(glyph: .layout, label: "编辑媒体库") { Shell.shared.open(.editLibraries) }) {
            ForEach(ServerManager.shared.accounts) { account in
                let libraries = store.orderedLibraries(of: account.id).filter(\.holdsFilms)
                if ServerManager.shared.accounts.count > 1 { ShelfTitle(title: account.effectiveName) }
                if let error = store.errors[account.id], libraries.isEmpty {
                    ErrorBanner(error) { Task { await store.load(force: true) } }.padding(.horizontal, 20)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 14) { ForEach(libraries) { tile($0) } }
                    .padding(.horizontal, 20).padding(.bottom, 14)
            }
        }
        .refreshable { await store.load(force: true) }
        .task { await store.load() }
    }

    private func tile(_ library: Library) -> some View {
        Button { Shell.shared.path.append(.library(library)) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        ArtworkImage(picture(library), size: CGSize(width: 200, height: 112), symbol: LibraryStore.symbol(for: library))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                Text(library.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.onBackground).lineLimit(1).padding(.top, 9)
            }
        }
        .buttonStyle(PressStyle())
    }

    private func picture(_ library: Library) -> URL? {
        guard let tag = library.imageTag else { return nil }
        return ServerManager.shared.client(library.serverId)?.imageURL(itemId: library.itemId, kind: .primary, tag: tag, index: 0, maxWidth: 640)
    }
}

/// Everything that matches a query, page by page.
@MainActor @Observable
private final class Listing {
    private(set) var items: [MediaItem] = []
    private(set) var isLoading = false
    private(set) var error: String?
    @ObservationIgnored private var total = Int.max
    @ObservationIgnored private var generation = 0

    func restart(_ query: ItemQuery, _ servers: [String]) async {
        generation += 1
        (items, total, isLoading, error) = ([], .max, false, nil)
        await more(query, servers)
    }

    func more(_ query: ItemQuery, _ servers: [String]) async {
        guard !isLoading, items.count < total else { return }
        isLoading = true
        let mine = generation
        var page = query, found: [MediaItem] = [], sum = 0, problem: String?
        page.start = items.count
        page.limit = 60
        for server in servers {
            guard let client = ServerManager.shared.client(server) else { continue }
            do {
                let answer = try await client.items(page)
                found += answer.items
                sum += answer.total
            } catch { problem = error.localizedDescription }
        }
        guard mine == generation else { return }
        items += found
        // An empty answer is the end, whatever the server counts.
        total = found.isEmpty ? items.count : sum
        error = items.isEmpty ? problem : nil
        isLoading = false
    }
}

struct LibraryPage: View {
    let library: Library
    @State private var listing = Listing()
    @State private var sort = SortField.dateAdded

    var body: some View {
        Page(title: library.name, isPushed: true) {
            if let error = listing.error { ErrorBanner(error) { Task { await listing.restart(query, [library.serverId]) } }.padding(.horizontal, 20) }
            PosterGrid(items: listing.items, reachedEnd: { Task { await listing.more(query, [library.serverId]) } })
            if listing.isLoading { LoadingStateView().frame(height: 120) }
        }
        .overlay(alignment: .topTrailing) {
            Menu {
                Picker("排序", selection: $sort) {
                    Text("最近加入").tag(SortField.dateAdded)
                    Text("名称").tag(SortField.title)
                    Text("首播时间").tag(SortField.premiereDate)
                    Text("评分").tag(SortField.communityRating)
                }
            } label: {
                Glyph(.sort, size: 22).foregroundStyle(Theme.Panel.text).frame(width: 44, height: 44).glass(Circle())
            }
            .accessibilityLabel("排序")
            .padding(.trailing, 14).padding(.top, 6)
        }
        .task(id: sort) { await listing.restart(query, [library.serverId]) }
    }

    private var query: ItemQuery {
        let kinds: [ItemKind] = switch library.collectionType {
        case "movies": [.movie]
        case "tvshows": [.series]
        default: []
        }
        // Without a known kind, what lies in the folder itself.
        return ItemQuery(parentId: library.itemId, kinds: kinds, recursive: !kinds.isEmpty, sort: sort, ascending: sort == .title)
    }
}

struct FavoritesPage: View {
    @State private var listing = Listing()

    var body: some View {
        Page(title: "收藏") {
            if let error = listing.error { ErrorBanner(error) { Task { await reload() } }.padding(.horizontal, 20) }
            if listing.items.isEmpty, !listing.isLoading, listing.error == nil {
                EmptyStateView(symbol: "heart", title: "还没有收藏").frame(height: 320)
            }
            PosterGrid(items: listing.items, reachedEnd: { Task { await listing.more(Self.query, servers) } })
            if listing.isLoading { LoadingStateView().frame(height: 120) }
        }
        .refreshable { await reload() }
        .task { await reload() }
    }

    private var servers: [String] { ServerManager.shared.accounts.map(\.id) }
    private func reload() async { await listing.restart(Self.query, servers) }

    private static let query = {
        var query = ItemQuery(kinds: [.series, .movie])
        query.favoritesOnly = true
        return query
    }()
}

struct SearchPage: View {
    @State private var text = ""
    @State private var found: [MediaItem] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Page(title: "搜索") {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.tertiaryText)
                TextField("番名", text: $text, prompt: Text("番名").foregroundStyle(Theme.tertiaryText))
                    .font(.system(size: 17)).foregroundStyle(Theme.onBackground).focused($isFocused)
                    .autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.search)
                if !text.isEmpty {
                    Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.tertiaryText).frame(width: 32, height: 44) }
                        .buttonStyle(.plain).accessibilityLabel("清空")
                }
            }
            .padding(.horizontal, 14).frame(height: 46)
            .background(Theme.onBackground.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .padding(.horizontal, 20).padding(.bottom, 14)
            if isSearching { LoadingStateView().frame(height: 120) }
            if found.isEmpty, hasSearched, !isSearching { EmptyStateView(symbol: "magnifyingglass", title: "没有找到").frame(height: 240) }
            PosterGrid(items: found)
        }
        .onAppear { isFocused = true }
        .task(id: text) { await search() }
    }

    private func search() async {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return (found, isSearching, hasSearched) = ([], false, false) }
        // While typing goes on, nothing is asked for.
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        isSearching = true
        var all: [MediaItem] = []
        await withTaskGroup(of: [MediaItem].self) { group in
            for client in ServerManager.shared.allClients {
                group.addTask { ((try? await client.search(term, limit: 40)) ?? []).filter { [.series, .movie, .collection].contains($0.kind) } }
            }
            for await some in group where !Task.isCancelled {
                all += some
                found = all
            }
        }
        guard !Task.isCancelled else { return }
        found = all
        (isSearching, hasSearched) = (false, true)
    }
}

struct DownloadsPage: View {
    private var store: DownloadsStore { .shared }

    var body: some View {
        Page(title: "下载", needsServer: false, tool: .init(glyph: .more, label: "选项") { Shell.shared.open(.module(.downloads)) }) {
            if store.records.isEmpty {
                EmptyStateView(symbol: "arrow.down.circle", title: "长按一集就能下载").frame(height: 320)
            } else {
                LazyVStack(spacing: 0) { ForEach(store.records) { DownloadRow(record: $0) } }
                if store.records.contains(where: { $0.state == .downloading || $0.state == .queued }) {
                    Text("离开 Aroha 会暂停，回来后接着下").font(.system(size: 13)).foregroundStyle(Theme.tertiaryText)
                        .padding(.horizontal, 20).padding(.top, 10)
                }
            }
        }
    }
}

private struct DownloadRow: View {
    let record: DownloadRecord
    private var store: DownloadsStore { .shared }

    var body: some View {
        Button(action: act) {
            HStack(spacing: 14) {
                ArtworkImage(record.item.flatMap(PosterTile.poster), size: CGSize(width: 52, height: 78), symbol: "film")
                    .frame(width: 52, height: 78)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.onBackground)
                    if let subtitle = record.subtitle { Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.secondaryText) }
                    if record.state != .done, record.state != .failed { ProgressView(value: record.progress).tint(Theme.accent) }
                    Text(record.statusLine).font(.system(size: 12)).monospacedDigit()
                        .foregroundStyle(record.state == .failed ? Theme.warning : Theme.tertiaryText)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Group {
                    if UserStateOverrides.shared.starting == record.ref {
                        ProgressView()
                    } else {
                        Image(systemName: does.symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.onBackground)
                    }
                }
                .frame(width: 44, height: 44)
            }
            .padding(.leading, 20).padding(.trailing, 10).padding(.vertical, 8).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityHint(does.label)
        .contextMenu {
            Button(does.label, systemImage: does.symbol, action: act)
            Button(record.state == .done ? "删除下载" : "取消下载", systemImage: "trash", role: .destructive) { store.delete(record.id) }
        }
    }

    private var does: (label: String, symbol: String) {
        switch record.state {
        case .done: ("播放", "play.fill")
        case .downloading, .queued: ("暂停", "pause.fill")
        case .paused: ("继续", "arrow.down")
        case .failed: ("重试", "arrow.clockwise")
        }
    }

    private func act() {
        switch record.state {
        case .done:
            if let item = record.item { return Shell.shared.play(item) }
            PlaybackLauncher.shared.playFile(record.fileURL)
            PlayerModel.shared.bringForward()
        case .downloading, .queued: store.pause(record.id)
        case .paused, .failed: store.resume(record.id)
        }
    }
}
