import SwiftUI
import UniformTypeIdentifiers
import ArohaCore
import ArohaDesign

/// A share card as the picture that leaves the app.
struct SharePicture: Transferable {
    let title: String
    let image: PlatformImage
    let png: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.png }.suggestedFileName { $0.fileName }
    }

    var fileName: String {
        "Aroha " + title.map { "/:\\".contains($0) || $0.isNewline ? "-" : String($0) }.joined() + ".png"
    }

    /// What isn't there after 8 s is left out.
    @MainActor static func make(_ card: ShareCard, _ artwork: any PageArtwork) async -> SharePicture? {
        let (answers, reply) = AsyncStream.makeStream(of: (PageImage, PlatformImage?).self)
        let wanted = Set(card.images)
        for image in wanted {
            // The cover fills the card, the others are small.
            Task { reply.yield((image, await artwork.load(image, width: image == card.image ? ShareCardView.size.width : 88))) }
        }
        let timer = Task {
            try? await Task.sleep(for: .seconds(8))
            reply.finish()
        }
        defer { timer.cancel() }
        var pictures: [PageImage: PlatformImage] = [:], left = wanted.count
        if left > 0 {
            for await (image, picture) in answers {
                pictures[image] = picture
                left -= 1
                if left == 0 { break }
            }
        }
        #if os(macOS)
        let icon = NSImage(named: NSImage.applicationIconName).map { plain($0) }
        #else
        let icon: PlatformImage? = nil
        #endif
        let renderer = ImageRenderer(content: ShareCardView(card, pictures: pictures.mapValues { plain($0) }, icon: icon))
        renderer.scale = 2
        guard !Task.isCancelled, let drawn = renderer.cgImage, let png = await encode(drawn) else { return nil }
        return SharePicture(title: card.title, image: PlatformImage(drawn, size: ShareCardView.size), png: png)
    }

    /// The picture in 8-bit sRGB. macOS hands out the app's icon in HDR, and a poster may be HDR too. One such picture
    /// turns the whole card into 16-bit PQ, which looks grey wherever that isn't understood.
    @MainActor static func plain(_ picture: PlatformImage) -> PlatformImage {
        let size = picture.size
        guard size.width > 0, size.height > 0 else { return picture }
        // An icon may be smaller in points than it is on the card.
        let scale = max(1, 256 / max(size.width, size.height))
        let frame = CGRect(x: 0, y: 0, width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        guard let context = CGContext(data: nil, width: Int(frame.width), height: Int(frame.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return picture }
        #if os(macOS)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let target = NSGraphicsContext(cgContext: context, flipped: false)
        target.imageInterpolation = .high
        NSGraphicsContext.current = target
        picture.draw(in: frame)
        #else
        // UIKit counts from the top.
        context.translateBy(x: 0, y: frame.height)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        picture.draw(in: frame)
        #endif
        return context.makeImage().map { PlatformImage($0, size: size) } ?? picture
    }

    nonisolated private static func encode(_ image: CGImage) async -> Data? {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, nil)
        return CGImageDestinationFinalize(target) ? data as Data : nil
    }
}

/// Shows the picture before anything is done with it.
struct ShareSheet: View {
    let card: ShareCard
    let artwork: any PageArtwork
    let close: () -> Void

    @State private var picture: SharePicture?
    @State private var error: String?
    #if os(macOS)
    @State private var copied = false
    #endif

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Theme.surface
                if let picture {
                    Image(platformImage: picture.image).resizable().interpolation(.high)
                } else if error == nil {
                    ProgressView()
                }
            }
            .aspectRatio(2 / 3, contentMode: .fit).frame(maxWidth: 360)
            .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Theme.outline, lineWidth: 1))
            .accessibilityLabel("分享图")
            if let error { Text(error).font(.system(size: FontSize.body)).foregroundStyle(Theme.error) }
            HStack(spacing: 8) {
                ArohaPill("关闭", action: close).keyboardShortcut(.cancelAction)
                Spacer()
                Group {
                    // On a phone both are in what 分享 opens.
                    #if os(macOS)
                    ArohaPill(copied ? "已拷贝" : "拷贝", symbol: copied ? "checkmark" : "doc.on.doc", action: copy)
                    ArohaPill("保存", symbol: "square.and.arrow.down", action: save)
                    #endif
                    if let picture {
                        ShareLink(item: picture, preview: SharePreview(picture.title, image: Image(platformImage: picture.image))) {
                            pill("分享", "square.and.arrow.up")
                        }
                        .buttonStyle(.plain)
                    } else {
                        pill("分享", "square.and.arrow.up")
                    }
                }
                .disabled(picture == nil)
                .opacity(picture == nil ? 0.35 : 1)
            }
        }
        .padding(20)
        .frame(maxWidth: 400)
        .background(Theme.background)
        .tint(Theme.accent)
        .task {
            picture = await SharePicture.make(card, artwork)
            if picture == nil, !Task.isCancelled { error = "分享图没能生成" }
        }
    }

    /// Looks like `ArohaPill`, which can't be the label of another button.
    private func pill(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
            Text(title)
        }
        .font(.system(size: FontSize.body, weight: .semibold))
        .foregroundStyle(Theme.onBackground)
        .padding(.horizontal, 12).frame(height: 26)
        .background(Theme.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.outline, lineWidth: 1))
        .contentShape(Capsule())
    }

    #if os(macOS)
    private func copy() {
        guard let picture else { return }
        let board = NSPasteboard.general
        board.clearContents()
        copied = board.setData(picture.png, forType: .png)
    }

    private func save() {
        guard let picture else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = picture.fileName
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try picture.png.write(to: url, options: .atomic)
            error = nil
        } catch {
            self.error = "没能保存：\(error.localizedDescription)"
        }
    }
    #endif
}
