import ArohaCore
import ArohaDesign
import ArohaPages
import SwiftUI

struct HomePage: View {
    private var shell: Shell { .shared }
    private var home: HomeModel { .shared }
    private var feed: Feed { .shared }
    @State private var stage = FeedStage()

    var body: some View {
        GeometryReader { space in
            let height = min(max((space.size.height + space.safeAreaInsets.top + space.safeAreaInsets.bottom) * 0.7, 400), 600)
            let showsFeed = shell.showsFeed && !feed.items.isEmpty
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if showsFeed {
                        FeedHero(stage: stage, items: feed.items, size: CGSize(width: space.size.width, height: height))
                    } else {
                        PageTitle(title: "首页").padding(.top, space.safeAreaInsets.top)
                    }
                    if ServerManager.shared.accounts.isEmpty { NoServer() } else { shelves }
                }
                .padding(.bottom, 110)
            }
            .scrollIndicators(.hidden)
            .refreshable {
                await home.load(force: true)
                await LibraryStore.shared.load(force: true)
            }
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
                RoundButton("gearshape.fill", "设置") { shell.showsSettings = true }.padding(.trailing, 14).padding(.top, 6)
            }
        }
        .task(id: ServerManager.shared.accounts.map(\.id)) {
            async let shelves: Void = home.load(force: false, silent: home.everLoaded)
            async let picks: Void = feed.load()
            _ = await (shelves, picks)
        }
    }

    @ViewBuilder private var shelves: some View {
        let resume = home.merged(.continueWatching), next = home.merged(.nextUp)
        let failed = ServerManager.shared.accounts.filter { home.servers[$0.id]?.error != nil }
        if !failed.isEmpty {
            ErrorBanner("连不上 " + failed.map(\.effectiveName).joined(separator: "、")) { Task { await home.reconnect() } }
                .padding(.horizontal, 20).padding(.vertical, 8)
        }
        if !home.everLoaded { LoadingStateView().frame(height: 200) }
        if !resume.isEmpty {
            ShelfTitle(title: "继续观看") { shell.path.append(.resume) }
            Shelf { ForEach(resume) { ResumeTile(item: $0) } }.padding(.bottom, 14)
        }
        if !next.isEmpty {
            ShelfTitle(title: "追番") { shell.go(.watching) }
            Shelf { ForEach(next) { PosterTile(item: $0, width: 118, note: $0.nextNote) } }.padding(.bottom, 14)
        }
        let latest = home.perServer().flatMap { entry in entry.sections.map { (account: entry.account, section: $0) } }
        let fans = latest.filter { $0.section.libraryId != nil && $0.section.items.count > 2 }
        if !fans.isEmpty {
            ShelfTitle(title: "媒体库") { shell.go(.libraries) }
            Shelf {
                ForEach(fans, id: \.section.id) { entry in
                    if let library = LibraryStore.shared.library(id: entry.account.id + "/" + entry.section.libraryId!) {
                        LibraryTile(library: library, items: entry.section.items)
                    }
                }
            }
            .padding(.bottom, 14)
        }
        ForEach(latest, id: \.section.id) { entry in
            let several = ServerManager.shared.accounts.count > 1
            ShelfTitle(title: several ? "\(entry.section.title) · \(entry.account.effectiveName)" : entry.section.title) {
                shell.path.append(.items(entry.section.title, entry.section.items))
            }
            Shelf { ForEach(entry.section.items) { PosterTile(item: $0, width: 118) } }.padding(.bottom, 14)
        }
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
    private var looks: [String: ArtworkLook] = [:]
    @ObservationIgnored private var loaded: Saved?
    private static let key = "phone/feed"

    func look(_ item: MediaItem) -> ArtworkLook { looks[item.id] ?? .plain }

    func load() async {
        let servers = ServerManager.shared.accounts.map(\.id), day = Date().formatted(.iso8601.year().month().day())
        func isCurrent(_ saved: Saved) -> Bool { saved.day == day && saved.servers == servers }
        if let loaded, isCurrent(loaded) { return }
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
        // The first picture comes with its colour, instead of changing it a moment later.
        if let first = picks.first { await learn(first) }
        items = picks
        await withTaskGroup(of: Void.self) { group in for item in picks.dropFirst() { group.addTask { await self.learn(item) } } }
    }

    private func learn(_ item: MediaItem) async {
        guard looks[item.id] == nil, let url = ServerManager.shared.client(item.ref.serverId)?.imageURL(for: item, kind: .backdrop, maxWidth: 320),
              let look = await ArtworkLook.of(url) else { return }
        looks[item.id] = look
    }
}

