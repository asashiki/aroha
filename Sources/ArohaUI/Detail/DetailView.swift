import SwiftUI
import ArohaCore
import ArohaPages
import ArohaDesign
import ArohaPluginSDK
import ArohaPlayer

/// Full-width scrollable cinematic Detail Page:
/// - Full-bleed Hero (~440pt) with backdrop, smooth bottom + left gradient into `Theme.background`,
///   logo/title, concise metadata + technical badges + plugin badges, primary Azure Play capsule,
///   secondary icon controls, and expandable 3-line overview (max width 680pt).
/// - Full-width Episodes grid below Hero (for series / seasons / episodes).
/// - Full-width Plugin sections, Collection items, Cast shelf (Actors separated from Directors),
///   Similar shelf, and Information footer.
struct DetailView: View {
    @State private var model: DetailModel
    @State private var containerWidth: CGFloat = 0
    @State private var overviewExpanded = false
    @State private var fileRows: [(String, String)] = []
    @Environment(\.dimens) private var dimens
    private var app: AppState { AppState.shared }

    init(item: MediaItem, seasonId: String? = nil) {
        let model = DetailModel(item: item)
        model.seasonId = seasonId
        _model = State(initialValue: model)
    }

    var body: some View {
        let _ = PluginHost.shared.settingsVersion
        let item = model.item.current
        let pad = dimens.screenPadding
        let usableWidth = max((containerWidth > 0 ? containerWidth : 1040) - pad * 2, 320)

        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 24) {
                heroSection(item: item, pad: pad)

                if let e = model.error {
                    ErrorBanner(e) { Task { await model.load() } }
                        .padding(.horizontal, pad)
                }

                if model.hasEpisodes {
                    EpisodesSection(model: model, width: usableWidth)
                        .padding(.horizontal, pad)
                }

                pluginSections(item: item, pad: pad)

                if !model.children.isEmpty {
                    ShelfRow("包含的内容 · \(model.children.count)") {
                        ForEach(model.children) { ItemCard(item: $0) }
                    }
                }

                castShelf(item: item)

                if !model.similar.isEmpty {
                    ShelfRow("更多类似内容") {
                        ForEach(model.similar) { ItemCard(item: $0) }
                    }
                }

                informationSection(item: item, pad: pad)
            }
            .padding(.bottom, 48)
        }
        .coordinateSpace(name: "detailScroll")
        .ignoresSafeArea(.container, edges: .top)
        .scrollIndicators(.automatic)
        .background(Theme.background.ignoresSafeArea())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { containerWidth = $0 }
        .navigationTitle(model.item.title)
        .task(id: app.refreshTick) { await model.load() }
        .task(id: app.refreshTick) {
            let ref = model.item.ref
            guard model.item.kind == .movie, let account = ServerManager.shared.accounts.first(where: { $0.id == ref.serverId }),
                  account.kind.isLibrary, let file = await LibraryCenter.shared.file(ref) else { return }
            fileRows = LibraryFileText.rows(file.path, size: file.size, in: account)
        }
        .onChange(of: PlayerModel.shared.request?.item?.ref) {
            // Auto-play may have crossed a season boundary while this page was covered.
            guard model.item.kind == .series, let episode = PlayerModel.shared.request?.item,
                  episode.kind == .episode, episode.ref.serverId == model.item.ref.serverId,
                  episode.seriesId == model.seriesId, let id = episode.seasonId,
                  model.seasons.contains(where: { $0.ref.itemId == id }) else { return }
            model.selectSeason(id)
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("aroha.playbackDidStop"))) { _ in
            Task { await model.load() }
        }
    }

    // MARK: - Full-Width Cinematic Hero

    private func heroSection(item: MediaItem, pad: CGFloat) -> some View {
        let backdrop = backdropURL, cover = backdrop == nil ? coverURL : nil
        let hasBackdrop = backdrop != nil || cover != nil
        let minHeroHeight: CGFloat = hasBackdrop ? 408 : 232

        return VStack(alignment: .leading, spacing: 11) {
            if item.title.isEmpty && model.loadingItem {
                LoadingStateView("正在载入…")
                    .frame(height: 150)
            } else {
                headline(item)
                metadataRow(item)
                badgesRow(item)
                actionsRow(item)
                    .padding(.top, 3)
                overviewBlock(item)
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, pad)
        .padding(.top, hasBackdrop ? 88 : 62)
        .padding(.bottom, 20)
        .frame(minHeight: minHeroHeight, alignment: .bottomLeading)
        .frame(maxWidth: .infinity, alignment: .bottomLeading)
        .background {
            DetailHeroBackdrop(url: backdrop ?? cover, isCover: cover != nil)
        }
    }

    @ViewBuilder
    private func headline(_ item: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if item.kind == .episode, let seriesTitle = item.seriesTitle {
                Button {
                    if let id = item.seriesId {
                        app.push(.item(MediaItem(ref: ItemRef(serverId: item.ref.serverId, itemId: id), kind: .series, title: seriesTitle)))
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(seriesTitle)
                            .font(.system(size: FontSize.heading, weight: .semibold))
                        Image(systemName: "chevron.forward")
                            .font(.system(size: FontSize.badge, weight: .bold))
                    }
                    .foregroundStyle(Theme.secondaryText)
                }
                .buttonStyle(.plain)
            }

            if let logo = logoURL(item) {
                LogoView(url: logo, title: item.title, width: 400)
            } else {
                Text(item.kind == .episode ? [item.episodeLabel, item.title].compactMap { $0 }.joined(separator: " · ") : item.title)
                    .font(.system(size: FontSize.hero, weight: .bold))
                    .foregroundStyle(Theme.onBackground)
                    .lineLimit(2)
                    .frame(maxWidth: 720, alignment: .leading)
            }

            if let original = item.originalTitle, !original.isEmpty, original != item.title {
                Text(original)
                    .font(.system(size: FontSize.row))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func metadataRow(_ item: MediaItem) -> some View {
        let parts: [String] = [
            item.year.map(String.init),
            item.officialRating.flatMap { $0.isEmpty ? nil : $0 },
            Format.runtime(item.runtime),
            item.kind == .series ? item.childCount.flatMap { $0 > 0 ? "\($0) 季" : nil } : nil,
            item.genres.isEmpty ? nil : item.genres.prefix(4).joined(separator: " / "),
        ].compactMap { $0 }

        if !parts.isEmpty {
            Text(parts.joined(separator: "  ·  "))
                .font(.system(size: FontSize.row, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(2)
        }
    }

    @ViewBuilder
    private func badgesRow(_ item: MediaItem) -> some View {
        let pluginBadges = PluginHost.shared.detailBadges.compactMap { $0.content(item) }
        let res = resolutionLabel(item)
        let codec = item.videoCodec?.uppercased()
        let audio = item.audioCodec?.uppercased()
        let ratingItem = item.kind == .series && model.seasons.count > 1 ? model.selectedSeason : item
        let hasRatingsOrBadges = ratingItem?.communityRating != nil
            || ratingItem?.criticRating != nil
            || res != nil
            || item.isHDR
            || codec != nil
            || audio != nil
            || !pluginBadges.isEmpty

        if hasRatingsOrBadges {
            FlowLayout(spacing: 8, lineSpacing: 6) {
                if let r = ratingItem?.communityRating, r > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "star.fill")
                            .font(.system(size: FontSize.caption))
                            .foregroundStyle(Theme.accent)
                        Text(String(format: "%.1f", r))
                            .font(.system(size: FontSize.control, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Theme.onBackground)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Theme.onBackground.opacity(0.08), in: Capsule())
                }

                if let c = ratingItem?.criticRating, c > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "rosette")
                            .font(.system(size: FontSize.caption))
                            .foregroundStyle(Theme.secondaryText)
                        Text("\(Int(c))%")
                            .font(.system(size: FontSize.control, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Theme.onBackground)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Theme.onBackground.opacity(0.08), in: Capsule())
                }

                if let res {
                    TechPill(res)
                }
                if item.isHDR {
                    TechPill("HDR")
                }
                if let codec {
                    TechPill(codec)
                }
                if let audio {
                    TechPill(audio)
                }

                ForEach(Array(pluginBadges.enumerated()), id: \.offset) { $0.element }
            }
            .frame(maxWidth: 780, alignment: .leading)
            .environment(\.detailSeason, model.selectedSeason)
            .id(model.seasonId)
        }
    }

    private func actionsRow(_ item: MediaItem) -> some View {
        let playable = model.playTarget
        let target = playable?.current
        let starting = UserStateOverrides.shared.starting

        return HStack(spacing: 10) {
            if let playable, let target {
                let resume = target.resumes
                let label: String = {
                    if target.ref != item.ref, let l = target.episodeLabel {
                        return resume ? "继续 \(l)" : "播放 \(l)"
                    }
                    return resume ? "继续播放" : "播放"
                }()

                DetailPlayButton(
                    title: label,
                    progress: resume ? target.progress : nil,
                    busy: starting == target.ref
                ) {
                    if item.kind == .playlist, model.playableChildren.count > 1,
                       let idx = model.playableChildren.firstIndex(where: { $0.id == target.id }) {
                        Task { await Actions.play(queue: model.playableChildren, startAt: idx) }
                    } else {
                        Task { await Actions.play(playable) }
                    }
                }

                if resume {
                    DetailIconButton("gobackward", help: "从头播放") {
                        Task { await Actions.play(playable, resume: false) }
                    }
                }
            } else if model.loadingItem || model.loadingEpisodes || model.loadingChildren {
                DetailPlayButton(title: "播放", busy: true) {}
                    .disabled(true)
            }

            if item.kind != .person {
                DetailIconButton(
                    item.user.played ? "checkmark.circle.fill" : "checkmark.circle",
                    help: item.user.played ? "标记为未看" : "标记为看过",
                    active: item.user.played
                ) {
                    Task { await Actions.setPlayed(item, !item.user.played) }
                }

                if !item.isLocalShow {
                    DetailIconButton(
                        item.user.favorite ? "heart.fill" : "heart",
                        help: item.user.favorite ? "取消收藏" : "收藏",
                        active: item.user.favorite
                    ) {
                        Task { await Actions.setFavorite(item, !item.user.favorite) }
                    }
                }
            }

            Menu {
                ItemContextMenu(item: model.item)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: FontSize.text, weight: .semibold))
                    .foregroundStyle(Theme.onBackground)
                    .frame(width: 34, height: 34)
                    .background(Theme.onBackground.opacity(0.11), in: Circle())
                    .overlay(Circle().strokeBorder(Theme.outline, lineWidth: 1))
                    .contentShape(Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("更多")
        }
    }

    @ViewBuilder
    private func overviewBlock(_ item: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let tag = item.taglines.first, !tag.isEmpty {
                Text(tag)
                    .font(.system(size: FontSize.row).italic())
                    .foregroundStyle(Theme.secondaryText)
            }
            if let overview = item.overview, !overview.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(overview)
                        .font(.system(size: FontSize.row))
                        .lineSpacing(3)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(overviewExpanded ? nil : 3)
                        .textSelection(.enabled)

                    if overview.count > 130 || overview.contains("\n") {
                        Button(overviewExpanded ? "收起" : "展开") {
                            withAnimation(Motion.expand) {
                                overviewExpanded.toggle()
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: FontSize.control, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    }
                }
            }
        }
        .frame(maxWidth: 680, alignment: .leading)
    }

    // MARK: - Below-Hero Sections

    @ViewBuilder
    private func pluginSections(item: MediaItem, pad: CGFloat) -> some View {
        let views = PluginHost.shared.detailSections.compactMap { $0.content(item) }
        if !views.isEmpty {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(Array(views.enumerated()), id: \.offset) { entry in
                    entry.element
                }
            }
            .padding(.horizontal, pad)
            .environment(\.detailSeason, model.selectedSeason)
            .environment(\.pageRefresh, app.refreshTick)
        }
    }

    @ViewBuilder
    private func castShelf(item: MediaItem) -> some View {
        let nonDirectors = item.people.filter { ($0.type ?? "Actor").lowercased() != "director" }
        let actors = nonDirectors.filter {
            let t = ($0.type ?? "Actor").lowercased()
            return t == "actor" || t == "gueststar"
        }
        let cast = actors.isEmpty ? nonDirectors : actors

        if !cast.isEmpty {
            ShelfRow("演员表") {
                ForEach(cast.prefix(40)) { p in
                    PersonCard(serverId: item.ref.serverId, person: p)
                }
            }
        }
    }

    @ViewBuilder
    private func informationSection(item: MediaItem, pad: CGFloat) -> some View {
        let directors = item.people
            .filter { $0.type?.lowercased() == "director" }
            .map(\.name)
            .joined(separator: "、")
        let writers = item.people
            .filter { $0.type?.lowercased() == "writer" }
            .map(\.name)
            .joined(separator: "、")

        let rows: [(String, String)] = [
            ("导演", directors),
            ("编剧", writers),
            ("制作公司", item.studios.prefix(4).joined(separator: "、")),
            ("首映日期", Format.date(item.premiereDate) ?? ""),
            ("年龄分级", item.officialRating ?? ""),
        ].filter { !$0.1.isEmpty } + fileRows

        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("影片信息")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.onBackground)

                Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 8) {
                    ForEach(rows, id: \.0) { row in
                        GridRow(alignment: .firstTextBaseline) {
                            Text(row.0)
                                .foregroundStyle(Theme.tertiaryText)
                                .gridColumnAlignment(.leading)
                            Text(row.1)
                                .foregroundStyle(Theme.secondaryText)
                                .textSelection(.enabled)
                        }
                    }
                }
                .font(.system(size: FontSize.text))
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surfaceLow, in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous).strokeBorder(Theme.outline, lineWidth: 1))
            }
            .padding(.horizontal, pad)
        }
    }

    // MARK: - Helpers

    private var backdropURL: URL? {
        guard let client = model.client else { return nil }
        return client.imageURL(for: model.item, kind: .backdrop, maxWidth: 1920)
            ?? client.imageURL(for: model.item, kind: .thumb, maxWidth: 1920)
    }

    /// Files of one's own have a cover at most.
    private var coverURL: URL? {
        guard ServerManager.shared.isLibrary(model.item.ref.serverId) else { return nil }
        return model.client?.imageURL(for: model.item, kind: .primary, maxWidth: 640)
    }

    private func logoURL(_ item: MediaItem) -> URL? {
        guard item.kind != .episode, let c = model.client,
              item.images[.logo] != nil || item.imageFallbackTags[.logo] != nil else { return nil }
        return c.imageURL(for: item, kind: .logo, maxWidth: 840)
    }

    private func resolutionLabel(_ item: MediaItem) -> String? {
        guard let w = item.width else { return nil }
        if w >= 3800 { return "4K" }
        if w >= 1900 { return "1080p" }
        if w >= 1200 { return "720p" }
        return item.height.map { "\($0)p" }
    }
}

