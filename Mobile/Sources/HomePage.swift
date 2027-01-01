import ArohaCore
import ArohaDesign
import ArohaPages
import ArohaPluginSDK
import SwiftUI

struct HomePage: View {
    private var shell: Shell { .shared }
    private var home: HomeModel { .shared }
    private var feed: Feed { .shared }
    @State private var stage = FeedStage()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        GeometryReader { space in
            let full = space.size.height + space.safeAreaInsets.top + space.safeAreaInsets.bottom, height = min(max(full * 0.7, 400), 600)
            let showsFeed = shell.showsFeed && !feed.items.isEmpty
            // Its place is kept while it loads, or the shelves would jump down below the finger.
            let awaitsFeed = shell.showsFeed && feed.isAwaited && !ServerManager.shared.accounts.isEmpty
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if showsFeed {
                        FeedHero(stage: stage, items: feed.items, width: space.size.width, height: height, full: full)
                    } else if awaitsFeed {
                        LoadingStateView().frame(width: space.size.width, height: height)
                    } else {
                        PageTitle(title: "首页").padding(.top, space.safeAreaInsets.top).besideBar()
                    }
                    Group { if ServerManager.shared.accounts.isEmpty { NoServer() } else { shelves } }.besideBar()
                }
                .padding(.bottom, shell.end)
                .tucksBar()
                .background {
                    // Pulled down, the picture fills the phone. Pushed up, it goes back.
                    ScrollPull { speed, isAtTop in
                        guard showsFeed, shell.level == 0 else { return false }
                        return stage.pull < 0.5 ? isAtTop && speed.height > abs(speed.width) : -speed.height > abs(speed.width)
                    } drag: { stage.pulled($0, room: full - height) }
                }
            }
            .scrollIndicators(.hidden)
            .scrollDisabled(stage.isPulled)
            .ignoresSafeArea(edges: .top)
            .background {
                ZStack {
                    PageBackground()
                    if showsFeed, shell.takesColor {
                        FeedTint(at: stage.at, tints: feed.items.map { feed.look($0).tint })
                        LinearGradient(stops: [.init(color: Theme.background.opacity(0.12), location: 0.34), .init(color: Theme.background, location: 0.96)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                }
                .ignoresSafeArea()
            }
            .overlay(alignment: .topTrailing) {
                RoundButton(.layout, "编辑首页") { shell.open(.editHome) }.padding(.trailing, 14).padding(.top, 6)
                    .opacity(shell.isPosing ? 0 : 1).allowsHitTesting(!shell.isPosing).animation(Motion.appear, value: shell.isPosing)
            }
            .onChange(of: showsFeed) { if !showsFeed { stage.settle(0) } }
        }
        .task(id: ServerManager.shared.accounts.map(\.id)) { await load() }
        .onChange(of: phase) { if phase == .active { Task { await load() } } }
        .onDisappear { stage.settle(0) }
    }

    private func load() async {
        async let shelves: Void = home.load(force: false, silent: home.everLoaded)
        async let picks: Void = feed.load()
        _ = await (shelves, picks)
    }

    @ViewBuilder private var shelves: some View {
        let failed = ServerManager.shared.accounts.filter { home.servers[$0.id]?.error != nil }
        if !failed.isEmpty {
            ErrorBanner("连不上 " + failed.map(\.effectiveName).joined(separator: "、")) { Task { await home.reconnect() } }
                .padding(.horizontal, 20).padding(.vertical, 8)
        }
        if !home.everLoaded { LoadingStateView().frame(height: 200) }
        let offered = PhoneHome.shared.order.filter(\.isOffered), shown = offered.filter { !PhoneHome.shared.isHidden($0) }
        let added = PluginHost.shared.homeShelves.filter { !PhoneHome.shared.isHidden($0.phoneKey) }
        if shown.isEmpty, added.isEmpty {
            Text("首页栏目都收起来了").font(.system(size: 15)).foregroundStyle(Theme.tertiaryText).frame(maxWidth: .infinity).padding(.vertical, 40)
        }
        ForEach(shown, id: \.self) { shelf($0) }
        ForEach(added) { shelf in if let view = shelf.content() { view.padding(.vertical, 10) } }
    }

    @ViewBuilder private func shelf(_ shelf: PhoneHome.Shelf) -> some View {
        switch shelf {
        case .resume:
            let items = home.merged(.continueWatching)
            if !items.isEmpty {
                ShelfTitle(title: shelf.title) { shell.path.append(.resume) }
                Shelf { ForEach(items) { ResumeTile(item: $0) } }.padding(.bottom, 14)
            }
        case .next:
            let items = home.merged(.nextUp)
            if !items.isEmpty {
                ShelfTitle(title: shelf.title) { shell.go(.page(.module(.watching))) }
                Shelf { ForEach(items) { PosterTile(item: $0, width: PosterTile.onShelf, note: $0.nextNote) } }.padding(.bottom, 14)
            }
        case .libraries:
            let all = libraries
            if !all.isEmpty {
                ShelfTitle(title: shelf.title) { shell.go(.page(.libraries)) }
                Shelf { ForEach(all, id: \.library.id) { LibraryTile(library: $0.library, items: $0.items) } }.padding(.bottom, 14)
            }
        case .latest:
            let items = PhoneHome.latest(libraries.map(\.items))
            if !items.isEmpty {
                ShelfTitle(title: shelf.title) { shell.path.append(.items(shelf.title, items)) }
                Shelf { ForEach(items.prefix(20)) { PosterTile(item: $0, width: PosterTile.onShelf) } }.padding(.bottom, 14)
            }
        }
    }

    /// Those that are shown, with what was added to them last.
    private var libraries: [(library: Library, items: [MediaItem])] {
        var added: [String: [MediaItem]] = [:]
        for (account, sections) in home.perServer() {
            for section in sections { if let id = section.libraryId { added[account.id + "/" + id, default: []] += section.items } }
        }
        return ServerManager.shared.accounts.flatMap { LibraryStore.shared.orderedLibraries(of: $0.id) }.filter(\.holdsFilms)
            .map { ($0, added[$0.id] ?? []) }
    }
}

