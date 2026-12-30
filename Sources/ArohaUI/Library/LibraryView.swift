import SwiftUI
import Observation
import ArohaCore
import ArohaDesign

/// Picks the page for a library's kind.
struct LibraryRouter: View {
    let library: Library
    var body: some View {
        switch library.collectionType {
        case "music": MusicLibraryView(library: library)
        case "livetv": LiveTVView(serverId: library.serverId)
        default: LibraryGridView(library: library)
        }
    }
}

@MainActor @Observable
final class LibraryGridModel {
    let library: Library
    var sort: SortField = .dateAdded { didSet { if oldValue != sort { ascending = sort == .title } } }
    var ascending = false
    var genre: String?
    var unplayedOnly = false
    var favoritesOnly = false

    private(set) var items: [MediaItem] = []
    private(set) var total = 0
    private(set) var loading = false
    private(set) var loadingMore = false
    private(set) var error: String?
    private(set) var genres: [String] = []
    private var generation = 0

    init(library: Library) {
        self.library = library
        if let s = UserDefaults.standard.string(forKey: "library.sort.\(library.id)"), let f = SortField(rawValue: s) {
            sort = f
            ascending = UserDefaults.standard.bool(forKey: "library.asc.\(library.id)")
        }
    }

    var kinds: [ItemKind] {
        switch library.collectionType {
        case "movies": [.movie]
        case "tvshows": [.series]
        case "boxsets": [.collection]
        case "homevideos", "photos": [.video]
        case "musicvideos": [.musicVideo]
        case "playlists": [.playlist]
        case "mixed", nil: [.movie, .series]
        default: []
        }
    }

    private var queryKey: String {
        "\(library.serverId)/lib/\(library.itemId)/\(sort.rawValue)/\(ascending)/\(genre ?? "")/\(unplayedOnly)/\(favoritesOnly)"
    }

    private func query(start: Int) -> ItemQuery {
        var q = ItemQuery(parentId: library.itemId, kinds: kinds, recursive: true, sort: sort, ascending: ascending, start: start, limit: 120)
        if let genre { q.genres = [genre] }
        q.unplayedOnly = unplayedOnly
        q.favoritesOnly = favoritesOnly
        return q
    }

    var filtersActive: Bool { genre != nil || unplayedOnly || favoritesOnly }

    func reload() async {
        generation += 1
        let gen = generation
        UserDefaults.standard.set(sort.rawValue, forKey: "library.sort.\(library.id)")
        UserDefaults.standard.set(ascending, forKey: "library.asc.\(library.id)")
        let key = queryKey
        if let cached = await MediaCache.shared.valueAsync(ItemPage.self, key: key) {
            guard gen == generation else { return }
            items = cached.items; total = cached.total
        } else {
            guard gen == generation else { return }
            items = []; total = 0
        }
        guard let client = ServerManager.shared.client(library.serverId) else { error = "服务器未登录"; return }
        loading = true
        error = nil
        defer { if gen == generation { loading = false } }
        do {
            let page = try await client.items(query(start: 0))
            guard gen == generation else { return }
            items = page.items; total = page.total
            MediaCache.shared.store(page, key: key)
        } catch is CancellationError {
        } catch {
            guard gen == generation else { return }
            self.error = error.localizedDescription
        }
        if genres.isEmpty, let g = try? await client.genres(parentId: library.itemId) { genres = g }
    }

    func loadMoreIfNeeded(_ item: MediaItem) async {
        guard !loading, !loadingMore, items.count < total else { return }
        // Start the next page when one of the last ~30 cards appears.
        guard let i = items.lastIndex(where: { $0.id == item.id }), i >= items.count - 30 else { return }
        guard let client = ServerManager.shared.client(library.serverId) else { return }
        let gen = generation
        loadingMore = true
        defer { loadingMore = false }
        do {
            let page = try await client.items(query(start: items.count))
            guard gen == generation else { return }
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
            total = page.items.isEmpty ? items.count : page.total
        } catch {
            if gen == generation { self.error = error.localizedDescription }
        }
    }
}

extension SortField {
    var label: String {
        switch self {
        case .title: "名称"
        case .dateAdded: "加入日期"
        case .premiereDate: "首映日期"
        case .communityRating: "评分"
        case .runtime: "时长"
        case .random: "随机"
        case .lastPlayed: "上次播放"
        }
    }
}

struct LibraryGridView: View {
    @State private var model: LibraryGridModel
    @State private var width: CGFloat = 0
    @Environment(\.dimens) private var dimens
    private var app: AppState { AppState.shared }

    init(library: Library) { _model = State(initialValue: LibraryGridModel(library: library)) }