// MARK: - Hero Backdrop & Controls

private struct DetailHeroBackdrop: View {
    let url: URL?
    /// Upright and small: only its colours fill the frame.
    let isCover: Bool

    var body: some View {
        let bg = Theme.background
        GeometryReader { geo in
            let minY = geo.frame(in: .named("detailScroll")).minY
            let stretch = max(minY, 0)
            let totalHeight = geo.size.height + stretch

            ZStack {
                bg
                if let url {
                    ArtworkImage(url, size: nil, symbol: "photo", fadeIn: true, isSoft: isCover)
                        .frame(width: geo.size.width, height: totalHeight)
                        .clipped()
                    if isCover { bg.opacity(0.35) }
                }
                // Subtle top scrim for native back button readability
                LinearGradient(
                    stops: [
                        .init(color: Theme.scrim.opacity(url == nil ? 0 : 0.36), location: 0),
                        .init(color: Theme.scrim.opacity(url == nil ? 0 : 0.12), location: 0.14),
                        .init(color: Color.clear, location: 0.28),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                // Smooth left gradient for Infuse-like text legibility while preserving right backdrop glow
                LinearGradient(
                    stops: [
                        .init(color: bg.opacity(0.88), location: 0),
                        .init(color: bg.opacity(0.56), location: 0.34),
                        .init(color: bg.opacity(0.16), location: 0.64),
                        .init(color: bg.opacity(0), location: 0.92),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                // Multi-stop bottom melt seamlessly into Theme.background (no harsh seam)
                LinearGradient(
                    stops: [
                        .init(color: bg.opacity(0), location: 0.15),
                        .init(color: bg.opacity(0.22), location: 0.44),
                        .init(color: bg.opacity(0.66), location: 0.72),
                        .init(color: bg.opacity(0.94), location: 0.90),
                        .init(color: bg, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: geo.size.width, height: totalHeight)
            .offset(y: -stretch)
        }
    }
}

private struct DetailPlayButton: View {
    let title: String
    var progress: Double? = nil
    var busy: Bool = false
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Theme.onAccent)
                } else {
                    Image(systemName: "play.fill")
                        .font(.system(size: FontSize.control, weight: .bold))
                }
                Text(title)
                    .font(.system(size: FontSize.row, weight: .semibold))
                    .lineLimit(1)
                if let progress {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.onAccent.opacity(0.26))
                        Capsule().fill(Theme.onAccent).frame(width: 34 * min(max(progress, 0), 1))
                    }
                    .frame(width: 34, height: 3.5)
                }
            }
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 20)
            .frame(height: 36)
            .background(Theme.accent.opacity(hovered ? 0.9 : 1), in: Capsule())
            .shadow(color: Theme.shadow.opacity(0.22), radius: 10, y: 4)
            .contentShape(Capsule())
        }
        .buttonStyle(CardButtonStyle())
        .onHover { hovered = $0 }
    }
}