extension MediaItem {
    /// Below the next episode of a show.
    var nextNote: String? { index.map { "第 \($0) 集可以看了" } }
}

/// A library as three of its newest covers.
struct LibraryTile: View {
    let library: Library
    let items: [MediaItem]

    var body: some View {
        Button { Shell.shared.path.append(.library(library)) } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    Theme.onBackground.opacity(0.07)
                    if items.count > 2 {
                        cover(items[0], x: 14, y: 24, angle: -7)
                        cover(items[1], x: 86, y: 24, angle: 7)
                        cover(items[2], x: 49, y: 13, angle: 0)
                    }
                }
                .frame(width: 164, height: 104)
                .clipShape(RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
                Text(library.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.onBackground).lineLimit(1).padding(.top, 9)
            }
            .frame(width: 164)
        }
        .buttonStyle(PressStyle())
    }

    private func cover(_ item: MediaItem, x: Double, y: Double, angle: Double) -> some View {
        ArtworkImage(PosterTile.poster(item), size: CGSize(width: 66, height: 99))
            .frame(width: 66, height: 99)
            .clipShape(RoundedRectangle(cornerRadius: 8 * ThemeState.shared.skin.roundness, style: .continuous))
            .shadow(color: Theme.shadow.opacity(0.45), radius: 9, y: 6)
            .rotationEffect(.degrees(angle))
            .offset(x: x, y: y)
    }
}

// MARK: - Recommendations

/// What the top of the home page suggests: unwatched shows and films out of all servers, the same for a whole day.
@MainActor @Observable
final class Feed {
    static let shared = Feed()

    private struct Saved: Codable, Sendable {
        var day: String
        var servers: [String]
        var items: [MediaItem]
    }

    private(set) var items: [MediaItem] = []
    /// Until the servers have answered once, also when they have nothing to suggest.
    private(set) var isAwaited = true
    private var looks: [String: ArtworkLook] = [:]
    @ObservationIgnored private var loaded: Saved?
    private static let key = "phone/feed"

    func look(_ item: MediaItem) -> ArtworkLook { looks[item.id] ?? .plain }

