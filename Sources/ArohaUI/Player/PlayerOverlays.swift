import SwiftUI
import AppKit
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers
import ArohaCore
import ArohaDesign
import ArohaPlayer

/// Loading / buffering spinner, error with retry, ended with replay / next.
struct PlayerStateLayer: View {
    let model: PlayerModel

    var body: some View {
        switch model.phase {
        case .loading, .buffering:
            ProgressView()
                .controlSize(.large)
                .tint(.white)
                .padding(18)
                .background(.black.opacity(0.35), in: Circle())
                .allowsHitTesting(false)
                .transition(.opacity)
        case .failed(let message):
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.yellow)
                Text("无法播放").font(.system(size: 16, weight: .semibold))
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .frame(maxWidth: 420)
                HStack(spacing: 10) {
                    Button("重试") { model.retry() }
                        .keyboardShortcut(.defaultAction)
                    Button("关闭") { model.stop() }
                }
                .controlSize(.large)
                .padding(.top, 4)
            }
            .foregroundStyle(.white)
            .padding(24)
            .frostedPanel()
        case .ended:
            PlayerEndedCard(model: model)
        default:
            EmptyView()
        }
    }
}

private struct PlayerEndedCard: View {
    let model: PlayerModel
    var body: some View {
        let launcher = PlaybackLauncher.shared
        HStack(spacing: 12) {
            Button {
                model.seek(to: 0)
                model.play()
            } label: { Label("重新播放", systemImage: "arrow.counterclockwise") }
            if launcher.hasNext {
                Button {
                    Task { try? await launcher.next() }
                } label: { Label("下一集", systemImage: "forward.end.fill") }
                .keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
        .padding(16)
        .frostedPanel()
        .opacity(launcher.isResolving ? 0.5 : 1)
    }
}

/// Short messages ("快进 10 秒", "音量 60%", "字幕：…") centred near the top.
struct PlayerOSD: View {
    let model: PlayerModel

    var body: some View {
        VStack {
            if let message = model.osdMessage {
                Text(message)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color(rgb: 0xF5F5F7))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background {
                        Capsule()
                            .fill(.ultraThinMaterial)
                            .overlay(Capsule().fill(Color(rgb: 0x101016, opacity: 0.72)))
                    }
                    .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1))
                    .environment(\.colorScheme, .dark)
                    .transition(.opacity)
                    .id(message)
            }
            Spacer()
        }
        .padding(.top, 58)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.18), value: model.osdMessage)
        .task(id: model.osdMessage) {
            guard model.osdMessage != nil else { return }
            try? await Task.sleep(for: .seconds(1.3))
            if !Task.isCancelled { model.osdMessage = nil }
        }
    }
}

/// "播放信息": Apple-Pro / IINA-grade telemetry card toggled with `I`.
struct PlayerStatsHUD: View {
    let model: PlayerModel

