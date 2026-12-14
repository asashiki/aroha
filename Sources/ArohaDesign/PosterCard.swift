import SwiftUI

/// What a card shows; built by the UI from a `MediaItem` + its server's image URL.
public struct CardModel: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var caption: String?
    public var artwork: URL?
    public var shape: CardShape
    public var progress: Double?
    public var played: Bool
    /// Top-right count (unplayed episodes).
    public var count: Int?
    public var circular: Bool
    public var symbol: String
    public init(id: String, title: String, caption: String? = nil, artwork: URL?, shape: CardShape = .poster,
                progress: Double? = nil, played: Bool = false, count: Int? = nil, circular: Bool = false, symbol: String = "tv") {
        self.id = id; self.title = title; self.caption = caption; self.artwork = artwork; self.shape = shape
        self.progress = progress; self.played = played; self.count = count; self.circular = circular; self.symbol = symbol
    }
}

/// v1's poster card: rounded artwork (14 pt continuous), marks (count / watched tick / progress), one-line semibold
/// title and a caption line under it. Hover lifts nothing (no per-frame work); the press dims it.
public struct PosterCard: View {
    let card: CardModel
    var width: CGFloat?
    var showsCaption: Bool
    var showsWatched: Bool
    let action: () -> Void

    @Environment(\.dimens) private var dimens
    @Environment(\.showsWatchedBadges) private var watchedBadges

    public init(_ card: CardModel, width: CGFloat? = nil, showsCaption: Bool = true, showsWatched: Bool = true, action: @escaping () -> Void) {
        self.card = card; self.width = width; self.showsCaption = showsCaption; self.showsWatched = showsWatched; self.action = action
    }

    public static let titleFont = Font.subheadline.weight(.semibold)

    public var body: some View {
        let w = width ?? dimens.cardWidth(card.shape)
        let h = (w / card.shape.aspect).rounded()
        VStack(alignment: card.circular ? .center : .leading, spacing: 4) {
            Button(action: action) {
                CardArtwork(card: card, size: CGSize(width: w, height: h), showsWatched: showsWatched && watchedBadges)
            }
            .buttonStyle(CardButtonStyle(circular: card.circular))
            .help(card.title)
            if showsCaption {
                VStack(alignment: card.circular ? .center : .leading, spacing: 1) {
                    Text(card.title)
                        .font(Self.titleFont)
                        .foregroundStyle(Theme.onBackground)
                        .lineLimit(1)
                    Text(card.caption ?? " ")
                        .font(.caption)
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                }
                .frame(width: w, alignment: card.circular ? .center : .leading)
            }
        }
        .frame(width: w, alignment: .leading)
    }
}

public struct CardArtwork: View {
    let card: CardModel
    let size: CGSize
    var showsWatched = true

    public init(card: CardModel, size: CGSize, showsWatched: Bool = true) {
        self.card = card; self.size = size; self.showsWatched = showsWatched
    }

    public var body: some View {
        ArtworkImage(card.artwork, size: size, symbol: card.symbol)
            .frame(width: size.width, height: size.height)
            .overlay { marks }
            .clipShape(card.circular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous)))
            .contentShape(card.circular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous)))
    }

    @ViewBuilder private var marks: some View {
        if !card.circular {
            if let count = card.count, count > 0, !card.played {
                BadgeView(text: "\(count)", emphasis: .strong)
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            } else if card.played, card.progress == nil, showsWatched {
                Image(systemName: "checkmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.black.opacity(0.55))
                    .font(.title3)
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            if let p = card.progress { ArtworkProgress(value: p) }
        }
    }
}

/// Bottom scrim + Midnight Tube warm-gold capsule progress bar.
public struct ArtworkProgress: View {
    let value: Double
    public init(value: Double) { self.value = value }
    public var body: some View {
        GeometryReader { g in
            let track = max(g.size.width - 16, 0)
            ZStack(alignment: .bottom) {
                LinearGradient(colors: [.black.opacity(0.62), .black.opacity(0)], startPoint: .bottom, endPoint: .top)
                    .frame(height: g.size.height * 0.3)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.24))
                    Capsule().fill(Theme.accent).frame(width: track * min(max(value, 0), 1))
                }
                .frame(width: track, height: 3.5)
                .padding(.bottom, 8)
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
        }
        .allowsHitTesting(false)
    }
}

/// Press feedback only: dims while pressed; a faint ring on keyboard focus.
public struct CardButtonStyle: ButtonStyle {
    var circular = false
    public init(circular: Bool = false) { self.circular = circular }
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// Grey card with caption bars, for loading shelves and grids.
public struct BlankCard: View {
    let shape: CardShape
    var width: CGFloat?
    var showsCaption = true
    @Environment(\.dimens) private var dimens
    public init(shape: CardShape, width: CGFloat? = nil, showsCaption: Bool = true) {
        self.shape = shape; self.width = width; self.showsCaption = showsCaption
    }
    public var body: some View {
        let w = width ?? dimens.cardWidth(shape)
        VStack(alignment: .leading, spacing: 4) {
            RoundedRectangle(cornerRadius: Radius.medium, style: .continuous)
                .fill(Theme.surfaceHigh.opacity(0.7))
                .frame(width: w, height: (w / shape.aspect).rounded())
            if showsCaption {
                VStack(alignment: .leading, spacing: 5) {
                    RoundedRectangle(cornerRadius: 3).fill(Theme.surfaceHigh.opacity(0.7)).frame(width: w * 0.7, height: 11)
                    RoundedRectangle(cornerRadius: 3).fill(Theme.surfaceHigh.opacity(0.5)).frame(width: w * 0.4, height: 9)
                }
                .padding(.top, 3)
            }
        }
        .frame(width: w, alignment: .leading)
    }
}

public enum BadgeEmphasis { case strong, tonal }

public struct BadgeView: View {
    let text: String
    var emphasis: BadgeEmphasis
    public init(text: String, emphasis: BadgeEmphasis = .tonal) { self.text = text; self.emphasis = emphasis }
    public var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(emphasis == .strong ? Theme.onPrimary : Theme.onBackground)
            .background(emphasis == .strong ? Theme.primary : Theme.surfaceHigh,
                        in: RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous))
    }
}