private struct DetailIconButton: View {
    let symbol: String
    let help: String
    var active: Bool = false
    let action: () -> Void

    @State private var hovered = false

    init(_ symbol: String, help: String, active: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol
        self.help = help
        self.active = active
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: FontSize.row, weight: .semibold))
                .foregroundStyle(active ? Theme.accent : Theme.onBackground)
                .frame(width: 34, height: 34)
                .background(
                    active
                        ? Theme.accentSoft
                        : Theme.onBackground.opacity(hovered ? 0.16 : 0.11),
                    in: Circle()
                )
                .overlay(
                    Circle().strokeBorder(active ? Theme.accentBorder : Theme.outline, lineWidth: 1)
                )
                .contentShape(Circle())
        }
        .buttonStyle(CardButtonStyle(circular: true))
        .onHover { hovered = $0 }
        .help(help)
    }
}

private struct TechPill: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: FontSize.caption, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, 7)
            .frame(height: 24)
            .background(Theme.onBackground.opacity(0.07), in: RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous).strokeBorder(Theme.outline, lineWidth: 1))
    }
}

struct LogoView: View {
    let url: URL
    let title: String
    let width: CGFloat
    @State private var failed = false

    var body: some View {
        if failed {
            Text(title)
                .font(.system(size: FontSize.hero, weight: .bold))
                .foregroundStyle(Theme.onBackground)
                .lineLimit(2)
        } else {
            ArtworkLogo(url: url, failed: $failed)
                .frame(maxWidth: width, maxHeight: 112, alignment: .leading)
                .accessibilityLabel(title)
        }
    }
}

struct PersonCard: View {
    let serverId: String
    let person: Person

    var body: some View {
        let url = ServerManager.shared.client(serverId)?.personImageURL(person, maxWidth: 280)
        VStack(spacing: 6) {
            Button { AppState.shared.push(.person(serverId: serverId, person: person)) } label: {
                ArtworkImage(url, size: CGSize(width: 96, height: 96), symbol: "person.fill")
                    .frame(width: 96, height: 96)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Theme.outline, lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(CardButtonStyle(circular: true))
            Text(person.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.onBackground)
                .lineLimit(1)
            Text(person.role ?? person.type ?? " ")
                .font(.caption)
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
        }
        .frame(width: 104)
        .help([person.name, person.role].compactMap { $0 }.joined(separator: " · "))
    }
}