    var body: some View {
        let v = model.video
        let s = model.stats
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text("播放信息")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(rgb: 0xF5F5F7))
                Spacer(minLength: 4)
                if let badge = formatBadge(v) {
                    Text(badge)
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.88))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(.white.opacity(0.10), in: Capsule())
                }
            }

            hudDivider

            // Group 1: Source & decoding
            VStack(spacing: 5) {
                metric("片源", sourceSummary(v, bitrate: s.bitrate))
                metric("格式", formatSummary(v))
                metric("解码", decodeSummary(v))
            }

            hudDivider

            // Group 2: Output & A/V sync
            VStack(spacing: 5) {
                metric("帧率", "\(fps(s.estimatedVFFPS)) / \(fps(s.displayFPS)) Hz")
                metric("丢帧", "输出 \(s.droppedFrames) · 解码 \(s.decoderDroppedFrames)")
                metric("音画同步", String(format: "%+.3f s", s.avsync))
            }

            hudDivider

            // Group 3: Buffer
            metric("实时缓存", String(format: "%.1f s", max(s.cacheSeconds, 0)))
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
        .frostedPanel(cornerRadius: 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 56)
        .padding(.leading, 16)
        .allowsHitTesting(false)
    }

    private var hudDivider: some View {
        Rectangle()
            .fill(.white.opacity(0.08))
            .frame(height: 1)
    }

    private func metric(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.52))
                .frame(width: 56, alignment: .leading)
            Spacer(minLength: 4)
            Text(value)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.92))
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func formatBadge(_ v: VideoInfo) -> String? {
        var parts: [String] = []
        if v.height >= 2100 || v.width >= 3800 {
            parts.append("4K")
        } else if v.height >= 1400 {
            parts.append("1440p")
        } else if v.height >= 1000 {
            parts.append("1080p")
        } else if v.height >= 700 {
            parts.append("720p")
        } else if v.height > 0 {
            parts.append("\(v.height)p")
        }
        if v.isHDR { parts.append("HDR") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func sourceSummary(_ v: VideoInfo, bitrate: Double) -> String {
        let dims = v.width > 0 && v.height > 0 ? "\(v.width)×\(v.height)" : "-"
        var parts = [dims, "\(fps(v.fps)) fps"]
        if bitrate > 0 { parts.append(String(format: "%.1f Mbps", bitrate / 1e6)) }
        return parts.joined(separator: " · ")
    }

    private func formatSummary(_ v: VideoInfo) -> String {
        var parts: [String] = []
        if let codec = v.codec.map(shortCodec), !codec.isEmpty { parts.append(codec.uppercased()) }
        if let pix = v.pixelFormat, !pix.isEmpty { parts.append(pix) }
        if v.isHDR { parts.append("HDR") }
        return parts.isEmpty ? "-" : parts.joined(separator: " · ")
    }

    private func decodeSummary(_ v: VideoInfo) -> String {
        guard let hw = v.hwdec else { return "-" }
        return (hw == "no" || hw.isEmpty) ? "软解" : "硬解 \(hw)"
    }

    private func fps(_ value: Double) -> String { value > 0 ? String(format: "%.2f", value) : "-" }
    private func shortCodec(_ codec: String) -> String { codec.components(separatedBy: " / ").first ?? codec }
}

// MARK: - Screenshot model & preview toast

struct ScreenshotItem: Identifiable, Equatable {
    let id: UUID
    let fileURL: URL
    let rawImage: CGImage
    let danmakuImage: CGImage?
    var renderedImage: CGImage
    let title: String
    let timeLabel: String
    let dateLabel: String
    var watermark: Bool
    var includeDanmaku: Bool

    static func == (lhs: ScreenshotItem, rhs: ScreenshotItem) -> Bool {
        lhs.id == rhs.id && lhs.watermark == rhs.watermark && lhs.includeDanmaku == rhs.includeDanmaku
    }
}

struct ScreenshotImageBox: @unchecked Sendable {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}

/// Top-right obsidian frosted preview card with Copy, Share, Finder, and live Watermark toggle.
struct PlayerScreenshotToast: View {
    let chrome: PlayerChrome

    var body: some View {
        VStack {
            HStack(alignment: .top) {
                Spacer()
                if let item = chrome.screenshot {
                    ScreenshotPreviewCard(item: item, chrome: chrome)
                        .padding(.top, 56)
                        .padding(.trailing, 20)
                        .transition(.asymmetric(
                            insertion: .move(edge: .trailing).combined(with: .opacity),
                            removal: .opacity
                        ))
                }
            }
            Spacer()
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: chrome.screenshot?.id)
    }
}

private struct ScreenshotPreviewCard: View {
    let item: ScreenshotItem
    let chrome: PlayerChrome
    @State private var hovering = false
    @State private var copied = false
    @State private var shareAnchor: NSView?

    private var previewSize: CGSize {
        let aspect = item.renderedImage.height > 0
            ? CGFloat(item.renderedImage.width) / CGFloat(item.renderedImage.height)
            : 16.0 / 9.0
        let width: CGFloat = 248
        let height = min(176, max(108, width / max(0.5, aspect)))
        return CGSize(width: width, height: height)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                Image(nsImage: NSImage(
                    cgImage: item.renderedImage,
                    size: NSSize(width: item.renderedImage.width, height: item.renderedImage.height)
                ))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: previewSize.width, height: previewSize.height)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.white.opacity(0.14), lineWidth: 0.75)
                )

                Button {
                    chrome.screenshot = nil
                    chrome.setHovering("screenshotToast", false)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.92))
                        .frame(width: 22, height: 22)
                        .background(.black.opacity(0.65), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(6)
                .help("关闭")
            }

            HStack(spacing: 6) {
                Text("\(item.timeLabel) · 已存至 \(savedFolderLabel)")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.70))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.fileURL.deletingLastPathComponent().path)
                Spacer(minLength: 4)
            }

            ViewThatFits(in: .horizontal) {
                actionRow(showTitles: true, showWatermarkTitle: true)
                actionRow(showTitles: false, showWatermarkTitle: true)
                actionRow(showTitles: false, showWatermarkTitle: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .frame(width: previewSize.width + 20)
        .frostedPanel()
        .shadow(color: .black.opacity(0.40), radius: 20, y: 8)
        .onHover { isHovering in
            hovering = isHovering
            chrome.setHovering("screenshotToast", isHovering)
        }
        .onDisappear { chrome.setHovering("screenshotToast", false) }
        .task(id: "\(item.id.uuidString)|\(item.watermark)|\(item.includeDanmaku)|\(hovering)") {
            guard !hovering else { return }
            try? await Task.sleep(for: .seconds(5.5))
            guard !Task.isCancelled, !hovering, chrome.screenshot?.id == item.id else { return }
            chrome.screenshot = nil
        }
    }

    private var savedFolderLabel: String {
        let folder = item.fileURL.deletingLastPathComponent().standardizedFileURL
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).standardizedFileURL
        var parts: [String] = []
        var cursor = folder
        while cursor.path != home.path, cursor.path != "/", parts.count < 3 {
            parts.insert(FileManager.default.displayName(atPath: cursor.path), at: 0)
            cursor = cursor.deletingLastPathComponent()
        }
        return parts.isEmpty ? folder.lastPathComponent : parts.joined(separator: "/")
    }

    private func actionRow(showTitles: Bool, showWatermarkTitle: Bool) -> some View {
        HStack(spacing: 5) {
            actionChip(copied ? "已复制" : "复制", icon: copied ? "checkmark" : "doc.on.doc", showTitle: showTitles, active: copied) {
                let nsImage = NSImage(
                    cgImage: item.renderedImage,
                    size: NSSize(width: item.renderedImage.width, height: item.renderedImage.height)
                )
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.writeObjects([nsImage])
                copied = true
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            }
            actionChip("分享", icon: "square.and.arrow.up", showTitle: showTitles) {
                guard let anchor = shareAnchor, anchor.window != nil else { return }
                let picker = NSSharingServicePicker(items: [item.fileURL])
                picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
            }
            .background(ShareAnchorView { view in
                if view.window != nil { shareAnchor = view }
            })
            actionChip("访达", icon: "folder", showTitle: showTitles) {
                NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
            }
            Spacer(minLength: 2)
            if item.danmakuImage != nil {
                actionChip(
                    item.includeDanmaku ? "含弹幕" : "弹幕",
                    icon: "text.bubble",
                    showTitle: false,
                    active: item.includeDanmaku
                ) {
                    chrome.toggleScreenshotDanmaku()
                }
            }
            actionChip(
                item.watermark ? "去水印" : "加水印",
                icon: item.watermark ? "seal.fill" : "seal",
                showTitle: showWatermarkTitle,
                active: item.watermark
            ) {
                chrome.toggleScreenshotWatermark()
            }
        }
    }

    private func actionChip(
        _ title: String,
        icon: String,
        showTitle: Bool,
        active: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Group {
                if showTitle {
                    HStack(spacing: 3) {
                        Image(systemName: icon)
                        Text(title)
                    }
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 7)
                } else {
                    Image(systemName: icon)
                        .frame(width: 18)
                        .padding(.horizontal, 5)
                }
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(active ? Theme.accent : Color(rgb: 0xF5F5F7, opacity: 0.92))
            .frame(height: 24)
            .background(active ? Theme.accentSoft : .white.opacity(0.10), in: Capsule())
            .overlay(Capsule().strokeBorder(active ? Theme.accentBorder : .clear, lineWidth: 0.75))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct ShareAnchorView: NSViewRepresentable {
    let onView: @MainActor (NSView) -> Void

    final class AnchorView: NSView {
        var onWindow: ((NSView) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { onWindow?(self) }
        }
    }

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView(frame: .zero)
        view.onWindow = { v in Task { @MainActor in onView(v) } }
        return view
    }

    func updateNSView(_ nsView: AnchorView, context: Context) {
        nsView.onWindow = { v in Task { @MainActor in onView(v) } }
        if nsView.window != nil { Task { @MainActor in onView(nsView) } }
    }
}