    func load() async {
        let servers = ServerManager.shared.accounts.map(\.id), day = Date().formatted(.iso8601.year().month().day())
        func isCurrent(_ saved: Saved) -> Bool { saved.day == day && saved.servers == servers }
        // Perhaps still on its way to the screen, in an earlier call. That one gives up the place.
        if let loaded, isCurrent(loaded) { return }
        defer { if !Task.isCancelled { isAwaited = servers.isEmpty } }
        if let saved = await MediaCache.shared.valueAsync(Saved.self, key: Self.key), isCurrent(saved) {
            loaded = saved
            return await show(saved.items)
        }
        items.removeAll { !servers.contains($0.ref.serverId) }
        var found: [MediaItem] = []
        await withTaskGroup(of: [MediaItem].self) { group in
            for client in ServerManager.shared.allClients {
                group.addTask {
                    var query = ItemQuery(kinds: [.series, .movie], sort: .random, limit: 60)
                    query.unplayedOnly = true
                    return (try? await client.items(query).items) ?? []
                }
            }
            for await answer in group {
                found += answer
                // A slow server doesn't keep the others waiting, nor does it change what is already being looked at.
                if items.isEmpty { await show(Self.best(found)) }
            }
        }
        guard !Task.isCancelled, !items.isEmpty else { return }
        let saved = Saved(day: day, servers: servers, items: items)
        loaded = saved
        MediaCache.shared.store(saved, key: Self.key)
    }

    /// Only what has a wide picture and a text. Animation, a title drawn for it and a good rating come first.
    private static func best(_ items: [MediaItem]) -> [MediaItem] {
        func score(_ item: MediaItem) -> Double {
            let isAnimated = item.genres.contains { ["动画", "Animation", "Anime", "アニメ"].contains($0) }
            return (item.communityRating ?? 5) / 10 + (item.images[.logo] == nil ? 0 : 1) + (isAnimated ? 1 : 0)
        }
        var titles = Set<String>()
        return items.filter { ($0.images[.backdrop] ?? $0.backdrops.first) != nil && $0.overview?.isEmpty == false }
            .sorted { score($0) > score($1) }.filter { titles.insert($0.title).inserted }.prefix(6).shuffled()
    }

    private func show(_ picks: [MediaItem]) async {
        // The first picture comes with its colour, instead of changing it a moment later. A slow one isn't waited for.
        let (over, end) = AsyncStream.makeStream(of: Void.self)
        let first = Task {
            if let first = picks.first { await learn(first) }
            end.finish()
        }
        let limit = Task {
            try? await Task.sleep(for: .seconds(1))
            end.finish()
        }
        for await _ in over {}
        limit.cancel()
        items = picks
        await withTaskGroup(of: Void.self) { group in for item in picks.dropFirst() { group.addTask { await self.learn(item) } } }
        await first.value
    }

    private func learn(_ item: MediaItem) async {
        guard looks[item.id] == nil, let url = ServerManager.shared.client(item.ref.serverId)?.imageURL(for: item, kind: .backdrop, maxWidth: 320),
              let look = await ArtworkLook.of(url) else { return }
        withAnimation(Motion.appear) { looks[item.id] = look }
    }
}

/// Where the recommendations stand: 1.4 is between the second and the third. It goes on past the last one, to the first.
@MainActor @Observable
final class FeedStage {
    var at = 0.0
    var isDragged = false
    /// What is on screen, also in the middle of an animation.
    @ObservationIgnored var shown = 0.0

    /// How far the picture is pulled down: with 1 it fills the phone.
    private(set) var pull = 0.0
    private(set) var isPulled = false
    @ObservationIgnored private var pullStart = 0.0

    func pulled(_ drag: TouchArea.Drag, room: Double) {
        if drag.phase == .began { pullStart = pull }
        // Also as the finger leaves: on a busy phone the last stretch comes only with that.
        if drag.phase != .cancelled {
            let raw = pullStart + drag.moved.height / room
            set(raw > 1 ? 1 + (raw - 1) * 0.1 : max(0, raw))
        }
        if drag.phase == .ended || drag.phase == .cancelled {
            settle(pull + drag.speed.height / room * 0.15 > (pullStart < 0.5 ? 0.35 : 0.75) ? 1 : 0)
        }
    }

    func settle(_ pull: Double) {
        guard pull != self.pull else { return }
        withAnimation(.interpolatingSpring(stiffness: 230, damping: 28)) { set(pull) }
    }

    private func set(_ pull: Double) {
        self.pull = pull
        if isPulled != (pull > 0) { isPulled = pull > 0 }
        if Shell.shared.isPosing != (pull > 0.2) { Shell.shared.isPosing = pull > 0.2 }
    }
}

private struct FeedHero: View {
    let stage: FeedStage
    let items: [MediaItem]
    let width: Double
    let height: Double
    /// Of the phone.
    let full: Double