/// Where the recommendations stand: 1.4 is between the second and the third. It goes on past the last one, to the first.
@MainActor @Observable
final class FeedStage {
    var at = 0.0
    var isDragged = false
    /// What is on screen, also in the middle of an animation.
    @ObservationIgnored var shown = 0.0
}

private struct FeedHero: View {
    let stage: FeedStage
    let items: [MediaItem]
    let size: CGSize

    @Environment(\.scenePhase) private var phase
    @Environment(\.isCovered) private var isCovered
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isInView = true
    @State private var waited = 0.0
    @State private var start = 0.0
    private var shell: Shell { .shared }

    private struct Beat: Hashable { let at: Double, runs: Bool }

    var body: some View {
        let runs = shell.feedMoves && !reduceMotion && !stage.isDragged && isInView && !isCovered && phase == .active && items.count > 1
            && shell.drawer == 0 && shell.path.isEmpty && !shell.showsSettings
        ZStack(alignment: .bottom) {
            FeedPictures(at: stage.at, stage: stage, items: items, looks: items.map(Feed.shared.look), size: size)
            LinearGradient(colors: [Theme.Artwork.shade.opacity(0.34), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 110).frame(maxHeight: .infinity, alignment: .top)
            FeedWords(at: stage.at, items: items, width: size.width).padding(.bottom, 34)
            FeedDots(at: stage.at, waited: runs ? waited : 1, count: items.count).padding(.bottom, 12)
            SidewaysPan(began: began, moved: moved, ended: ended) { shell.open(items[index]) }
        }
        .frame(width: size.width, height: size.height)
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
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: stage.at = stage.at.rounded() + 1
            case .decrement: stage.at = stage.at.rounded() - 1
            @unknown default: break
            }
        }
    }

    private var index: Int { let i = Int(stage.at.rounded()) % items.count; return i < 0 ? i + items.count : i }

    private func began() {
        // Caught in the middle of a move, it goes on from there.
        start = stage.shown
        stage.isDragged = true
        stage.at = start
    }

    private func moved(_ distance: Double) { stage.at = start - distance / size.width }

    private func ended(_ velocity: Double) {
        let speed = -velocity / size.width, from = start.rounded()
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
                    FocusedArtwork(ShowPage.backdrop(item, width: size.width), focus: looks[index].focus)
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
        .mask {
            LinearGradient(stops: [.init(color: .black, location: 0.52), .init(color: .black.opacity(0.72), location: 0.68),
                                   .init(color: .black.opacity(0.2), location: 0.84), .init(color: .clear, location: 0.95)],
                           startPoint: .top, endPoint: .bottom)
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
                        .frame(width: width - 48)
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

/// Takes only drags to the side, so that the page still scrolls from here.
private struct SidewaysPan: UIViewRepresentable {
    let began: () -> Void
    let moved: (Double) -> Void
    let ended: (Double) -> Void
    let tapped: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan))
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap)))
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.parent = self }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: SidewaysPan
        init(_ parent: SidewaysPan) { self.parent = parent }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }

        @objc func pan(_ pan: UIPanGestureRecognizer) {
            switch pan.state {
            case .began: parent.began()
            case .changed: parent.moved(pan.translation(in: pan.view).x)
            case .ended, .cancelled, .failed: parent.ended(pan.state == .ended ? pan.velocity(in: pan.view).x : 0)
            default: break
            }
        }

        @objc func tap() { parent.tapped() }
    }
}
