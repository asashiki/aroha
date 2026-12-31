import SwiftUI
import ArohaCore
import ArohaPages
import ArohaDesign

private enum EpisodeViewMode: Hashable {
    case cards
    case compact
}

private struct EpisodeChunk: Identifiable, Hashable {
    let index: Int
    let start: Int
    let end: Int
    let label: String
    var id: Int { index }
}

/// Full-width Episodes section below the Detail Hero:
/// - Horizontal season tabs with crisp warm-gold underline + episode count
/// - 正序 / 倒序 display order toggle + 卡片 / 选集 view mode toggle
/// - Automatic 50-episode range chunks (`1–50`, `51–100`, …) for seasons with >30 episodes,
///   auto-jumping to the chunk containing the currently watching / next-up episode
/// - Clicking ANY episode card or number tile ALWAYS plays that episode immediately.
struct EpisodesSection: View {
    let model: DetailModel
    let width: CGFloat

    @Namespace private var episodeModeNS
    @Namespace private var seasonTabNS
    @Namespace private var chunkPillNS
    @State private var viewMode: EpisodeViewMode = .cards
    @State private var userPickedMode = false
    @State private var reversedOrder = false
    @State private var selectedChunk = 0
    @State private var lastSyncedSeasonKey = ""
    @State private var hoveredEpisode: String?
    @State private var hoveredSeason: String?
    @State private var hoveredChunk: Int?
    @Environment(\.dimens) private var dimens

    private static let chunkThreshold = 30
    private static let compactDefaultThreshold = 50
    private static let chunkSize = 50

    var body: some View {
        let usable = width > 0 ? width : 960
        let gutter = dimens.gutter
        let minCardWidth: CGFloat = 256
        let maxCols = usable > 2000 ? 6 : (usable > 1520 ? 5 : 4)
        let colCount = max(1, min(maxCols, Int((usable + gutter) / (minCardWidth + gutter))))
        let cellWidth = max(floor((usable - CGFloat(colCount - 1) * gutter) / CGFloat(colCount)), 160)
        let cardColumns = Array(repeating: GridItem(.fixed(cellWidth), spacing: gutter, alignment: .top), count: colCount)
        let compactColumns = [GridItem(.adaptive(minimum: 52, maximum: 66), spacing: 8, alignment: .center)]

        let chunks = buildChunks(model.episodes)
        let displayedChunks = reversedOrder ? Array(chunks.reversed()) : chunks
        let displayedEpisodes = visibleEpisodes(from: model.episodes, chunks: chunks)
        let nextUp = model.nextUp
        let syncKey = "\(model.seasonId ?? "")#\(model.episodes.count)#\(nextUp?.id ?? "")"

        VStack(alignment: .leading, spacing: 14) {
            seasonAndControlsBar

            if chunks.count > 1 {
                chunkBar(displayedChunks)
            }

            if let e = model.episodesError {
                ErrorBanner(e) { Task { await model.loadSeasons() } }
            }

            if model.episodes.isEmpty && (model.loadingEpisodes || model.loadingItem) {
                LazyVGrid(columns: cardColumns, alignment: .leading, spacing: gutter + 6) {
                    ForEach(0..<(colCount * 2), id: \.self) { _ in
                        EpisodeSkeletonCard(width: cellWidth)
                    }
                }
                .modifier(Shimmer())
            } else if model.episodes.isEmpty && model.episodesError == nil {
                EmptyStateView(symbol: "tv", title: "暂无剧集")
                    .frame(height: 160)
            } else if viewMode == .compact {
                LazyVGrid(columns: compactColumns, alignment: .leading, spacing: 8) {
                    ForEach(displayedEpisodes, id: \.episode.id) { entry in
                        let ep = entry.episode.current
                        let isCurrent = ep.ref == model.item.ref || ep.ref == nextUp?.ref
                        EpisodeNumberTile(
                            episode: ep,
                            fallbackNumber: entry.position + 1,
                            isCurrent: isCurrent,
                            hovered: hoveredEpisode == ep.id
                        ) {
                            Task { await Actions.play(entry.episode) }
                        }
                        .contextMenu { ItemContextMenu(item: entry.episode) }
                        .onHover { inside in
                            if inside { hoveredEpisode = ep.id } else if hoveredEpisode == ep.id { hoveredEpisode = nil }
                        }
                    }
                }
            } else {
                LazyVGrid(columns: cardColumns, alignment: .leading, spacing: gutter + 8) {
                    ForEach(displayedEpisodes, id: \.episode.id) { entry in
                        let ep = entry.episode.current
                        EpisodeCard(
                            episode: ep,
                            width: cellWidth,
                            highlighted: ep.ref == model.item.ref || ep.ref == nextUp?.ref,
                            hovered: hoveredEpisode == ep.id
                        ) {
                            Task { await Actions.play(entry.episode) }
                        }
                        .contextMenu { ItemContextMenu(item: entry.episode) }
                        .onHover { inside in
                            if inside { hoveredEpisode = ep.id } else if hoveredEpisode == ep.id { hoveredEpisode = nil }
                        }
                    }
                }
            }
        }
        .onAppear { syncChunkAndDefaultMode(force: true) }
        .onChange(of: syncKey) { syncChunkAndDefaultMode(force: false) }
    }

