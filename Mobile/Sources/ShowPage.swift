import ArohaBangumi
import ArohaCore
import ArohaDesign
import ArohaPages
import ArohaPlayer
import ArohaPluginSDK
import SwiftUI

/// A show or a film.
struct ShowPage: View {
    @State private var model: DetailModel
    @State private var look = ArtworkLook.plain
    @State private var isTextOpen = false
    /// What Bangumi has on a season of it, or on the film.
    @State private var subject: (season: String?, info: BangumiSeriesInfo)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.windowButtons) private var windowButtons

    init(item: MediaItem, season: String? = nil) {
        let model = DetailModel(item: item)
        model.seasonId = season
        _model = State(initialValue: model)
    }

    var body: some View {
        let item = model.item.current
        let isWide = Shell.shared.isWide
        GeometryReader { space in
            let height = min(max((space.size.height + space.safeAreaInsets.top + space.safeAreaInsets.bottom) * 0.7, 400), 600) * 0.78
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    cover(item, size: CGSize(width: space.size.width, height: height))
                    Group {
                        actions(item).padding(.horizontal, 20).padding(.top, 16)
                        if let text = item.overview, !text.isEmpty {
                            Text(text)
                                .font(.system(size: 14)).lineSpacing(5).foregroundStyle(Theme.secondaryText)
                                .lineLimit(isTextOpen ? nil : 2)
                                .frame(maxWidth: isWide ? 680 : .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .onTapGesture { withAnimation(Motion.expand) { isTextOpen.toggle() } }
                                .padding(.horizontal, 20).padding(.top, 14)
                        }
                        if let error = model.error ?? model.episodesError {
                            ErrorBanner(error) { Task { await model.load() } }.padding(.horizontal, 20).padding(.top, 14)
                        }
                    }
                    .besideBar()
                    if model.hasEpisodes { Episodes(model: model, width: space.size.width, side: 20 + Shell.shared.inset, tint: look.tint) }
                    Group {
                        // What installed modules have to say about it.
                        let sections = PluginHost.shared.detailSections.compactMap { section in section.content(item).map { (id: section.id, view: $0) } }
                        ForEach(sections, id: \.id) { $0.view.padding(.horizontal, 20).padding(.top, 20) }
                            .environment(\.detailSeason, model.selectedSeason)
                        if !model.similar.isEmpty {
                            ShelfTitle(title: "相似作品").padding(.top, 14)
                            Shelf { ForEach(model.similar) { PosterTile(item: $0, width: PosterTile.onShelf) } }
                        }
                    }
                    .besideBar()
                }
                .padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
            .ignoresSafeArea(edges: .top)
            .background {
                ZStack {
                    PageBackground()
                    ArtworkLook.color(look.tint)
                    LinearGradient(stops: [.init(color: Theme.background.opacity(0.12), location: 0.34), .init(color: Theme.background, location: 0.96)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .ignoresSafeArea()
            }
            .overlay(alignment: .topLeading) { RoundButton(.back, "返回") { dismiss() }.padding(.leading, max(isWide ? 30 : 14, windowButtons + 8)).padding(.top, 6) }
        }
        .task { await model.load() }
        .task(id: Self.backdrop(model.item, width: 100)) {
            guard let url = ServerManager.shared.client(model.item.ref.serverId)?.imageURL(for: model.item, kind: .backdrop, maxWidth: 320),
                  let found = await ArtworkLook.of(url) else { return }
            withAnimation(Motion.appear) { look = found }
        }
        .task(id: subjectKey) { await findSubject() }
        .onReceive(NotificationCenter.default.publisher(for: .arohaPlaybackDidStop)) { _ in Task { await model.load() } }
        .onChange(of: PlayerModel.shared.request?.item?.ref) {
            // The next episode may have begun another season meanwhile.
            guard let episode = PlayerModel.shared.request?.item, episode.kind == .episode, episode.ref.serverId == model.item.ref.serverId,
                  episode.seriesId == model.seriesId, let season = episode.seasonId, model.seasons.contains(where: { $0.ref.itemId == season }) else { return }
            model.selectSeason(season)
        }
    }

    /// Wide, for a place `width` points across that shows only a tall piece of it.
    static func backdrop(_ item: MediaItem, width: Double) -> URL? {
        guard let client = ServerManager.shared.client(item.ref.serverId) else { return nil }
        return client.imageURL(for: item, kind: .backdrop, maxWidth: 1920) ?? client.imageURL(for: item, kind: .thumb, maxWidth: 1280)
            ?? client.imageURL(for: item, kind: .primary, maxWidth: 1280)
    }

    private func cover(_ item: MediaItem, size: CGSize) -> some View {
        ZStack(alignment: .bottom) {
            FocusedArtwork(Self.backdrop(item, width: size.width), focus: look.focus)
                .frame(width: size.width, height: size.height)
                .overlay { ArtworkShade() }
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0.45), .init(color: .black.opacity(0.66), location: 0.66),
                                           .init(color: .clear, location: 0.97)], startPoint: .top, endPoint: .bottom)
                }
                .visualEffect { content, proxy in
                    let y = proxy.frame(in: .scrollView).minY
                    return content.scaleEffect(y > 0 ? 1 + y / size.height : 1, anchor: .top).offset(y: y > 0 ? -y : -y * 0.38)
                }
            ShowWords(item: item, says: false).wordsPlace(in: size.width).padding(.bottom, 4)
        }
        .frame(width: size.width, height: size.height)
    }

    private func actions(_ item: MediaItem) -> some View {
        let target = model.playTarget, current = target?.current
        let isStarting = target != nil && UserStateOverrides.shared.starting == target?.ref
        return HStack(spacing: 10) {
            Button { if let target { Shell.shared.play(target) } } label: {
                HStack(spacing: 8) {
                    if isStarting || (target == nil && (model.loadingItem || model.loadingEpisodes)) {
                        ProgressView().tint(Theme.onAccent)
                    } else {
                        Image(systemName: "play.fill").font(.system(size: 14))
                    }
                    Text(label(current)).font(.system(size: 16, weight: .semibold)).monospacedDigit()
                }
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: Shell.shared.isWide ? 250 : .infinity).frame(height: 50)
                .background(Theme.accent)
                .overlay(alignment: .bottomLeading) {
                    if let progress = current?.shownProgress {
                        GeometryReader { Theme.onAccent.opacity(0.32).frame(width: $0.size.width * progress) }.frame(height: 3)
                    }
                }
                .clipShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .disabled(target == nil || isStarting)
            Button { Task { await Actions.setFavorite(item, !item.user.favorite) } } label: {
                circle(item.user.favorite ? "heart.fill" : "heart").contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(PressStyle(scale: 0.88))
            .sensoryFeedback(.impact(weight: .light), trigger: item.user.favorite)
            .accessibilityLabel(item.user.favorite ? "取消收藏" : "收藏")
            Menu {
                Button(item.user.played ? "标为未看" : "标为已看", systemImage: item.user.played ? "eye.slash" : "checkmark") {
                    Task { await Actions.setPlayed(item, !item.user.played) }
                }
                if let target, current?.resumes == true {
                    Button("从头播放", systemImage: "gobackward") { Shell.shared.play(target, resume: false) }
                }
                DownloadButton(item: item)
                collecting
            } label: { circle("ellipsis") }
            .accessibilityLabel("更多")
        }
    }

    // MARK: 追番

    private var subjectKey: String {
        let store = BangumiStore.shared
        return "\(PhoneModules.shared.isOn(.watching))#\(model.selectedSeason?.id ?? "")#\(model.item.providerIds.count)#\(store.user ?? "")#\(store.detailRevision)"
    }

    private func findSubject() async {
        guard PhoneModules.shared.isOn(.watching) else { return }
        let store = BangumiStore.shared, season = model.selectedSeason
        await store.loadFromDiskAsync()
        guard store.connected, let ref = await BangumiRefs.ref(for: model.item, selectedSeason: season),
              let info = await store.info(ref), !Task.isCancelled else { return }
        subject = (season?.id, info)
    }

    /// Only for the season on the page: another one is another subject.
    @ViewBuilder private var collecting: some View {
        if PhoneModules.shared.isOn(.watching), BangumiStore.shared.connected, let subject, subject.season == model.selectedSeason?.id {
            let now = BangumiCollection.allCases.first { subject.info.status?.hasPrefix($0.title) == true }
            Menu(now.map { "追番：\($0.title)" } ?? "加入追番", systemImage: "star.square.on.square") {
                Picker("追番", selection: Binding<BangumiCollection?>(get: { now }, set: { if let kind = $0 { collect(subject.info.subject, as: kind) } })) {
                    ForEach(BangumiCollection.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                .pickerStyle(.inline).labelsHidden()
            }
        }
    }

    private func collect(_ id: Int, as kind: BangumiCollection) {
        Task { Shell.shared.message = await BangumiStore.shared.collect(id, as: kind) ?? "已在 Bangumi 标为「\(kind.title)」" }
    }

    private func circle(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.onBackground)
            .frame(width: 50, height: 50).background(Theme.onBackground.opacity(0.13), in: Circle())
    }

    private func label(_ target: MediaItem?) -> String {
        guard let target else { return "播放" }
        let verb = target.resumes ? "继续" : "播放"
        guard target.kind == .episode, let number = target.index else { return target.resumes ? "继续播放" : "播放" }
        return "\(verb)第 \(number) 集"
    }
}

/// The title as it is drawn for the work, with rating, year and genres below.
struct ShowWords: View {
    let item: MediaItem
    let says: Bool
    @State private var hasNoLogo = false

    var body: some View {
        let isWide = Shell.shared.isWide
        VStack(alignment: isWide ? .leading : .center, spacing: 0) {
            if !hasNoLogo, let logo = ServerManager.shared.client(item.ref.serverId)?.imageURL(for: item, kind: .logo, maxWidth: 800) {
                ArtworkLogo(url: logo, failed: $hasNoLogo)
                    .frame(maxWidth: isWide ? 340 : 270, maxHeight: isWide ? 120 : 88, alignment: isWide ? .bottomLeading : .center)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: Theme.Artwork.shade.opacity(0.45), radius: 7, y: 2)
                    .accessibilityLabel(item.title)
            } else {
                Text(item.title)
                    .font(.system(size: isWide ? 38 : 30, weight: .bold)).foregroundStyle(Theme.Artwork.ink)
                    .multilineTextAlignment(isWide ? .leading : .center).lineLimit(2).minimumScaleFactor(0.7)
                    .shadow(color: Theme.Artwork.shade.opacity(0.45), radius: 7, y: 2)
            }
            HStack(spacing: 10) {
                if let rating = item.communityRating, rating > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "star.fill").font(.system(size: 11)).foregroundStyle(Color(rgb: 0xFFC94D))
                        Text(String(format: "%.1f", rating)).monospacedDigit()
                    }
                }
                if let year = item.year { Text(verbatim: "\(year)") }
                ForEach(item.genres.prefix(3), id: \.self) { Text($0) }
            }
            .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.secondaryText).lineLimit(1)
            .padding(.top, 14)
            if says, let text = item.overview {
                Text(text)
                    .font(.system(size: 13)).lineSpacing(4).foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(isWide ? .leading : .center).lineLimit(2).padding(.top, 7)
            }
        }
    }

    /// In the middle of a phone. In a wide window they begin where the page does.
    @ViewBuilder func wordsPlace(in width: Double) -> some View {
        if Shell.shared.isWide {
            frame(maxWidth: 480, alignment: .leading).padding(.leading, Shell.shared.inset - 4).frame(width: max(0, width - 48), alignment: .leading)
        } else {
            frame(width: max(0, width - 48))
        }
    }
}

