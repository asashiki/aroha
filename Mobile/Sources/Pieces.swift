import ArohaCore
import ArohaDesign
import ArohaPages
import SwiftUI

extension EnvironmentValues {
    /// Lies over a film, whose colours change all the time.
    @Entry var isOverFilm = false
    /// The width of the buttons that the system lays over the upper left corner of an iPad's window.
    @Entry var windowButtons = 0.0
}

extension View {
    /// Glass over a picture: the system's own where there is one, so that it follows what is chosen for it in the system's
    /// settings. `cover` is how much of the panel's colour lies on it.
    func glass(_ shape: some InsettableShape, cover: Double = 0) -> some View { modifier(GlassLayer(shape: shape, cover: cover)) }

    /// Beside the buttons that the system lays over the upper left corner of an iPad's window. With `fits` it gives up the
    /// width, instead of moving as it is.
    @ViewBuilder func besideWindowButtons(fits: Bool = true) -> some View {
        if #available(iOS 26.0, *), Rotation.isPad { containerCornerOffset(.leading, sizeToFit: fits) } else { self }
    }

    /// Tells the titles within about those buttons. In a scroll view the system doesn't say where they are.
    @ViewBuilder func tellsWindowButtons() -> some View {
        if #available(iOS 26.0, *), Rotation.isPad { modifier(WindowButtonsReader()) } else { self }
    }
}

@available(iOS 26.0, *)
private struct WindowButtonsReader: ViewModifier {
    @State private var width = 0.0

    func body(content: Content) -> some View {
        content.environment(\.windowButtons, width)
            .onGeometryChange(for: Double.self) { $0.containerCornerInsets.topLeading.width } action: { width = $0 }
    }
}

private struct GlassLayer<Outline: InsettableShape>: ViewModifier {
    let shape: Outline
    let cover: Double
    @Environment(\.isOverFilm) private var isOverFilm

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.background(Theme.Panel.surface.opacity(cover), in: shape)
                // Over a film some of its own colour, or a button turns red over a red coat.
                .glassEffect(isOverFilm ? .regular.tint(Theme.Panel.surface.opacity(0.35)) : .regular, in: shape)
                .environment(\.colorScheme, .dark)
        } else {
            content.background(Theme.Panel.surface.opacity(max(cover, 0.5)), in: shape)
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Theme.Panel.ink.opacity(0.12), lineWidth: 0.5))
                .environment(\.colorScheme, .dark)
        }
    }
}

