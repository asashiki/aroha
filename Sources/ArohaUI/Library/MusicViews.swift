import SwiftUI
import Observation
import ArohaCore
import ArohaPages
import ArohaDesign

/// Albums / artists of a music library.
struct MusicLibraryView: View {
    let library: Library
    @State private var tab = 0
    @State private var items: [MediaItem] = []
    @State private var total = 0
    @State private var loading = false
    @State private var error: String?
    @State private var width: CGFloat = 0
    @Environment(\.dimens) private var dimens
    private var app: AppState { AppState.shared }

    var body: some View {
        let effectiveWidth = width > 0 ? width : 960
        let cols = dimens.gridColumns(width: max(effectiveWidth, 100), shape: .square)
        let grid = Array(repeating: GridItem(.fixed(cols.cell), spacing: dimens.gutter, alignment: .top), count: cols.count)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    ArohaSegments(items: ["专辑", "艺术家"], selection: $tab)
                    if loading { ProgressView().controlSize(.small) }
                    Spacer()
                    if total > 0 {
                        Text("\(total) 项")
                            .font(.system(size: FontSize.text, weight: .medium).monospacedDigit())
                            .foregroundStyle(Theme.tertiaryText)
                    }
                }
                if let error { ErrorBanner(error) { Task { await load() } } }
                if items.isEmpty && loading {
                    LazyVGrid(columns: grid, alignment: .leading, spacing: dimens.gutter + 4) {
                        ForEach(0..<(cols.count * 2), id: \.self) { _ in BlankCard(shape: .square, width: cols.cell) }
                    }
                    .modifier(Shimmer())
                } else if items.isEmpty && error == nil {
                    EmptyStateView(symbol: "music.note", title: "没有内容").frame(height: 300)
                } else {
                    LazyVGrid(columns: grid, alignment: .leading, spacing: dimens.gutter + 4) {
                        ForEach(items) { item in
                            ItemCard(item: item, style: .square, width: cols.cell)
                                .onAppear { if item.id == items.last?.id { Task { await more() } } }
                        }
                    }
                }
            }
            .padding(.horizontal, dimens.screenPadding)
            .padding(.vertical, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 - dimens.screenPadding * 2 }
        }
        .background(Theme.background)
        .navigationTitle(library.name)
        .task(id: "\(tab)#\(app.refreshTick)") { await load() }
    }

    private var kind: ItemKind { tab == 0 ? .musicAlbum : .musicArtist }
    private var key: String { "\(library.serverId)/music/\(library.itemId)/\(kind.rawValue)" }

    private func query(_ start: Int) -> ItemQuery {
        ItemQuery(parentId: library.itemId, kinds: [kind], recursive: true, sort: .title, ascending: true, start: start, limit: 150)
    }

    private func load() async {
        if let cached = await MediaCache.shared.valueAsync(ItemPage.self, key: key) { items = cached.items; total = cached.total } else { items = [] }
        guard let client = ServerManager.shared.client(library.serverId) else { return }
        loading = true; error = nil
        defer { loading = false }
        do {
            let page = try await client.items(query(0))
            items = page.items; total = page.total
            MediaCache.shared.store(page, key: key)
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }

    private func more() async {
        guard !loading, items.count < total, let client = ServerManager.shared.client(library.serverId) else { return }
        loading = true
        defer { loading = false }
        if let page = try? await client.items(query(items.count)) {
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
        }
    }
}