/// Behind the words at the left of a wide picture.
struct ArtworkShade: View {
    var body: some View {
        if Shell.shared.isWide {
            LinearGradient(stops: [.init(color: Theme.Artwork.shade.opacity(0.5), location: 0), .init(color: .clear, location: 0.58)], startPoint: .leading, endPoint: .trailing)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Episodes

private struct Episodes: View {
    let model: DetailModel
    let width: Double
    /// From the left edge to the first episode.
    let side: Double
    let tint: SIMD3<Double>
    @State private var showsCells = false
    /// The episode at the front of the strip.
    @State private var front = 0
    @State private var isPlaced = false
    @State private var aim = Aim()

    /// The episode to scroll to. `turn` tells apart going to the same one again.
    private struct Aim: Equatable { var index = 0, turn = 0, isAnimated = false }
    private static let mark = "aim"

    private static let size = CGSize(width: 216, height: 122), step = 226.0

    var body: some View {
        let episodes = model.episodes, now = episodes.firstIndex { $0.ref == model.nextUp?.ref } ?? 0
        ScrollViewReader { reader in
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    seasons
                    Text(verbatim: "\(episodes.count) 集").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.tertiaryText).padding(.leading, 9)
                        .opacity(episodes.isEmpty ? 0 : 1)
                    Spacer()
                    if !showsCells, episodes.count > 3 {
                        let isAtEnd = front >= episodes.count - 2
                        tool(isAtEnd ? "arrow.left.to.line" : "arrow.right.to.line", isAtEnd ? "回到正在看的一集" : "到最后一集") {
                            aim = Aim(index: isAtEnd ? now : episodes.count - 1, turn: aim.turn + 1, isAnimated: true)
                        }
                    }
                    tool(showsCells ? "rectangle.split.3x1.fill" : "square.grid.3x3.fill", showsCells ? "显示封面" : "显示集数") {
                        isPlaced = false
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { showsCells.toggle() }
                    }
                }
                .padding(.leading, side).padding(.trailing, 10).padding(.top, 8).frame(height: 56)
                if episodes.isEmpty {
                    if model.loadingEpisodes || model.loadingItem { LoadingStateView().frame(height: Self.size.height) }
                } else if showsCells {
                    cells(episodes, now: now).transition(.opacity.combined(with: .offset(y: 10)))
                } else {
                    strip(episodes).transition(.opacity.combined(with: .offset(y: 10)))
                }
            }
            .onChange(of: aim) { _, aim in
                // Once the strip is laid out.
                Task {
                    withAnimation(aim.isAnimated ? .interpolatingSpring(stiffness: 70, damping: 16.5) : nil) {
                        reader.scrollTo(Self.mark, anchor: .leading)
                    }
                }
            }
            .onChange(of: model.nextUp?.ref, initial: true) { place() }
            .onChange(of: model.seasonId) { isPlaced = false }
            .onChange(of: showsCells) { place() }
        }
    }

