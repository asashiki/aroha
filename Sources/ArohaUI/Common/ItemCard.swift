import SwiftUI
import ArohaCore
import ArohaDesign

enum CardStyle {
    /// Poster with title / year.
    case poster
    /// Wide thumb (continue watching, episodes): series title + "S1 E2 · title".
    case wide
    case square
}

@MainActor
enum Cards {
    static func shape(for item: MediaItem, style: CardStyle) -> CardShape {
        switch style {
        case .wide: return .wide
        case .square: return .square
        case .poster:
            switch item.kind {
            case .musicAlbum, .musicArtist, .track, .playlist, .liveChannel: return .square
            case .episode, .video, .musicVideo, .recording: return .wide
            default: return .poster
            }
        }
    }

    static func artwork(_ item: MediaItem, shape: CardShape, width: CGFloat) -> URL? {
        guard let client = ServerManager.shared.client(item.ref.serverId) else { return nil }
        let px = ArtworkPipeline.pixels(width)
        if item.kind == .person {
            return client.personImageURL(Person(id: item.ref.itemId, name: item.title, role: nil, type: nil, imageTag: item.images[.primary]), maxWidth: px)
        }
        switch shape {
        case .wide:
            let widePx = max(ArtworkPipeline.pixels(width), 800)
            if item.kind == .episode || item.kind == .video || item.kind == .recording || item.kind == .musicVideo,
               item.images[.primary] != nil,
               let u = client.imageURL(for: item, kind: .primary, maxWidth: widePx) {
                return u
            }
            return client.imageURL(for: item, kind: .backdrop, maxWidth: widePx)
                ?? client.imageURL(for: item, kind: .thumb, maxWidth: widePx)
                ?? client.imageURL(for: item, kind: .primary, maxWidth: widePx)
        default:
            return client.imageURL(for: item, kind: .primary, maxWidth: px)
                ?? client.imageURL(for: item, kind: .thumb, maxWidth: px)
        }
    }

    static func symbol(_ item: MediaItem) -> String {
        switch item.kind {
        case .movie: "film"
        case .musicAlbum, .track: "music.note"
        case .musicArtist, .person: "person.fill"
        case .liveChannel: "antenna.radiowaves.left.and.right"
        case .collection, .folder: "square.stack"
        default: "tv"
        }
    }

    static func model(_ item: MediaItem, style: CardStyle, width: CGFloat) -> CardModel {
        let shape = shape(for: item, style: style)
        let state = UserStateOverrides.shared.state(of: item)
        var title = item.title
        var caption: String?
        switch item.kind {
        case .episode:
            if style == .wide, let s = item.seriesTitle { title = s }
            let label = [item.parentIndex.map { "S\($0)" }, item.index.map { "E\($0)" }].compactMap { $0 }.joined(separator: " ")
            caption = style == .wide ? [label.isEmpty ? nil : label, item.title].compactMap { $0 }.joined(separator: " · ") : label
        case .season:
            caption = item.seriesTitle
        case .musicAlbum, .track:
            caption = item.albumArtist ?? item.artists.first
        case .person:
            caption = nil
        default:
            caption = item.year.map(String.init)
        }
        return CardModel(
            id: item.id, title: title, caption: caption,
            artwork: artwork(item, shape: shape, width: width), shape: shape,
            progress: state.played ? nil : item.progress, played: state.played,
            count: state.played ? nil : state.unplayedCount, circular: item.kind == .person || item.kind == .musicArtist,
            symbol: symbol(item)
        )
    }
}

/// A poster/wide card for a server item: opens it, right-click menu with the item actions.
struct ItemCard: View {
    let item: MediaItem
    var style: CardStyle = .poster
    var width: CGFloat?
    var onOpen: (() -> Void)?

    @Environment(\.dimens) private var dimens

    var body: some View {
        let shape = Cards.shape(for: item, style: style)
        let w = width ?? dimens.cardWidth(shape)
        PosterCard(Cards.model(item, style: style, width: w), width: w) {
            if let onOpen { onOpen() } else { AppState.shared.open(item) }
        }
        .contextMenu { ItemContextMenu(item: item) }
    }
}

/// Small helpers for meta lines.
enum Format {
    static func runtime(_ seconds: Double?) -> String? {
        guard let s = seconds, s > 0 else { return nil }
        let m = Int((s / 60).rounded())
        if m >= 60 { return "\(m / 60) 小时 \(m % 60) 分" }
        return "\(m) 分"
    }
    static func clock(_ seconds: Double) -> String {
        let t = Int(seconds.rounded())
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日"
        return f
    }()
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
    @MainActor static func date(_ d: Date?) -> String? { d.map { dayFormatter.string(from: $0) } }
    @MainActor static func time(_ d: Date) -> String { timeFormatter.string(from: d) }
    static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
}