/// Album: cover + meta + track list.
struct AlbumView: View {
    let album: MediaItem
    @State private var tracks: [MediaItem] = []
    @State private var loading = true
    @State private var error: String?
    @State private var hovered: String?
    @Environment(\.dimens) private var dimens

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .bottom, spacing: 22) {
                    let model = Cards.model(album, style: .square, width: 220)
                    CardArtwork(card: model, size: CGSize(width: 220, height: 220))
                        .shadow(color: Theme.shadow.opacity(0.25), radius: 14, y: 6)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("专辑").font(.caption.weight(.semibold)).foregroundStyle(Theme.tertiaryText)
                        Text(album.title).font(.largeTitle.weight(.bold)).lineLimit(2)
                        if let artist = album.albumArtist ?? album.artists.first {
                            Text(artist).font(.title3).foregroundStyle(Theme.secondaryText)
                        }
                        Text(meta).font(.callout).foregroundStyle(Theme.tertiaryText)
                        HStack(spacing: 10) {
                            PrimaryCapsuleButton("播放") { Task { await Actions.play(queue: tracks, startAt: 0) } }
                                .disabled(tracks.isEmpty)
                            CircleIconButton("shuffle", help: "随机播放") {
                                let s = tracks.shuffled()
                                Task { await Actions.play(queue: s, startAt: 0) }
                            }
                            .disabled(tracks.isEmpty)
                            CircleIconButton(album.current.user.favorite ? "heart.fill" : "heart", help: "收藏", active: album.current.user.favorite) {
                                Task { await Actions.setFavorite(album, !album.current.user.favorite) }
                            }
                        }
                        .padding(.top, 6)
                    }
                }
                if let error { ErrorBanner(error) { Task { await load() } } }
                if loading && tracks.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                } else {
                    ArohaListBox {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { i, t in
                            if i > 0 { ArohaHairline() }
                            trackRow(t, index: i)
                        }
                    }
                }
            }
            .padding(dimens.screenPadding)
            .frame(maxWidth: 980, alignment: .leading)
        }
        .background(Theme.background)
        .navigationTitle(album.title)
        .task { await load() }
    }

    private var meta: String {
        var parts: [String] = []
        if let y = album.year { parts.append(String(y)) }
        if !tracks.isEmpty { parts.append("\(tracks.count) 首") }
        let total = tracks.compactMap(\.runtime).reduce(0, +)
        if let r = Format.runtime(total) { parts.append(r) }
        return parts.joined(separator: " · ")
    }

    private func trackRow(_ t: MediaItem, index: Int) -> some View {
        Button { Task { await Actions.play(queue: tracks, startAt: index) } } label: {
            HStack(spacing: 12) {
                Group {
                    if hovered == t.id { Image(systemName: "play.fill") } else { Text("\(t.index ?? index + 1)") }
                }
                .font(.callout.monospacedDigit())
                .foregroundStyle(Theme.tertiaryText)
                .frame(width: 26, alignment: .trailing)
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.title).font(.system(size: FontSize.text, weight: .medium)).lineLimit(1)
                    let artists = t.artists.joined(separator: ", ")
                    if !artists.isEmpty, artists != (album.albumArtist ?? "") {
                        Text(artists).font(.caption).foregroundStyle(Theme.tertiaryText).lineLimit(1)
                    }
                }
                Spacer()
                if t.current.user.favorite { Image(systemName: "heart.fill").font(.caption).foregroundStyle(Theme.accent) }
                Text(t.runtime.map(Format.clock) ?? "").font(.callout.monospacedDigit()).foregroundStyle(Theme.tertiaryText)
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(hovered == t.id ? Theme.surfaceHover : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = t.id } else if hovered == t.id { hovered = nil }
        }
        .contextMenu { ItemContextMenu(item: t) }
    }

    private func load() async {
        let key = "\(album.ref.serverId)/album/\(album.ref.itemId)"
        if let cached = await MediaCache.shared.valueAsync([MediaItem].self, key: key) { tracks = cached; loading = false }
        guard let client = ServerManager.shared.client(album.ref.serverId) else { return }
        do {
            let list = try await client.children(of: album.ref.itemId)
                .filter { $0.kind == .track || $0.kind.isPlayable }
                .sorted { (($0.parentIndex ?? 0), ($0.index ?? 0)) < (($1.parentIndex ?? 0), ($1.index ?? 0)) }
            tracks = list
            error = nil
            MediaCache.shared.store(list, key: key)
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
        loading = false
    }
}

/// Artist: their albums.
struct ArtistView: View {
    let artist: MediaItem
    @State private var albums: [MediaItem] = []
    @State private var loading = true
    @State private var error: String?
    @State private var width: CGFloat = 0
    @Environment(\.dimens) private var dimens

    var body: some View {
        let effectiveWidth = width > 0 ? width : 960
        let cols = dimens.gridColumns(width: max(effectiveWidth, 100), shape: .square)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 18) {
                    CardArtwork(card: Cards.model(artist, style: .square, width: 120), size: CGSize(width: 120, height: 120))
                    VStack(alignment: .leading, spacing: 6) {
                        Text("艺术家").font(.caption.weight(.semibold)).foregroundStyle(Theme.tertiaryText)
                        Text(artist.title).font(.largeTitle.weight(.bold))
                        if !albums.isEmpty { Text("\(albums.count) 张专辑").foregroundStyle(Theme.tertiaryText) }
                    }
                }
                if let error { ErrorBanner(error) { Task { await load() } } }
                if loading && albums.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(40) }
                else if albums.isEmpty { EmptyStateView(symbol: "music.note", title: "没有找到专辑").frame(height: 240) }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(cols.cell), spacing: dimens.gutter, alignment: .top), count: cols.count),
                          alignment: .leading, spacing: dimens.gutter + 4) {
                    ForEach(albums) { ItemCard(item: $0, style: .square, width: cols.cell) }
                }
            }
            .padding(dimens.screenPadding)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 - dimens.screenPadding * 2 }
        }
        .background(Theme.background)
        .navigationTitle(artist.title)
        .task { await load() }
    }

    private func load() async {
        guard let client = ServerManager.shared.client(artist.ref.serverId) else { return }
        defer { loading = false }
        do {
            var list: [MediaItem]
            if let emby = client as? EmbyClient {
                list = try await emby.albums(artistId: artist.ref.itemId)
            } else {
                list = try await client.children(of: artist.ref.itemId).filter { $0.kind == .musicAlbum }
            }
            if list.isEmpty {
                // Servers that don't nest albums under artists: by name.
                list = try await client.search(artist.title, limit: 100)
                    .filter { $0.kind == .musicAlbum && ($0.albumArtist == artist.title || $0.artists.contains(artist.title)) }
            }
            albums = list.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }
}