    var body: some View {
        let reloadKey = "\(model.sort.rawValue)\(model.ascending)\(model.genre ?? "")\(model.unplayedOnly)\(model.favoritesOnly)#\(app.refreshTick)"
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let e = model.error {
                    ErrorBanner(e) { Task { await model.reload() } }
                }
                content
            }
            .padding(.horizontal, dimens.screenPadding)
            .padding(.vertical, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 - dimens.screenPadding * 2 }
        }
        .background(PageBackground())
        .navigationTitle(model.library.name)
        .task(id: reloadKey) { await model.reload() }
    }

    @ViewBuilder private var content: some View {
        let shape: CardShape = model.kinds == [.video] || model.kinds == [.musicVideo] ? .wide : .poster
        let effectiveWidth = width > 0 ? width : 960
        let cols = dimens.gridColumns(width: max(effectiveWidth, 100), shape: shape)
        let grid = Array(repeating: GridItem(.fixed(cols.cell), spacing: dimens.gutter, alignment: .top), count: cols.count)
        if model.items.isEmpty {
            if model.loading {
                LazyVGrid(columns: grid, alignment: .leading, spacing: dimens.gutter + 4) {
                    ForEach(0..<(cols.count * 3), id: \.self) { _ in BlankCard(shape: shape, width: cols.cell) }
                }
                .modifier(Shimmer())
            } else if model.error == nil {
                EmptyStateView(symbol: "square.grid.2x2", title: model.filtersActive ? "没有符合筛选条件的内容" : "这个媒体库是空的")
                    .frame(height: 300)
            }
        } else {
            LazyVGrid(columns: grid, alignment: .leading, spacing: dimens.gutter + 4) {
                ForEach(model.items) { item in
                    ItemCard(item: item, style: shape == .wide ? .wide : .poster, width: cols.cell)
                        .onAppear { Task { await model.loadMoreIfNeeded(item) } }
                }
            }
            if model.loadingMore {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding()
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            if model.total > 0 {
                Text("\(model.total) 项")
                    .font(.system(size: FontSize.text, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.tertiaryText)
            }
            if model.loading && !model.items.isEmpty { ProgressView().controlSize(.small) }
            Spacer(minLength: 12)
            ArohaChip("未看", selected: model.unplayedOnly) { model.unplayedOnly.toggle() }
            ArohaChip("收藏", selected: model.favoritesOnly) { model.favoritesOnly.toggle() }
            if !isOwn { genreMenu }
            Menu {
                Picker("排序", selection: Binding(get: { model.sort }, set: { model.sort = $0 })) {
                    ForEach(isOwn ? Self.ownSorts : Self.sorts, id: \.self) {
                        Text($0.label).tag($0)
                    }
                }
                .pickerStyle(.inline)
                Divider()
                Picker("顺序", selection: Binding(get: { model.ascending }, set: { model.ascending = $0 })) {
                    Text("升序").tag(true)
                    Text("降序").tag(false)
                }
                .pickerStyle(.inline)
            } label: {
                Label(model.sort.label, systemImage: "arrow.up.arrow.down")
            }
            .menuStyle(.button)
            .fixedSize()
        }
    }

    private static let sorts: [SortField] = [.title, .dateAdded, .premiereDate, .communityRating, .runtime, .random]
    /// Files have no rating, and their length is only known once they were played.
    private static let ownSorts: [SortField] = [.title, .dateAdded, .premiereDate, .random]
    private var isOwn: Bool { ServerManager.shared.isLibrary(model.library.serverId) }

    private var genreMenu: some View {
        Menu {
            Button { model.genre = nil } label: { if model.genre == nil { Label("全部类型", systemImage: "checkmark") } else { Text("全部类型") } }
            if !model.genres.isEmpty { Divider() }
            ForEach(model.genres, id: \.self) { g in
                Button { model.genre = g } label: { if model.genre == g { Label(g, systemImage: "checkmark") } else { Text(g) } }
            }
        } label: {
            Label(model.genre ?? "类型", systemImage: "line.3.horizontal.decrease")
        }
        .menuStyle(.button)
        .fixedSize()
        .disabled(model.genres.isEmpty && model.genre == nil)
    }
}

/// "查看全部" of a home shelf that has no library: its items in a grid.
struct SectionGridView: View {
    let section: HomeSection
    @State private var width: CGFloat = 0
    @Environment(\.dimens) private var dimens

    var body: some View {
        let effectiveWidth = width > 0 ? width : 960
        let cols = dimens.gridColumns(width: max(effectiveWidth, 100), shape: .poster)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeading(section.title)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(cols.cell), spacing: dimens.gutter, alignment: .top), count: cols.count),
                          alignment: .leading, spacing: dimens.gutter + 4) {
                    ForEach(section.items) { ItemCard(item: $0, width: cols.cell) }
                }
            }
            .padding(.horizontal, dimens.screenPadding)
            .padding(.vertical, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 - dimens.screenPadding * 2 }
        }
        .background(PageBackground())
        .navigationTitle(section.title)
    }
}