// MARK: - CoreGraphics watermark & optional danmaku compositor

enum ScreenshotWatermark {
    @MainActor
    static func loadAppLogoCGImage() -> CGImage? {
        let image: NSImage? = {
            if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
               let fromBundle = NSImage(contentsOf: url) {
                return fromBundle
            }
            return NSApp?.applicationIconImage
        }()
        guard let image else { return nil }
        var rect = CGRect(origin: .zero, size: CGSize(width: 128, height: 128))
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    nonisolated static func writePNG(_ image: CGImage, to url: URL) -> Bool {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }

    nonisolated static func render(
        _ raw: CGImage,
        danmaku: CGImage?,
        watermark: Bool,
        logo: CGImage?,
        title: String,
        timeLabel: String,
        dateLabel: String
    ) -> CGImage {
        guard watermark || danmaku != nil else { return raw }
        let w = raw.width
        let h = raw.height
        guard w > 0, h > 0, let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return raw }

        let canvas = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.draw(raw, in: canvas)
        if let danmaku {
            ctx.draw(danmaku, in: canvas)
        }
        guard watermark else { return ctx.makeImage() ?? raw }

        let scale = max(0.75, min(1.6, CGFloat(h) / 1080.0))
        let fontSize = 14.5 * scale
        let logoSize: CGFloat = logo != nil ? 22.0 * scale : 0
        let logoGap: CGFloat = logo != nil ? 9.0 * scale : 0
        let padX = 14.0 * scale
        let padY = 8.0 * scale
        let margin = 24.0 * scale
        let text = "Aroha · \(title) · \(timeLabel) · \(dateLabel)"
        let font = CTFontCreateWithName("SF Pro Text" as CFString, fontSize, nil)
        let textColor = CGColor(srgbRed: 0.96, green: 0.95, blue: 0.93, alpha: 0.95)
        let attrs = [
            kCTFontAttributeName as String: font,
            kCTForegroundColorAttributeName as String: textColor,
        ] as CFDictionary
        guard let attrString = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs) else {
            return ctx.makeImage() ?? raw
        }
        let line = CTLineCreateWithAttributedString(attrString)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))

        let pillW = padX * 2 + logoSize + logoGap + textWidth
        let pillH = max(logoSize, ascent + descent) + padY * 2
        let pillRect = CGRect(x: CGFloat(w) - margin - pillW, y: margin, width: pillW, height: pillH)
        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil)

        ctx.saveGState()
        ctx.addPath(pillPath)
        ctx.setFillColor(red: 0.06, green: 0.06, blue: 0.11, alpha: 0.66)
        ctx.fillPath()
        ctx.addPath(pillPath)
        ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.16)
        ctx.setLineWidth(max(1.0, scale))
        ctx.strokePath()
        ctx.restoreGState()

        if let logo {
            let logoRect = CGRect(
                x: pillRect.minX + padX,
                y: pillRect.minY + (pillH - logoSize) * 0.5,
                width: logoSize,
                height: logoSize
            )
            let radius = logoSize * 0.24
            let clipPath = CGPath(roundedRect: logoRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.saveGState()
            ctx.addPath(clipPath)
            ctx.clip()
            ctx.interpolationQuality = .high
            ctx.draw(logo, in: logoRect)
            ctx.restoreGState()
        }

        ctx.saveGState()
        ctx.textMatrix = .identity
        let baselineY = pillRect.midY - (ascent - descent) * 0.5
        ctx.textPosition = CGPoint(x: pillRect.minX + padX + logoSize + logoGap, y: baselineY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()

        return ctx.makeImage() ?? raw
    }
}