/// Pictures and tiles go in a little under the finger.
struct PressStyle: ButtonStyle {
    var scale = 0.965
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // All of it answers, also where a picture lies over a clear colour.
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.spring(response: 0.26, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

struct RoundButton: View {
    let glyph: Glyph.Kind
    let label: String
    var size = 44.0
    let action: () -> Void

    init(_ glyph: Glyph.Kind, _ label: String, size: Double = 44, action: @escaping () -> Void) {
        self.glyph = glyph; self.label = label; self.size = size; self.action = action
    }

    var body: some View {
        Button(action: action) {
            Glyph(glyph, size: 22)
                .foregroundStyle(Theme.Panel.text)
                .frame(width: size, height: size)
                .glass(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.9))
        .accessibilityLabel(label)
    }
}

/// The title of a page that has no picture at its top.
struct PageTitle: View {
    let title: String
    /// It lies over another page.
    var isPushed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.windowButtons) private var windowButtons

    var body: some View {
        HStack(spacing: 12) {
            if isPushed {
                RoundButton(.back, "返回") { dismiss() }
            } else if !Shell.shared.trail.isEmpty {
                Button { Shell.shared.goBack() } label: { Glyph(.back, size: 26).foregroundStyle(Theme.onBackground).frame(width: 36, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(PressStyle(scale: 0.88)).accessibilityLabel("返回").padding(.leading, -12).padding(.trailing, -10)
            }
            Text(title).font(.system(size: isPushed ? 24 : 32, weight: .bold)).foregroundStyle(Theme.onBackground).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        // Beside the bar of a wide window the buttons are out of the way already.
        .padding(.leading, max(20, windowButtons + 8 - Shell.shared.inset)).padding(.trailing, 20).padding(.top, 8).padding(.bottom, 10)
    }
}

struct ShelfTitle: View {
    let title: String
    var action: (() -> Void)?

    var body: some View {
        if let action {
            Button(action: action) { label }.buttonStyle(.plain)
        } else {
            label.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
        }
    }

    private var label: some View {
        HStack(spacing: 5) {
            Text(title).font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.onBackground).lineLimit(1)
            if action != nil { Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.tertiaryText) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).frame(height: 48).contentShape(Rectangle())
    }
}

struct Shelf<Content: View>: View {
    var spacing = 12.0
    @ViewBuilder let content: Content

    var body: some View {
        // It goes on below the bar of a wide window, up to the edge.
        let inset = Shell.shared.inset
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: spacing) { content }.padding(.leading, 20 + inset).padding(.trailing, 20)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .padding(.leading, -inset)
    }
}

/// How far something was watched, on a picture.
struct ProgressLine: View {
    let value: Double

    var body: some View {
        Capsule().fill(Theme.Artwork.ink.opacity(0.34))
            .overlay(alignment: .leading) {
                GeometryReader { Capsule().fill(Theme.Artwork.ink).frame(width: $0.size.width * min(max(value, 0), 1)) }
            }
            .frame(height: 3)
            .accessibilityHidden(true)
    }
}

/// An upright picture with the name below.
struct PosterTile: View {
    let item: MediaItem
    var width: Double?
    var note: String?
    @Environment(\.zoomSpace) private var zoom

    /// As wide as it is on a shelf.
    static var onShelf: Double { Shell.shared.isWide ? 142 : 118 }

    var body: some View {
        Button { Shell.shared.open(item) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.aspectRatio(2 / 3, contentMode: .fit)
                    .overlay { ArtworkImage(Self.poster(item), size: CGSize(width: width ?? 118, height: (width ?? 118) * 1.5), title: name) }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                    .zoomSource(target, in: zoom)
                Text(name).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.onBackground).lineLimit(1).padding(.top, 9)
                if let note { Text(note).font(.system(size: 12)).foregroundStyle(Theme.tertiaryText).lineLimit(1).padding(.top, 2) }
            }
            .frame(width: width.map { CGFloat($0) })
        }
        .buttonStyle(PressStyle())
        .contextMenu { ItemMenu(item: item) }
    }

    private var name: String { item.kind == .episode ? item.seriesTitle ?? item.title : item.title }
    private var target: String { item.kind == .episode ? item.seriesId.map { "\(item.ref.serverId)/\($0)" } ?? item.id : item.id }

    /// Of the show, for an episode.
    static func poster(_ item: MediaItem) -> URL? {
        guard let client = ServerManager.shared.client(item.ref.serverId) else { return nil }
        let pixels = ArtworkPipeline.pixels(130)
        if item.kind == .episode, let show = item.seriesId {
            return client.imageURL(itemId: show, kind: .primary, tag: item.imageFallbackTags[.primary], index: 0, maxWidth: pixels)
        }
        return client.imageURL(for: item, kind: .primary, maxWidth: pixels)
    }
}

/// A film or episode to go on with.
struct ResumeTile: View {
    let item: MediaItem
    /// Nil: as wide as its place in a grid.
    var width: Double? = 232