    /// The strip opens at the episode to go on with.
    private func place() {
        guard !isPlaced, !showsCells, let index = model.episodes.firstIndex(where: { $0.ref == model.nextUp?.ref }) else { return }
        isPlaced = true
        aim = Aim(index: index, turn: aim.turn + 1)
    }

    @ViewBuilder private var seasons: some View {
        let name = model.selectedSeason?.title ?? "选集"
        if model.seasons.count > 1 {
            Menu {
                Picker("季", selection: Binding(get: { model.seasonId ?? "" }, set: { model.selectSeason($0) })) {
                    ForEach(model.seasons) { Text($0.title).tag($0.ref.itemId) }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(name).font(.system(size: 19, weight: .semibold)).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.tertiaryText)
                }
                .foregroundStyle(Theme.onBackground)
            }
        } else {
            Text(name).font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.onBackground).lineLimit(1)
        }
    }

    private func tool(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.secondaryText)
                .contentTransition(.symbolEffect(.replace)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.88)).accessibilityLabel(label)
    }

    private func strip(_ episodes: [MediaItem]) -> some View {
        let count = episodes.count, side = side, end = max(0, Double(count) * Self.step - 10 + side + 20 - width)
        /// The place in the strip, in episodes. Its end belongs to the last one, although that never reaches the front.
        @Sendable func position(_ offset: Double) -> Double {
            let last = min(max(1 - (end - offset) / Self.step, 0), 1)
            return offset / Self.step + last * (Double(count - 1) - end / Self.step)
        }
        return ScrollView(.horizontal) {
            LazyHStack(spacing: 10) {
                ForEach(Array(episodes.enumerated()), id: \.element.id) { index, episode in
                    EpisodeTile(episode: episode, size: Self.size)
                        .visualEffect { content, proxy in
                            let offset = side + Double(index) * Self.step - proxy.frame(in: .scrollView(axis: .horizontal)).minX
                            let away = min(abs(Double(index) - position(offset)), 1)
                            return content.scaleEffect(1 - away * 0.08, anchor: .leading).brightness(-away * 0.12)
                        }
                        .id(episode.id)
                }
            }
            .padding(.leading, side).padding(.trailing, 20)
            .frame(width: Double(count) * Self.step - 10 + side + 20, alignment: .leading)
            // Scrolling to a cover goes by a guess while the lazy stack hasn't loaded it. The mark's place is exact.
            .background(alignment: .topLeading) {
                Color.clear.frame(width: 1, height: 1).id(Self.mark).padding(.leading, Double(aim.index) * Self.step)
            }
            .onGeometryChange(for: Int.self) { proxy in
                Int(position(-proxy.frame(in: .scrollView(axis: .horizontal)).minX).rounded())
            } action: { front = min(max($0, 0), count - 1) }
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(EpisodeSteps(step: Self.step))
        // The name stands below the picture.
        .frame(height: Self.size.height + 30, alignment: .top)
        .sensoryFeedback(.selection, trigger: front)
    }

    private struct EpisodeSteps: ScrollTargetBehavior {
        let step: Double
        func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
            let end = context.contentSize.width - context.containerSize.width
            guard target.rect.minX < end - step / 2 else { return target.rect.origin.x = max(end, 0) }
            target.rect.origin.x = max(0, (target.rect.minX / step).rounded() * step)
        }
    }

    private func cells(_ episodes: [MediaItem], now: Int) -> some View {
        let columns = Shell.shared.isWide ? [GridItem(.adaptive(minimum: 84), spacing: 8)] : Array(repeating: GridItem(.flexible(), spacing: 8), count: 5)
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(Array(episodes.enumerated()), id: \.element.id) { index, episode in
                let isSeen = episode.current.user.played, shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                Button { Shell.shared.play(episode) } label: {
                    Color.clear.frame(height: 50)
                        .overlay { ArtworkImage(Cards.artwork(episode, shape: .wide, width: 80), size: CGSize(width: 89, height: 50)) }
                        .overlay { ArtworkLook.color(tint).opacity(isSeen ? 0.84 : 0.5) }
                        .overlay {
                            Text(verbatim: "\(episode.index ?? index + 1)").font(.system(size: 17, weight: .bold)).monospacedDigit()
                                .foregroundStyle(Theme.Artwork.ink.opacity(isSeen ? 0.6 : 1)).shadow(color: Theme.Artwork.shade.opacity(0.6), radius: 4, y: 1)
                        }
                        .clipShape(shape)
                        .overlay { if index == now { shape.stroke(Theme.Artwork.ink, lineWidth: 2) } }
                }
                .buttonStyle(PressStyle(scale: 0.93))
                .contextMenu { ItemMenu(item: episode) }
                .accessibilityLabel("第 \(episode.index ?? index + 1) 集" + (isSeen ? "，看过" : ""))
            }
        }
        .padding(.leading, side).padding(.trailing, 20)
    }
}

