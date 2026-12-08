import SwiftUI
import ArohaCore
import ArohaDesign

/// Season tabs over the season's episodes (v1 DetailTvPage on the Mac).
struct EpisodeColumn: View {
    let model: DetailModel
    @State private var hovered: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.seasons.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 18) {
                        ForEach(model.seasons) { s in
                            let selected = s.ref.itemId == model.seasonId
                            Button { model.seasonId = s.ref.itemId } label: {
                                VStack(spacing: 4) {
                                    Text(s.title)
                                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? Theme.onBackground : Theme.tertiaryText)
                                    Capsule().fill(selected ? Theme.onBackground : .clear).frame(height: 2)
                                }
                                .fixedSize()
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu { ItemContextMenu(item: s) }
                        }
                    }
                    .padding(.horizontal, 2)
                }
            } else if let s = model.seasons.first {
                Text(s.title).font(.system(size: 13, weight: .semibold))
            }
            if let e = model.episodesError {
                ErrorBanner(e) { Task { await model.loadSeasons() } }
            }
            if model.episodes.isEmpty && (model.loadingEpisodes || model.loadingItem) {
                VStack(spacing: 12) {
                    ForEach(0..<5, id: \.self) { _ in
                        HStack(alignment: .top, spacing: 14) {
                            RoundedRectangle(cornerRadius: Radius.small, style: .continuous).fill(Theme.surfaceHigh.opacity(0.6))
                                .frame(width: 176, height: 99)
                            VStack(alignment: .leading, spacing: 8) {
                                RoundedRectangle(cornerRadius: 3).fill(Theme.surfaceHigh.opacity(0.6)).frame(width: 180, height: 12)
                                RoundedRectangle(cornerRadius: 3).fill(Theme.surfaceHigh.opacity(0.4)).frame(width: 260, height: 10)
                            }
                            .padding(.top, 6)
                        }
                    }
                }
                .modifier(Shimmer())
            } else {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(model.episodes) { ep in
                        EpisodeRow(episode: ep.current, highlighted: ep.ref == model.item.ref, hovered: hovered == ep.id) {
                            Task { await Actions.play(ep) }
                        }
                        .onHover { inside in
                            if inside { hovered = ep.id } else if hovered == ep.id { hovered = nil }
                        }
                    }
                }
            }
        }
    }
}

struct EpisodeRow: View {
    let episode: MediaItem
    let highlighted: Bool
    let hovered: Bool
    let play: () -> Void

    var body: some View {
        let thumbW: CGFloat = 176
        let url = Cards.artwork(episode, shape: .wide, width: thumbW)
        HStack(alignment: .top, spacing: 14) {
            Button(action: play) {
                ZStack {
                    ArtworkImage(url, size: CGSize(width: thumbW, height: 99), symbol: "tv")
                    if let p = episode.progress, !episode.user.played { ArtworkProgress(value: p) }
                    if hovered {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 34))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .black.opacity(0.45))
                    }
                }
                .frame(width: thumbW, height: 99)
                .overlay(alignment: .topTrailing) {
                    if episode.user.played {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .black.opacity(0.55))
                            .font(.callout)
                            .padding(5)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            }
            .buttonStyle(CardButtonStyle())
            VStack(alignment: .leading, spacing: 3) {
                Text("\(episode.index.map { "\($0). " } ?? "")\(episode.title)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.onBackground)
                    .lineLimit(1)
                Text(meta).font(.caption).foregroundStyle(Theme.tertiaryText).lineLimit(1)
                if let o = episode.overview, !o.isEmpty {
                    Text(o).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(2).lineSpacing(1.5)
                }
            }
            .padding(.top, 4)
            Spacer(minLength: 6)
            Menu {
                ItemContextMenu(item: episode)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.tertiaryText)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.top, 30)
        }
        .padding(6)
        .background(highlighted ? Theme.onBackground.opacity(0.07) : (hovered ? Theme.onBackground.opacity(0.04) : .clear),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: play)
        .contextMenu { ItemContextMenu(item: episode) }
    }

    private var meta: String {
        var parts: [String] = []
        if let r = episode.runtime, r > 0 { parts.append("\(Int((r / 60).rounded())) 分") }
        if let d = Format.date(episode.premiereDate) { parts.append(d) }
        if let w = episode.width { parts.append(w >= 3800 ? "4K" : w >= 1900 ? "1080p" : w >= 1200 ? "720p" : "\(episode.height ?? w)p") }
        if let a = episode.audioCodec { parts.append(a.uppercased()) }
        return parts.joined(separator: " · ")
    }
}

/// A person: photo, name and their items (Emby/Jellyfin: by person id; other servers: by name).
struct PersonView: View {
    let serverId: String
    let person: Person
    @State private var items: [MediaItem] = []
    @State private var loading = true
    @State private var error: String?
    @State private var width: CGFloat = 0
    @Environment(\.dimens) private var dimens

    var body: some View {
        let cols = dimens.gridColumns(width: max(width, 100), shape: .poster)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 20) {
                    let url = ServerManager.shared.client(serverId)?.personImageURL(person, maxWidth: 320)
                    ArtworkImage(url, size: CGSize(width: 140, height: 140), symbol: "person.fill")
                        .frame(width: 140, height: 140).clipShape(Circle())
                    VStack(alignment: .leading, spacing: 6) {
                        Text(person.name).font(.largeTitle.weight(.bold))
                        if let t = person.type { Text(t == "Actor" ? "演员" : t).foregroundStyle(Theme.tertiaryText) }
                        if !items.isEmpty { Text("\(items.count) 部作品").foregroundStyle(Theme.tertiaryText) }
                    }
                }
                if let error { ErrorBanner(error) { Task { await load() } } }
                if loading && items.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                } else if items.isEmpty {
                    EmptyStateView(symbol: "film", title: "没有找到作品").frame(height: 220)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(cols.cell), spacing: dimens.gutter, alignment: .top), count: cols.count),
                              alignment: .leading, spacing: dimens.gutter + 4) {
                        ForEach(items) { ItemCard(item: $0, width: cols.cell) }
                    }
                }
            }
            .padding(dimens.screenPadding)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 - dimens.screenPadding * 2 }
        }
        .background(Theme.background)
        .navigationTitle(person.name)
        .task { await load() }
    }

    private func load() async {
        guard let client = ServerManager.shared.client(serverId) else { return }
        defer { loading = false }
        do {
            if let emby = client as? EmbyClient {
                items = try await emby.items(personId: person.id, limit: 200)
                error = nil
                return
            }
            let found = try await client.search(person.name, limit: 100)
            items = found.filter { $0.kind == .movie || $0.kind == .series || $0.kind == .video }
                .filter { $0.people.isEmpty || $0.people.contains { $0.id == person.id || $0.name == person.name } }
                .sorted { ($0.year ?? 0) > ($1.year ?? 0) }
            error = nil
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }
}
