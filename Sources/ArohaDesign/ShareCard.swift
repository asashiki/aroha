import ArohaCore
import CoreImage.CIFilterBuiltins
import SwiftUI

/// What a module puts on a picture to share. The footer with Aroha's name and code is always the app's own.
public struct ShareCard: Decodable, Sendable {
    public struct Lead: Decodable, Sendable { public var title: String; public var minutes: Double }
    public struct Fact: Decodable, Sendable { public var value: String; public var label: String }
    public struct Bars: Decodable, Sendable { public var values: [Double?]; public var labels: [String] }
    public struct Item: Decodable, Sendable { public var image: PageImage?; public var title: String; public var minutes: Double }

    public var title: String
    public var minutes: Double
    public var image: PageImage?
    public var lead: Lead?
    public var facts: [Fact]?
    public var bars: Bars?
    public var items: [Item]?

    /// Everything to load before drawing.
    public var images: [PageImage] { [image].compactMap(\.self) + (items ?? []).prefix(6).compactMap(\.image) }

    /// What a script handed to `aroha.share`. Throws in words meant for the module's author.
    public static func decode(_ json: String) throws -> ShareCard {
        guard json.utf8.count <= 1 << 16 else { throw PageError("分享图内容超过 64 KB") }
        var card: ShareCard
        do {
            card = try JSONDecoder().decode(ShareCard.self, from: Data(json.utf8))
        } catch let error as DecodingError {
            throw PageError(error, in: "分享图描述")
        }
        // A line break would push the rows below out of the picture, or the text over the footer.
        func flat(_ text: String) throws -> String {
            guard text.fits(100) else { throw PageError("分享图里单段文字超过 100 字") }
            return text.components(separatedBy: .newlines).joined(separator: " ")
        }
        card.title = try flat(card.title)
        card.lead = try card.lead.map { Lead(title: try flat($0.title), minutes: $0.minutes) }
        card.facts = try card.facts?.map { Fact(value: try flat($0.value), label: try flat($0.label)) }
        card.bars = try card.bars.map { Bars(values: $0.values, labels: try $0.labels.map(flat)) }
        card.items = try card.items?.map { Item(image: $0.image, title: try flat($0.title), minutes: $0.minutes) }

        let items = card.items ?? [], values = card.bars?.values ?? []
        guard (card.facts?.count ?? 0) <= 4, items.count <= 6, values.count <= 62, (card.bars?.labels.count ?? 0) <= 62 else {
            throw PageError("分享图最多放 4 个 facts、6 个 items、62 根柱子")
        }
        let numbers = [card.minutes, card.lead?.minutes ?? 0] + items.map(\.minutes) + values.compactMap(\.self)
        guard numbers.allSatisfy({ abs($0) <= 1e9 }) else { throw PageError("分享图里的数字太大") }
        return card
    }
}

public struct ShareCardView: View {
    /// Drawn at twice this size: 1080 × 1620 pixels.
    public static let size = CGSize(width: 540, height: 810)

    private enum Night {
        static let top = Color(rgb: 0x252742)
        static let bottom = Color(rgb: 0x0D0E19)
        static let cream = Color(rgb: 0xFFF8E6)
        static let honey = Color(rgb: 0xFFCF61)
    }

    private static let code: CGImage? = {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data("https://aroha.win".utf8)
        filter.correctionLevel = "M"
        return filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
    }()

    private let card: ShareCard
    private let pictures: [PageImage: PlatformImage]
    private let icon: PlatformImage?

    public init(_ card: ShareCard, pictures: [PageImage: PlatformImage], icon: PlatformImage?) {
        self.card = card; self.pictures = pictures; self.icon = icon
    }

