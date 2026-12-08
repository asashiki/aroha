import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPluginSDK

private enum DetailMetrics {
    static let infoMaxWidth: CGFloat = 560
    static let episodesMaxWidth: CGFloat = 960
    static let gap: CGFloat = 40
}

/// v1's wide detail page: the backdrop behind the whole column (dark at the leading edge and the foot), the info column
/// on the left (logo/title, facts, actions, overview, plugin sections, cast, similar), a show's seasons and episodes on
/// the right.
struct DetailView: View {
    @State private var model: DetailModel
    @State private var size: CGSize = .zero
    @Environment(\.dimens) private var dimens
    private var app: AppState { AppState.shared }

    init(item: MediaItem, seasonId: String? = nil) {
        let model = DetailModel(item: item)
        model.seasonId = seasonId
        _model = State(initialValue: model)
    }

    var body: some View {
        let series = model.hasEpisodes
        let pad = dimens.screenPadding
        let usable = max(size.width - pad * 2, 0)
        let baseWidth = series ? min(max(usable * 0.4, 340), DetailMetrics.infoMaxWidth) : min(usable, DetailMetrics.infoMaxWidth)
        let episodesWidth = min(max(usable - baseWidth - DetailMetrics.gap, 0), DetailMetrics.episodesMaxWidth)
        let infoWidth = series ? max(usable - DetailMetrics.gap - episodesWidth, baseWidth) : baseWidth
        let textWidth = min(infoWidth, DetailMetrics.infoMaxWidth)
        let columnWidth = series ? infoWidth : usable
        let hasBackdrop = backdropURL != nil
        HStack(alignment: .top, spacing: DetailMetrics.gap) {
            ScrollView {
                DetailInfoColumn(model: model, textWidth: textWidth, columnWidth: columnWidth)
                    .padding(.top, series || !hasBackdrop ? 16 : max(size.height * 0.28, 16))
                    .padding(.bottom, 48)
            }
            .scrollIndicators(.hidden)
            .frame(width: columnWidth)
            if series {
                ScrollView {
                    EpisodeColumn(model: model)
                        .padding(.vertical, 16)
                        .padding(.bottom, 40)
                }
                .scrollIndicators(.hidden)
                .frame(width: episodesWidth)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, pad)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .background { DetailBackdrop(url: backdropURL, dimmed: series).ignoresSafeArea() }
        .navigationTitle(model.item.title)
        .task(id: app.refreshTick) { await model.load() }
        .task(id: model.seasonId) {
            if model.seasonId != nil, !model.loadingItem { await model.loadEpisodes() }
        }
    }

    private var backdropURL: URL? {
        guard let client = model.client else { return nil }
        return client.imageURL(for: model.item, kind: .backdrop, maxWidth: 1920)
    }
}

struct DetailBackdrop: View {
    let url: URL?
    let dimmed: Bool
    var body: some View {
        let bg = Theme.background
        Color.clear
            .overlay {
                if let url {
                    ArtworkImage(url, size: nil, symbol: "photo", fadeIn: true)
                }
            }
            .clipped()
            .overlay {
                ZStack {
                    if dimmed { bg.opacity(0.7) }
                    LinearGradient(stops: [
                        .init(color: bg.opacity(0.92), location: 0),
                        .init(color: bg.opacity(0.75), location: 0.3),
                        .init(color: bg.opacity(0.1), location: 0.65),
                        .init(color: bg.opacity(0), location: 1),
                    ], startPoint: .leading, endPoint: .trailing)
                    LinearGradient(stops: [.init(color: bg.opacity(0), location: 0.55), .init(color: bg, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
            .background(bg)
    }
}

// MARK: - Info column

struct DetailInfoColumn: View {
    let model: DetailModel
    let textWidth: CGFloat
    let columnWidth: CGFloat
    @State private var overviewExpanded = false
    @Environment(\.dimens) private var dimens

    var body: some View {
        let item = model.item.current
        VStack(alignment: .leading, spacing: 14) {
            if item.title.isEmpty && model.loadingItem {
                LoadingStateView("正在载入…").frame(height: 240)
            }
            headline(item)
            facts(item)
            actions(item)
            techLine(item)
            if let e = model.error { ErrorBanner(e) { Task { await model.load() } } }
            overview(item)
            ForEach(PluginHost.shared.detailSections) { section in
                if let v = section.content(item) { v.frame(width: textWidth, alignment: .leading) }
            }
            if model.loadingItem && item.people.isEmpty {
                ProgressView().controlSize(.small).padding(.vertical, 8)
            }
            shelves(item)
            information(item)
        }
        .frame(width: columnWidth, alignment: .leading)
    }

    @ViewBuilder private func headline(_ item: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if item.kind == .episode, let s = item.seriesTitle {
                Button {
                    if let id = item.seriesId {
                        AppState.shared.push(.item(MediaItem(ref: ItemRef(serverId: item.ref.serverId, itemId: id), kind: .series, title: s)))
                    }
                } label: {
                    Text(s).font(.title3.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                }
                .buttonStyle(.plain)
            }
            if let logo = logoURL(item) {
                LogoView(url: logo, title: item.title, width: min(textWidth, 420))
            } else {
                Text(item.kind == .episode ? [item.episodeLabel, item.title].compactMap { $0 }.joined(separator: " · ") : item.title)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Theme.onBackground)
                    .lineLimit(3)
                    .frame(width: textWidth, alignment: .leading)
            }
            if let o = item.originalTitle, o != item.title {
                Text(o).font(.callout).foregroundStyle(Theme.tertiaryText).lineLimit(1)
            }
        }
    }

    private func logoURL(_ item: MediaItem) -> URL? {
        guard item.kind != .episode, let c = model.client, item.images[.logo] != nil || item.imageFallbackTags[.logo] != nil else { return nil }
        return c.imageURL(for: item, kind: .logo, maxWidth: 840)
    }

    private func facts(_ item: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let parts: [String] = [
                item.year.map(String.init),
                item.officialRating,
                Format.runtime(item.runtime),
                item.kind == .series ? item.childCount.map { "\($0) 季" } : nil,
            ].compactMap { $0 }
            if !parts.isEmpty {
                Text(parts.joined(separator: "  ·  ")).font(.callout.weight(.medium)).foregroundStyle(Theme.secondaryText)
            }
            if !item.genres.isEmpty {
                Text(item.genres.prefix(5).joined(separator: ", ")).font(.callout).foregroundStyle(Theme.secondaryText)
            }
            let badges = PluginHost.shared.detailBadges.compactMap { $0.content(item) }
            if item.communityRating != nil || item.criticRating != nil || !badges.isEmpty || item.isHDR {
                // FlowLayout proposes each chip its ideal size: a plugin's badge keeps its full width.
                FlowLayout(spacing: 12, lineSpacing: 6) {
                    if let r = item.communityRating {
                        Label(String(format: "%.1f", r), systemImage: "star.fill")
                            .labelStyle(.titleAndIcon)
                            .font(.callout.weight(.semibold))
                    }
                    if let c = item.criticRating {
                        Label("\(Int(c))%", systemImage: "rosette").font(.callout.weight(.semibold))
                    }
                    if item.isHDR { BadgeView(text: "HDR") }
                    ForEach(Array(badges.enumerated()), id: \.offset) { $0.element }
                }
                .frame(width: textWidth, alignment: .leading)
                .foregroundStyle(Theme.onBackground)
            }
        }
    }

    private func actions(_ item: MediaItem) -> some View {
        let target = model.playTarget?.current
        let starting = UserStateOverrides.shared.starting
        return HStack(spacing: 10) {
            if let target {
                let resume = target.progress != nil && !target.user.played
                let label: String = {
                    if target.ref != item.ref, let l = target.episodeLabel { return resume ? "继续 \(l)" : l }
                    return resume ? "继续播放" : "播放"
                }()
                PrimaryCapsuleButton(label, progress: resume ? target.progress : nil, busy: starting == target.ref) {
                    Task { await Actions.play(target) }
                }
                if resume {
                    CircleIconButton("gobackward", help: "从头播放") { Task { await Actions.play(target, resume: false) } }
                }
            } else if model.loadingItem || model.loadingEpisodes || (model.hasEpisodes && model.episodes.isEmpty && model.episodesError == nil) {
                PrimaryCapsuleButton("播放", busy: true) {}
                    .disabled(true)
            }
            if item.kind != .person {
                CircleIconButton(item.user.played ? "checkmark.circle.fill" : "checkmark.circle",
                                 help: item.user.played ? "标记为未看" : "标记为看过", active: item.user.played) {
                    Task { await Actions.setPlayed(item, !item.user.played) }
                }
                CircleIconButton(item.user.favorite ? "heart.fill" : "heart", help: item.user.favorite ? "取消收藏" : "收藏",
                                 active: item.user.favorite) {
                    Task { await Actions.setFavorite(item, !item.user.favorite) }
                }
            }
            Menu {
                ItemContextMenu(item: item)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(Theme.onBackground.opacity(0.12), in: Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("更多")
        }
    }

    @ViewBuilder private func techLine(_ item: MediaItem) -> some View {
        let res: String? = {
            guard let w = item.width else { return nil }
            if w >= 3800 { return "4K" }
            if w >= 1900 { return "1080p" }
            if w >= 1200 { return "720p" }
            return item.height.map { "\($0)p" }
        }()
        let parts = [res, item.videoCodec?.uppercased(), item.isHDR ? "HDR" : nil, item.audioCodec?.uppercased()].compactMap { $0 }
        if !parts.isEmpty {
            Text(parts.joined(separator: " · ")).font(.callout.weight(.semibold)).foregroundStyle(Theme.onBackground)
        }
    }

    @ViewBuilder private func overview(_ item: MediaItem) -> some View {
        if let tag = item.taglines.first, !tag.isEmpty {
            Text(tag).font(.callout.italic()).foregroundStyle(Theme.secondaryText).frame(width: textWidth, alignment: .leading)
        }
        if let o = item.overview, !o.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(o)
                    .font(.callout)
                    .lineSpacing(2)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(overviewExpanded ? nil : 4)
                    .textSelection(.enabled)
                if o.count > 160 {
                    Button(overviewExpanded ? "收起" : "更多") { withAnimation(.snappy) { overviewExpanded.toggle() } }
                        .buttonStyle(.plain)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Theme.onBackground)
                }
            }
            .frame(width: textWidth, alignment: .leading)
        }
    }

    @ViewBuilder private func shelves(_ item: MediaItem) -> some View {
        let cast = item.people.filter { ($0.type ?? "Actor").lowercased() != "director" || true }
        VStack(alignment: .leading, spacing: dimens.sectionSpacing) {
            if !cast.isEmpty {
                ShelfRow("演员表") {
                    ForEach(cast.prefix(40)) { p in PersonCard(serverId: item.ref.serverId, person: p) }
                }
            }
            if !model.children.isEmpty {
                ShelfRow("包含的内容 · \(model.children.count)") {
                    ForEach(model.children) { ItemCard(item: $0) }
                }
            }
            if !model.similar.isEmpty {
                ShelfRow("更多类似内容") {
                    ForEach(model.similar) { ItemCard(item: $0) }
                }
            }
        }
        .environment(\.dimens.screenPadding, 0)
        .padding(.vertical, 6)
    }

    @ViewBuilder private func information(_ item: MediaItem) -> some View {
        let rows: [(String, String)] = [
            ("制作公司", item.studios.prefix(3).joined(separator: ", ")),
            ("首映", Format.date(item.premiereDate) ?? ""),
            ("年龄分级", item.officialRating ?? ""),
            ("导演", item.people.filter { $0.type?.lowercased() == "director" }.map(\.name).joined(separator: ", ")),
        ].filter { !$0.1.isEmpty }
        if !rows.isEmpty {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                ForEach(rows, id: \.0) { r in
                    GridRow {
                        Text(r.0).foregroundStyle(Theme.tertiaryText)
                        Text(r.1).foregroundStyle(Theme.secondaryText).textSelection(.enabled)
                    }
                }
            }
            .font(.callout)
            .frame(width: textWidth, alignment: .leading)
        }
    }
}

struct LogoView: View {
    let url: URL
    let title: String
    let width: CGFloat
    @State private var failed = false
    var body: some View {
        if failed {
            Text(title).font(.system(size: 34, weight: .bold)).lineLimit(3)
        } else {
            ArtworkLogo(url: url, failed: $failed)
                .frame(maxWidth: width, maxHeight: 130, alignment: .leading)
                .accessibilityLabel(title)
        }
    }
}

struct PersonCard: View {
    let serverId: String
    let person: Person
    var body: some View {
        let url = ServerManager.shared.client(serverId)?.personImageURL(person, maxWidth: 240)
        VStack(spacing: 5) {
            Button { AppState.shared.push(.person(serverId: serverId, person: person)) } label: {
                ArtworkImage(url, size: CGSize(width: 96, height: 96), symbol: "person.fill")
                    .frame(width: 96, height: 96)
                    .clipShape(Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(CardButtonStyle(circular: true))
            Text(person.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(person.role ?? person.type ?? " ").font(.caption).foregroundStyle(Theme.tertiaryText).lineLimit(1)
        }
        .frame(width: 104)
        .help([person.name, person.role].compactMap { $0 }.joined(separator: " · "))
    }
}