    // MARK: - Season tabs + Episode controls

    private var seasonAndControlsBar: some View {
        HStack(alignment: .center, spacing: 12) {
            if model.seasons.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 20) {
                        ForEach(model.seasons) { season in
                            let selected = season.ref.itemId == model.seasonId
                            let isHovered = hoveredSeason == season.id
                            Button {
                                withAnimation(Motion.focus) {
                                    model.selectSeason(season.ref.itemId)
                                }
                            } label: {
                                VStack(spacing: 6) {
                                    Text(season.title)
                                        .font(.system(size: FontSize.heading, weight: selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? Theme.onBackground : (isHovered ? Theme.secondaryText : Theme.tertiaryText))
                                    ZStack {
                                        Capsule().fill(Color.clear).frame(height: 2.5)
                                        if selected {
                                            Capsule()
                                                .fill(Theme.accent)
                                                .frame(height: 2.5)
                                                .matchedGeometryEffect(id: "seasonUnderline", in: seasonTabNS)
                                        }
                                    }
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

            Spacer(minLength: 8)

            if model.loadingEpisodes {
                ProgressView().controlSize(.small)
            }

            if !model.episodes.isEmpty {
                Text("\(model.episodes.count) 集")
                    .font(.system(size: FontSize.body, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize()

                // Order toggle (正序 / 倒序)
                Button {
                    withAnimation(Motion.reorder) {
                        reversedOrder.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: FontSize.tag, weight: .semibold))
                        Text(reversedOrder ? "倒序" : "正序")
                            .font(.system(size: FontSize.footnote, weight: .medium))
                    }
                    .foregroundStyle(reversedOrder ? Theme.accent : Theme.secondaryText)
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(
                        reversedOrder ? Theme.accentSoft : Theme.surface,
                        in: RoundedRectangle(cornerRadius: Radius.button, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.button, style: .continuous)
                            .strokeBorder(reversedOrder ? Theme.accentBorder : Theme.outline, lineWidth: 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(reversedOrder ? "当前倒序，点击切换为正序" : "当前正序，点击切换为倒序")

                // View mode toggle (卡片 / 选集)
                HStack(spacing: 2) {
                    modeButton(.cards, title: "卡片", symbol: "square.grid.2x2")
                    modeButton(.compact, title: "选集", symbol: "square.grid.3x3")
                }
                .padding(2)
                .background(Theme.surfaceLow, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.outline, lineWidth: 1))
            }
        }
    }

    private func modeButton(_ mode: EpisodeViewMode, title: String, symbol: String) -> some View {
        let active = viewMode == mode
        return Button {
            userPickedMode = true
            withAnimation(Motion.choice) {
                viewMode = mode
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: FontSize.tag, weight: .medium))
                Text(title)
                    .font(.system(size: FontSize.footnote, weight: active ? .semibold : .medium))
            }
            .foregroundStyle(active ? Theme.accent : Theme.tertiaryText)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous)
                        .fill(Theme.accentSoft)
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous)
                                .strokeBorder(Theme.accentBorder, lineWidth: 0.75)
                        )
                        .matchedGeometryEffect(id: "episodeModePill", in: episodeModeNS)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Range chunk bar (> 30 episodes)

    private func chunkBar(_ chunks: [EpisodeChunk]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(chunks) { chunk in
                        let selected = chunk.index == selectedChunk
                        let hovered = hoveredChunk == chunk.index
                        Button {
                            withAnimation(Motion.choice) {
                                selectedChunk = chunk.index
                            }
                        } label: {
                            Text(chunk.label)
                                .font(.system(size: FontSize.body, weight: selected ? .semibold : .medium).monospacedDigit())
                                .foregroundStyle(selected ? Theme.accent : (hovered ? Theme.onBackground : Theme.secondaryText))
                                .padding(.horizontal, 11)
                                .frame(height: 26)
                                .background {
                                    if selected {
                                        Capsule()
                                            .fill(Theme.accentSoft)
                                            .overlay(Capsule().strokeBorder(Theme.accentBorder, lineWidth: 1))
                                            .matchedGeometryEffect(id: "chunkActivePill", in: chunkPillNS)
                                    } else {
                                        Capsule()
                                            .fill(hovered ? Theme.surfaceHover : Theme.surface)
                                            .overlay(Capsule().strokeBorder(Theme.outline, lineWidth: 1))
                                    }
                                }
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .id(chunk.index)
                        .onHover { inside in
                            if inside { hoveredChunk = chunk.index } else if hoveredChunk == chunk.index { hoveredChunk = nil }
                        }
                    }
                }
                .padding(.vertical, 1)
            }
            .onChange(of: selectedChunk) { _, target in
                withAnimation(Motion.appear) {
                    proxy.scrollTo(target, anchor: .center)
                }
            }
            .onAppear {
                proxy.scrollTo(selectedChunk, anchor: .center)
            }
        }
    }

    // MARK: - Chunking helpers

    private func buildChunks(_ episodes: [MediaItem]) -> [EpisodeChunk] {
        guard episodes.count > Self.chunkThreshold else { return [] }
        var result: [EpisodeChunk] = []
        var start = 0
        var idx = 0
        while start < episodes.count {
            let end = min(start + Self.chunkSize, episodes.count)
            let firstNum = episodes[start].index
            let lastNum = episodes[end - 1].index
            let label: String
            if let f = firstNum, let l = lastNum, f > 0, l >= f {
                label = f == l ? "\(f)" : "\(f)–\(l)"
            } else {
                label = "\(start + 1)–\(end)"
            }
            result.append(EpisodeChunk(index: idx, start: start, end: end, label: label))
            start = end
            idx += 1
        }
        return result
    }

    private func visibleEpisodes(from episodes: [MediaItem], chunks: [EpisodeChunk]) -> [(position: Int, episode: MediaItem)] {
        let slice: [(position: Int, episode: MediaItem)]
        if chunks.count > 1, let active = chunks.first(where: { $0.index == selectedChunk }) ?? chunks.first {
            slice = (active.start..<active.end).map { ($0, episodes[$0]) }
        } else {
            slice = episodes.enumerated().map { ($0.offset, $0.element) }
        }
        return reversedOrder ? Array(slice.reversed()) : slice
    }

    private func syncChunkAndDefaultMode(force: Bool) {
        let seasonKey = "\(model.seasonId ?? "")#\(model.episodes.count)#\(model.nextUp?.id ?? "")"
        if !force && seasonKey == lastSyncedSeasonKey { return }
        if !model.episodes.isEmpty {
            lastSyncedSeasonKey = seasonKey
        }
        if !userPickedMode {
            viewMode = model.episodes.count > Self.compactDefaultThreshold ? .compact : .cards
        }
        let chunks = buildChunks(model.episodes)
        guard chunks.count > 1 else {
            selectedChunk = 0
            return
        }
        let targetIdx: Int = {
            if let i = model.episodes.firstIndex(where: { $0.ref == model.item.ref }) { return i }
            if let next = model.nextUp, let i = model.episodes.firstIndex(where: { $0.ref == next.ref }) { return i }
            if let i = model.episodes.firstIndex(where: { $0.current.resumes }) { return i }
            if let i = model.episodes.firstIndex(where: { !$0.current.user.played }) { return i }
            return 0
        }()
        selectedChunk = min(max(targetIdx / Self.chunkSize, 0), chunks.count - 1)
    }
}

// MARK: - Compact Episode Number Tile (选集 mode)

private struct EpisodeNumberTile: View {
    let episode: MediaItem
    let fallbackNumber: Int
    let isCurrent: Bool
    let hovered: Bool
    let play: () -> Void