    @Environment(\.scenePhase) private var phase
    @Environment(\.isCovered) private var isCovered
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isInView = true
    @State private var waited = 0.0
    @State private var start = 0.0
    @State private var isAsked = false
    private var shell: Shell { .shared }

    private struct Beat: Hashable { let at: Double, runs: Bool }

    var body: some View {
        let runs = shell.feedMoves && !reduceMotion && !stage.isDragged && !stage.isPulled && isInView && !isCovered && phase == .active && items.count > 1
            && shell.level == 0 && shell.path.isEmpty
        let pull = stage.pull, size = CGSize(width: width, height: height + (full - height) * pull)
        ZStack(alignment: .bottom) {
            FeedPictures(at: stage.at, stage: stage, items: items, looks: items.map(Feed.shared.look), size: size, full: full, fills: pull)
            LinearGradient(colors: [Theme.Artwork.shade.opacity(0.34), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 110).frame(maxHeight: .infinity, alignment: .top)
            Group {
                FeedWords(at: stage.at, items: items, width: width).padding(.bottom, 34)
                FeedDots(at: stage.at, waited: runs ? waited : 1, count: items.count)
                    .frame(width: max(0, width - (shell.isWide ? 208 : 0)), alignment: shell.isWide ? .leading : .center).padding(.bottom, 12)
            }
            .opacity(max(0, 1 - pull * 1.8))
            Text("长按保存　上滑收起").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.Artwork.ink)
                .padding(.top, 70).padding(.bottom, 34).frame(maxWidth: .infinity)
                .background(LinearGradient(colors: [.clear, Theme.Artwork.shade.opacity(0.55)], startPoint: .top, endPoint: .bottom))
                .opacity(max(0, pull * 4 - 3))
            TouchArea(delay: 0.38, tap: { _ in if stage.pull > 0.5 { stage.settle(0) } else { shell.open(items[index]) } },
                      hold: { phase, _ in if phase == .began, stage.pull > 0.9 { isAsked = true } }, drag: dragged,
                      mayDrag: { abs($0.width) > abs($0.height) })
        }
        .frame(width: size.width, height: size.height)
        .sensoryFeedback(.impact(weight: .medium), trigger: isAsked) { $1 }
        .confirmationDialog(items[index].title, isPresented: $isAsked) {
            Button("保存到相册") { save(items[index]) }
            Button("查看这部") {
                stage.settle(0)
                shell.open(items[index])
            }
        }
        .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY > -140 } action: { isInView = $0 }
        .task(id: Beat(at: stage.at, runs: runs)) {
            waited = 0
            guard runs else { return }
            withAnimation(.linear(duration: 6)) { waited = 1 }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { withAnimation(.interpolatingSpring(stiffness: 46, damping: 13.5)) { stage.at = stage.at.rounded() + 1 } }
        }
        .accessibilityElement()
        .accessibilityLabel("推荐：\(items[index].title)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { shell.open(items[index]) }
        .accessibilityAction(named: "保存剧照") { save(items[index]) }
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: stage.at = stage.at.rounded() + 1
            case .decrement: stage.at = stage.at.rounded() - 1
            @unknown default: break
            }
        }
    }

    private var index: Int { let i = Int(stage.at.rounded()) % items.count; return i < 0 ? i + items.count : i }

    private func save(_ item: MediaItem) {
        guard let url = ShowPage.backdrop(item, width: width) else { return }
        Task {
            do {
                try await Album.add(pictureAt: url)
                shell.message = "已存到相册"
            } catch { shell.message = "没存下来：\(error.localizedDescription)" }
        }
    }

    private func dragged(_ drag: TouchArea.Drag) {
        switch drag.phase {
        case .began:
            // Caught in the middle of a move, it goes on from there.
            start = stage.shown
            stage.isDragged = true
            stage.at = start
        case .moved: stage.at = start - drag.moved.width / width
        case .ended:
            // On a busy phone the last stretch comes only as the finger leaves.
            stage.at = start - drag.moved.width / width
            ended(drag.speed.width)
        case .cancelled: ended(0)
        }
    }

    private func ended(_ velocity: Double) {
        let speed = -velocity / width, from = start.rounded()
        let target = min(max((stage.at + min(max(speed * 0.22, -0.6), 0.6)).rounded(), from - 1), from + 1)
        let rest = target - stage.at
        withAnimation(.interpolatingSpring(stiffness: 190, damping: 27, initialVelocity: abs(rest) > 0.001 ? min(max(speed, -5), 5) / rest : 0)) {
            stage.at = target
        }
        stage.isDragged = false
    }
}