/// An episode as its picture, with number and name below.
private struct EpisodeTile: View {
    let episode: MediaItem
    let size: CGSize

    var body: some View {
        let current = episode.current
        Button { Shell.shared.play(episode) } label: {
            VStack(alignment: .leading, spacing: 9) {
                ArtworkImage(Cards.artwork(episode, shape: .wide, width: size.width), size: size)
                    .frame(width: size.width, height: size.height)
                    .overlay(alignment: .bottomTrailing) {
                        if let progress = current.shownProgress {
                            ProgressLine(value: progress).padding(.horizontal, 10).padding(.bottom, 9)
                        } else if current.user.played {
                            Glyph(.check, size: 18).foregroundStyle(Theme.Artwork.ink).shadow(color: Theme.Artwork.shade.opacity(0.7), radius: 3, y: 1)
                                .padding(.trailing, 9).padding(.bottom, 8)
                        }
                    }
                    .overlay { if UserStateOverrides.shared.starting == episode.ref { Theme.Artwork.shade.opacity(0.4).overlay { ProgressView().tint(Theme.Artwork.ink) } } }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                HStack(spacing: 8) {
                    if let number = episode.index { Text(verbatim: "\(number)").fontWeight(.bold).monospacedDigit().fixedSize() }
                    Text(episode.title)
                    if DownloadsStore.shared.record(episode.ref)?.state == .done { Glyph(.downloads, size: 15).foregroundStyle(Theme.tertiaryText) }
                }
                .font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.onBackground).lineLimit(1)
            }
            .frame(width: size.width, alignment: .leading)
        }
        .buttonStyle(PressStyle())
        .contextMenu { ItemMenu(item: episode) }
        .accessibilityLabel([episode.index.map { "第 \($0) 集" }, episode.title].compactMap { $0 }.joined(separator: " "))
    }
}