    var body: some View {
        let current = item.current, isStarting = UserStateOverrides.shared.starting == item.ref
        Button { Shell.shared.play(item) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.aspectRatio(232 / 131, contentMode: .fit)
                    .overlay { ArtworkImage(Cards.artwork(item, shape: .wide, width: 232), size: CGSize(width: 232, height: 131)) }
                    .overlay(alignment: .bottom) {
                        if let progress = current.shownProgress { ProgressLine(value: progress).padding(.horizontal, 10).padding(.bottom, 9) }
                    }
                    .overlay { if isStarting { Theme.Artwork.shade.opacity(0.4).overlay { ProgressView().tint(Theme.Artwork.ink) } } }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                Text(item.seriesTitle ?? item.title).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.onBackground).lineLimit(1).padding(.top, 9)
                Text(note(current)).font(.system(size: 12)).foregroundStyle(Theme.tertiaryText).lineLimit(1).padding(.top, 2)
            }
            .frame(width: width.map { CGFloat($0) })
        }
        .buttonStyle(PressStyle())
        .contextMenu { ItemMenu(item: item) }
    }

    private func note(_ item: MediaItem) -> String {
        let left = item.runtime.map { max(1, Int((($0 - item.user.position) / 60).rounded())) }
        return [item.index.map { "第 \($0) 集" }, left.map { "还剩 \($0) 分钟" }].compactMap { $0 }.joined(separator: "，")
    }
}

/// In place of what comes from a server, while there is none.
struct NoServer: View {
    var body: some View {
        VStack(spacing: 0) {
            EmptyStateView(symbol: "play.rectangle", title: "这里还没有内容").fixedSize()
            HStack(spacing: 10) {
                button("打开视频文件", "folder", Theme.onAccent, Theme.accent) { Shell.shared.picksFile = true }
                button("添加服务器", "plus", Theme.onBackground, Theme.onBackground.opacity(0.13)) { Shell.shared.addsServer = true }
            }
        }
        .frame(maxWidth: .infinity).frame(height: 400)
    }

    private func button(_ title: String, _ symbol: String, _ ink: Color, _ fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(ink)
                .padding(.horizontal, 14).frame(height: 46).background(fill, in: Capsule())
        }
        .buttonStyle(PressStyle())
    }
}

/// What a long press on a film, show or episode offers.
struct ItemMenu: View {
    let item: MediaItem

    var body: some View {
        let current = item.current
        if item.kind.isPlayable {
            Button(current.resumes ? "继续播放" : "播放", systemImage: "play.fill") { Shell.shared.play(item) }
            if current.resumes { Button("从头播放", systemImage: "gobackward") { Shell.shared.play(item, resume: false) } }
        }
        Button(current.user.played ? "标为未看" : "标为已看", systemImage: current.user.played ? "eye.slash" : "checkmark") {
            Task { await Actions.setPlayed(item, !current.user.played) }
        }
        if item.kind != .episode {
            Button(current.user.favorite ? "取消收藏" : "收藏", systemImage: current.user.favorite ? "heart.slash" : "heart") {
                Task { await Actions.setFavorite(item, !current.user.favorite) }
            }
        } else if item.seriesId != nil {
            Button("查看剧集", systemImage: "info.circle") { Shell.shared.open(item) }
        }
        DownloadButton(item: item)
    }
}

/// Download, or what undoes it, in a menu.
struct DownloadButton: View {
    let item: MediaItem
    private var store: DownloadsStore { .shared }

    var body: some View {
        if store.offers(item) {
            switch item.kind {
            case .series, .season:
                Button("下载全部剧集", systemImage: "arrow.down.circle") {
                    Shell.shared.set(.downloads, on: true)
                    Task { Shell.shared.message = await store.enqueueAll(of: item) }
                }
            case .movie, .episode, .video, .musicVideo:
                if let record = store.record(item.ref), record.state != .failed {
                    let isDone = record.state == .done
                    Button(isDone ? "删除下载" : "取消下载", systemImage: isDone ? "trash" : "xmark.circle", role: .destructive) { store.delete(record.id) }
                } else {
                    Button(item.kind == .episode ? "下载这一集" : "下载", systemImage: "arrow.down.circle") {
                        store.enqueue(item)
                        // Otherwise there would be no page on which to find it.
                        let isNew = !PhoneModules.shared.isOn(.downloads)
                        if isNew { Shell.shared.set(.downloads, on: true) }
                        Shell.shared.message = isNew ? "已加入下载，「模块」里能看到" : "已加入下载"
                    }
                }
            default: EmptyView()
            }
        }
    }
}