    var body: some View {
        let num = episode.index ?? fallbackNumber
        let progress = episode.shownProgress
        let inProgress = progress != nil
        let highlighted = isCurrent || inProgress
        let played = episode.user.played && !isCurrent

        Button(action: play) {
            ZStack(alignment: .bottom) {
                Text("\(num)")
                    .font(.system(size: FontSize.row, weight: highlighted || hovered ? .semibold : .medium).monospacedDigit())
                    .foregroundStyle(
                        highlighted || hovered
                            ? Theme.accent
                            : (played ? Theme.tertiaryText : Theme.onBackground)
                    )
                    .frame(maxWidth: .infinity, minHeight: 38, maxHeight: 38)

                if let progress {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Theme.accent.opacity(0.18))
                            Rectangle().fill(Theme.accent).frame(width: geo.size.width * min(max(progress, 0), 1))
                        }
                    }
                    .frame(height: 2.5)
                }
            }
            .background(
                highlighted
                    ? Theme.accentSoft
                    : (hovered ? Theme.surfaceHover : (played ? Theme.surfaceLow : Theme.surface)),
                in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
            )
            .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .strokeBorder(
                        isCurrent
                            ? Theme.accent
                            : (inProgress || hovered ? Theme.accentBorder : Theme.outline.opacity(played ? 0.55 : 1)),
                        lineWidth: isCurrent ? 1.25 : 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .animation(Motion.hover, value: hovered)
        .help(tooltip(num: num))
    }