private func distance(of index: Int, from at: Double, _ count: Int) -> Double {
    guard count > 1 else { return Double(index) - at }
    let n = Double(count), d = (Double(index) - at).truncatingRemainder(dividingBy: n)
    let up = d < 0 ? d + n : d
    return up > n / 2 ? up - n : up
}

private struct FeedPictures: View, @MainActor Animatable {
    var at: Double
    let stage: FeedStage
    let items: [MediaItem]
    let looks: [ArtworkLook]
    let size: CGSize
    /// The height of the phone, which the picture can be pulled to.
    let full: Double
    /// With 1 it doesn't fade towards its foot.
    let fills: Double

    var animatableData: Double {
        get { at }
        set { at = newValue }
    }

    var body: some View {
        let _ = stage.shown = at
        ZStack {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let d = distance(of: index, from: at, items.count)
                // The one after next is there already, so that its picture is loaded in time.
                if abs(d) < 1.6 {
                    // The picture lags behind its window.
                    FocusedArtwork(ShowPage.backdrop(item, width: size.width), focus: looks[index].focus, tallest: full)
                        .frame(width: size.width * 1.24, height: size.height)
                        .scaleEffect(1 + min(abs(d), 1) * 0.05)
                        .offset(x: -d * size.width * 0.46)
                        .frame(width: size.width, height: size.height)
                        .clipped()
                        .offset(x: d * size.width)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .overlay { ArtworkShade().opacity(1 - min(fills, 1)) }
        .mask {
            LinearGradient(stops: [.init(color: .black, location: 0.52), .init(color: .black.opacity(0.72), location: 0.68),
                                   .init(color: .black.opacity(0.2), location: 0.84), .init(color: .clear, location: 0.95)],
                           startPoint: .top, endPoint: .bottom)
                .overlay(Color.black.opacity(min(fills, 1)))
        }
        .visualEffect { content, proxy in
            // Pulled down it grows from the top, scrolled up it stays behind and fades.
            let y = proxy.frame(in: .scrollView).minY
            return content
                .scaleEffect(y > 0 ? 1 + y / 420 : 1, anchor: .top)
                .offset(y: y > 0 ? -y : -y * 0.38)
                .opacity(1 + min(y, 0) / 460)
        }
    }
}

private struct FeedTint: View, @MainActor Animatable {
    var at: Double
    let tints: [SIMD3<Double>]

    var animatableData: Double {
        get { at }
        set { at = newValue }
    }

    var body: some View {
        let count = tints.count, low = at.rounded(.down), index = ((Int(low) % count) + count) % count
        let a = tints[index], b = tints[(index + 1) % count]
        ArtworkLook.color(a + (b - a) * (at - low))
    }
}

/// The titles stay where they are, and the edge between two pictures wipes one away and uncovers the other.
private struct FeedWords: View, @MainActor Animatable {
    var at: Double
    let items: [MediaItem]
    let width: Double

    var animatableData: Double {
        get { at }
        set { at = newValue }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let d = distance(of: index, from: at, items.count)
                if abs(d) < 1 {
                    let drift = d * width * 0.1, edge = d * width - 24 - drift
                    ShowWords(item: item, says: true)
                        .wordsPlace(in: width)
                        .clipShape(Between(left: d > 0 ? edge : -30, right: d < 0 ? edge + width : width))
                        .offset(x: drift)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private struct Between: Shape {
        let left: Double, right: Double
        func path(in rect: CGRect) -> Path {
            Path(CGRect(x: left, y: -30, width: max(0, right - left), height: rect.height + 60))
        }
    }
}

private struct FeedDots: View, @MainActor Animatable {
    var at: Double
    var waited: Double
    let count: Int

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(at, waited) }
        set { (at, waited) = (newValue.first, newValue.second) }
    }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { index in
                let near = max(0, 1 - abs(distance(of: index, from: at, count))), width = 6 + near * 20
                Capsule().fill(Theme.onBackground.opacity(0.3))
                    .overlay(alignment: .leading) { Capsule().fill(Theme.Artwork.ink).frame(width: near > 0.5 ? width * waited : 0) }
                    .clipShape(Capsule())
                    .frame(width: width, height: 6)
            }
        }
        .allowsHitTesting(false)
    }
}
