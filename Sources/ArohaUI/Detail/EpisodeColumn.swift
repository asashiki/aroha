import SwiftUI
import ArohaCore
import ArohaDesign

/// Full-width Episodes section below the Detail Hero:
/// - Horizontal season tabs with crisp accent underline + episode count
/// - Responsive 16:9 episode card grid (2–5 columns based on window width)
/// - Clicking ANY episode card ALWAYS plays that episode.
struct EpisodesSection: View {
    let model: DetailModel
    let width: CGFloat

    @State private var hoveredEpisode: String?
    @State private var hoveredSeason: String?
    @Environment(\.dimens) private var dimens

    var body: some View {
        let usable = width > 0 ? width : 960
        let gutter = dimens.gutter
        let minCardWidth: CGFloat = 256
        let maxCols = usable > 1520 ? 5 : 4
        let colCount = max(1, min(maxCols, Int((usable + gutter) / (minCardWidth + gutter))))
        let cellWidth = max(floor((usable - CGFloat(colCount - 1) * gutter) / CGFloat(colCount)), 160)
        let columns = Array(repeating: GridItem(.fixed(cellWidth), spacing: gutter, alignment: .top), count: colCount)

        VStack(alignment: .leading, spacing: 16) {
            seasonHeader

            if let e = model.episodesError {
                ErrorBanner(e) { Task { await model.loadSeasons() } }
            }

            if model.episodes.isEmpty && (model.loadingEpisodes || model.loadingItem) {
                LazyVGrid(columns: columns, alignment: .leading, spacing: gutter + 6) {
                    ForEach(0..<(colCount * 2), id: \.self) { _ in
                        EpisodeSkeletonCard(width: cellWidth)
                    }
                }
                .modifier(Shimmer())
            } else if model.episodes.isEmpty && model.episodesError == nil {
                EmptyStateView(symbol: "tv", title: "暂无剧集")
                    .frame(height: 160)
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: gutter + 8) {
                    ForEach(model.episodes) { ep in
                        EpisodeCard(
                            episode: ep.current,
                            width: cellWidth,
                            highlighted: ep.ref == model.item.ref,
                            hovered: hoveredEpisode == ep.id
                        ) {
                            Task { await Actions.play(ep) }
                        }
                        .onHover { inside in
                            if inside { hoveredEpisode = ep.id } else if hoveredEpisode == ep.id { hoveredEpisode = nil }
                        }
                    }
                }
            }
        }
    }

    private var seasonHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            if model.seasons.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 20) {
                        ForEach(model.seasons) { season in
                            let selected = season.ref.itemId == model.seasonId
                            let isHovered = hoveredSeason == season.id
                            Button {
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                    model.selectSeason(season.ref.itemId)
                                }
                            } label: {
                                VStack(spacing: 6) {
                                    Text(season.title)
                                        .font(.system(size: 14, weight: selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? Theme.onBackground : (isHovered ? Theme.secondaryText : Theme.tertiaryText))
                                    Capsule()
                                        .fill(selected ? Theme.accent : Color.clear)
                                        .frame(height: 2.5)
                                }
                                .fixedSize()
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .onHover { inside in
                                if inside { hoveredSeason = season.id } else if hoveredSeason == season.id { hoveredSeason = nil }
                            }
                            .contextMenu { ItemContextMenu(item: season) }
                        }
                    }
                    .padding(.vertical, 2)
                }
            } else {
                Text(model.seasons.first?.title ?? "剧集")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.onBackground)
            }

            Spacer(minLength: 12)

            if model.loadingEpisodes {
                ProgressView().controlSize(.small)
            }
            if !model.episodes.isEmpty {
                Text("\(model.episodes.count) 集")
                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize()
            }
        }
    }
}

private struct EpisodeCard: View {
    let episode: MediaItem
    let width: CGFloat
    let highlighted: Bool
    let hovered: Bool
    let play: () -> Void

    @Environment(\.showsWatchedBadges) private var watchedBadges

    var body: some View {
        let thumbH = (width / CardShape.wide.aspect).rounded()
        let url = Cards.artwork(episode, shape: .wide, width: width)

        Button(action: play) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    ArtworkImage(url, size: CGSize(width: width, height: thumbH), symbol: "tv")

                    if let p = episode.progress, !episode.user.played {
                        ArtworkProgress(value: p)
                    }

                    if hovered {
                        Color.black.opacity(0.26)
                        ZStack {
                            Circle()
                                .fill(Color(rgb: 0x0F101C, opacity: 0.68))
                                .frame(width: 42, height: 42)
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                            Image(systemName: "play.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Color(rgb: 0xF5F3EE))
                                .offset(x: 1.5)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }
                }
                .frame(width: width, height: thumbH)
                .overlay(alignment: .topTrailing) {
                    if watchedBadges, episode.user.played {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color(rgb: 0xF5F3EE).opacity(0.82))
                            .frame(width: 19, height: 19)
                            .background(Color(rgb: 0x0F101C, opacity: 0.56), in: Circle())
                            .padding(7)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                        .strokeBorder(
                            highlighted ? Theme.accent : (hovered ? Theme.onBackground.opacity(0.18) : Theme.outline.opacity(0.6)),
                            lineWidth: highlighted ? 1.5 : 1
                        )
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(episode.index.map { "\($0). " } ?? "")\(episode.title)")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(hovered ? Theme.accent : Theme.onBackground)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let runtime = runtimeText {
                            Text(runtime)
                                .font(.system(size: 11.5).monospacedDigit())
                                .foregroundStyle(Theme.tertiaryText)
                                .fixedSize()
                        }
                    }

                    if let overview = episode.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(2)
                            .lineSpacing(1.5)
                    } else if let date = Format.date(episode.premiereDate) {
                        Text(date)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.tertiaryText)
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.14), value: hovered)
        .contextMenu { ItemContextMenu(item: episode) }
    }

    private var runtimeText: String? {
        guard let r = episode.runtime, r > 0 else { return nil }
        return "\(Int((r / 60).rounded())) 分"
    }
}

private struct EpisodeSkeletonCard: View {
    let width: CGFloat

    var body: some View {
        let thumbH = (width / CardShape.wide.aspect).rounded()
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                .fill(Theme.surfaceHigh.opacity(0.65))
                .frame(width: width, height: thumbH)
            RoundedRectangle(cornerRadius: 3)
                .fill(Theme.surfaceHigh.opacity(0.65))
                .frame(width: width * 0.65, height: 12)
            RoundedRectangle(cornerRadius: 3)
                .fill(Theme.surfaceHigh.opacity(0.45))
                .frame(width: width * 0.9, height: 10)
        }
        .frame(width: width, alignment: .leading)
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
        let effectiveWidth = width > 0 ? width : 960
        let cols = dimens.gridColumns(width: max(effectiveWidth, 100), shape: .poster)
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