    public var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Night.top, Night.bottom], startPoint: .top, endPoint: .center)
            picture(card.image, width: Self.size.width, height: 540, alignment: .top)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.38), .init(color: .clear, location: 0.78)],
                                     startPoint: .top, endPoint: .bottom))
            if loaded(card.image) == nil, let lead = card.lead {
                Text(lead.title).font(.system(size: 54, weight: .bold)).foregroundStyle(Night.cream)
                    .lineLimit(4).minimumScaleFactor(0.5)
                    .frame(width: Self.size.width - 64, height: 300, alignment: .topLeading)
                    .padding(.top, 40)
            }
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                heading
                if let facts = card.facts, !facts.isEmpty { row(facts).padding(.top, 14) }
                if let bars = card.bars { chart(bars).padding(.top, 20) }
                if let items = card.items, !items.isEmpty { row(Array(items.prefix(6))).padding(.top, 18) }
                footer.padding(.top, 22)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 26)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
        .environment(\.colorScheme, .dark)
    }

    private func quiet(_ text: String, size: CGFloat) -> some View {
        Text(text).font(.system(size: size, weight: .medium)).monospacedDigit().foregroundStyle(Night.cream.opacity(0.68))
    }

    /// A file of one's own has no poster, and one may fail to load: the work's name then stands in its place.
    private func loaded(_ image: PageImage?) -> PlatformImage? { image.flatMap { pictures[$0] } }

    private func picture(_ image: PageImage?, width: CGFloat, height: CGFloat, alignment: Alignment = .center) -> some View {
        Color.clear
            .frame(width: width, height: height)
            .overlay(alignment: alignment) {
                if let picture = loaded(image) {
                    Image(platformImage: picture).resizable().interpolation(.high).scaledToFill()
                }
            }
            .clipped()
    }

    private var heading: some View {
        HStack(alignment: .bottom, spacing: 24) {
            VStack(alignment: .leading, spacing: 0) {
                quiet(card.title, size: 14)
                PageDuration(minutes: card.minutes, size: 52, color: Night.cream)
            }
            Spacer(minLength: 0)
            if let lead = card.lead {
                VStack(alignment: .trailing, spacing: 3) {
                    quiet("看得最多", size: 12)
                    Text(lead.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Night.cream)
                        .multilineTextAlignment(.trailing).lineLimit(2)
                    quiet(PageDuration.text(lead.minutes), size: 12)
                }
                .padding(.bottom, 9)
            }
        }
        .shadow(color: Night.bottom.opacity(0.7), radius: 8)
    }

    private func row(_ facts: [ShareCard.Fact]) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(facts.prefix(4).enumerated()), id: \.offset) { _, fact in
                VStack(alignment: .leading, spacing: 1) {
                    Text(fact.value).font(.system(size: 20, weight: .semibold)).monospacedDigit().foregroundStyle(Night.cream)
                    quiet(fact.label, size: 11.5)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func chart(_ bars: ShareCard.Bars) -> some View {
        let top = max(bars.values.compactMap { $0 }.max() ?? 0, 1)
        let peak = bars.values.firstIndex(of: top)
        return HStack(alignment: .bottom, spacing: bars.values.count > 12 ? 5 : 12) {
            ForEach(bars.values.indices, id: \.self) { i in
                VStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(i == peak ? Night.honey : Night.cream.opacity(bars.values[i] == nil ? 0.1 : 0.34))
                        .frame(height: max(3, 46 * (bars.values[i] ?? 0) / top))
                        .frame(maxWidth: 34)
                        .frame(height: 46, alignment: .bottom)
                    Color.clear.frame(height: 12).overlay {
                        quiet(i < bars.labels.count ? bars.labels[i] : "", size: 10).lineLimit(1).fixedSize()
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func row(_ items: [ShareCard.Item]) -> some View {
        // A few works leave room for their names.
        let named = items.count <= 3
        let width: CGFloat = items.count == 3 ? 72 : named ? 88 : 72
        return HStack(alignment: .top, spacing: named ? 16 : 8.8) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                let art = picture(item.image, width: width, height: (width * 1.45).rounded())
                    .background(Night.cream.opacity(0.08))
                    .overlay(alignment: .bottomLeading) {
                        if !named, loaded(item.image) == nil {
                            Text(item.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Night.cream).lineLimit(6).padding(7)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                if named {
                    HStack(alignment: .top, spacing: 11) {
                        art
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Night.cream).lineLimit(3)
                            quiet(PageDuration.text(item.minutes), size: 11.5).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .padding(.top, 3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        art
                        quiet(PageDuration.text(item.minutes), size: 11).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .frame(width: width, alignment: .leading)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 11) {
            if let icon {
                Image(platformImage: icon).resizable().interpolation(.high).frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 10.5, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Aroha 播放器").font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(Night.cream)
                quiet("aroha.win", size: 12)
            }
            Spacer()
            if let code = Self.code {
                // Two points per module keep every module the same size.
                Image(decorative: code, scale: 1).interpolation(.none).resizable()
                    .frame(width: CGFloat(code.width) * 2, height: CGFloat(code.height) * 2)
                    .colorMultiply(Night.cream)
                    .padding(4)
                    .background(Night.cream, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
    }
}