    private func tooltip(num: Int) -> String {
        var parts: [String] = ["第 \(num) 集"]
        if let name = episode.episodeName { parts.append(name) }
        if let r = episode.runtime, r > 0 { parts.append("\(Int((r / 60).rounded())) 分") }
        return parts.joined(separator: " · ")
    }
}

extension MediaItem {
    /// nil when the title says nothing but the number, as servers and files name an episode without a name.
    var episodeName: String? {
        guard let index else { return title.isEmpty ? nil : title }
        let words = title.filter { !$0.isWhitespace }.lowercased()
        return ["", "第\(index)集", "第\(index)话", "第\(index)話", "episode\(index)"].contains(words) ? nil : title
    }

    /// "3. 名字", or 第 3 集 without a name.
    var numberedName: String {
        guard let index else { return title }
        return episodeName.map { "\(index). \($0)" } ?? "第 \(index) 集"
    }
}

// MARK: - Episode Thumbnail Card (卡片 mode)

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

                    if let p = episode.shownProgress {
                        ArtworkProgress(value: p)
                    }

                    if hovered {
                        Theme.Artwork.shade.opacity(0.26)
                        ZStack {
                            Circle()
                                .fill(Theme.Artwork.badge.opacity(0.68))
                                .frame(width: 42, height: 42)
                                .overlay(Circle().strokeBorder(Theme.Artwork.ink.opacity(0.18), lineWidth: 1))
                            Image(systemName: "play.fill")
                                .font(.system(size: FontSize.title, weight: .semibold))
                                .foregroundStyle(Theme.Artwork.onBadge)
                                .offset(x: 1.5)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }
                }
                .frame(width: width, height: thumbH)
                .overlay(alignment: .topTrailing) {
                    if watchedBadges, episode.user.played {
                        Image(systemName: "checkmark")
                            .font(.system(size: FontSize.mini, weight: .bold))
                            .foregroundStyle(Theme.Artwork.onBadge.opacity(0.82))
                            .frame(width: 19, height: 19)
                            .background(Theme.Artwork.badge.opacity(0.56), in: Circle())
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
                        Text(episode.numberedName)
                            .font(.system(size: FontSize.row, weight: .semibold))
                            .foregroundStyle(hovered ? Theme.accent : Theme.onBackground)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let runtime = runtimeText {
                            Text(runtime)
                                .font(.system(size: FontSize.footnote).monospacedDigit())
                                .foregroundStyle(Theme.tertiaryText)
                                .fixedSize()
                        }
                    }

                    if let overview = episode.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.system(size: FontSize.body))
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(2)
                            .lineSpacing(1.5)
                    } else if let date = Format.date(episode.premiereDate) {
                        Text(date)
                            .font(.system(size: FontSize.footnote))
                            .foregroundStyle(Theme.tertiaryText)
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(Motion.cardHover, value: hovered)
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
            RoundedRectangle(cornerRadius: Radius.line)
                .fill(Theme.surfaceHigh.opacity(0.65))
                .frame(width: width * 0.65, height: 12)
            RoundedRectangle(cornerRadius: Radius.line)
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
