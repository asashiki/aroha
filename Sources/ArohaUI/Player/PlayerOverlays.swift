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
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background {
                        Capsule()
                            .fill(.ultraThinMaterial)
                            .overlay(Capsule().fill(Color(rgb: 0x14151A, opacity: 0.78)))
                    }
                    .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.75))
                    .environment(\.colorScheme, .dark)
                    .transition(.opacity)
                    .id(message)
            }
            Spacer()
        }
        .padding(.top, 74)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.18), value: model.osdMessage)
        .task(id: model.osdMessage) {
            guard model.osdMessage != nil else { return }
            try? await Task.sleep(for: .seconds(1.3))
            if !Task.isCancelled { model.osdMessage = nil }
        }
    }
}

/// "播放信息": source, decoding, frame rates, drops, cache (I).
struct PlayerStatsHUD: View {
    let model: PlayerModel

    var body: some View {
        let v = model.video
        let s = model.stats
        VStack(alignment: .leading, spacing: 3) {
            line("片源", "\(v.width)×\(v.height) · \(fps(v.fps)) fps · \(v.codec.map(shortCodec) ?? "-")\(s.bitrate > 0 ? String(format: " · %.1f Mbps", s.bitrate / 1e6) : "")")
            line("格式", "\(v.pixelFormat ?? "-")\(v.isHDR ? " · HDR" : "")")
            line("解码", v.hwdec.map { $0 == "no" || $0.isEmpty ? "软解" : "硬解 \($0)" } ?? "-")
            line("帧率", "滤镜后 \(fps(s.estimatedVFFPS)) · 屏幕 \(fps(s.displayFPS))")
            line("丢帧", "输出 \(s.droppedFrames) · 解码 \(s.decoderDroppedFrames)")
            line("同步", String(format: "%+.3f s", s.avsync))
            line("缓存", String(format: "%.1f s", s.cacheSeconds))
        }
        .font(.system(size: 10.5, design: .monospaced))
        .foregroundStyle(.white.opacity(0.9))
        .padding(10)
        .background(Color(rgb: 0x14151A, opacity: 0.78), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.10), lineWidth: 0.75))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 74)
        .padding(.leading, 18)
        .allowsHitTesting(false)
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).foregroundStyle(.white.opacity(0.55)).frame(width: 34, alignment: .leading)
            Text(value)
        }
    }

    private func fps(_ value: Double) -> String { value > 0 ? String(format: "%.3f", value) : "-" }
    private func shortCodec(_ codec: String) -> String { codec.components(separatedBy: " / ").first ?? codec }
}

// MARK: - Screenshot model & preview toast

struct ScreenshotItem: Identifiable, Equatable {
    let id: UUID
    let fileURL: URL
    let rawImage: CGImage
    var renderedImage: CGImage
    let title: String
    let timeLabel: String
    var watermark: Bool

    static func == (lhs: ScreenshotItem, rhs: ScreenshotItem) -> Bool {
        lhs.id == rhs.id && lhs.watermark == rhs.watermark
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
                        .padding(.top, chrome.isFullscreen ? 58 : 74)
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
        .task(id: "\(item.id.uuidString)|\(item.watermark)|\(hovering)") {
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
            .foregroundStyle(active ? Theme.accent : .white.opacity(0.92))
            .frame(height: 24)
            .background(active ? Theme.accent.opacity(0.18) : .white.opacity(0.10), in: Capsule())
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

// MARK: - CoreGraphics watermark renderer

enum ScreenshotWatermark {
    nonisolated static func writePNG(_ image: CGImage, to url: URL) -> Bool {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }

    nonisolated static func render(_ raw: CGImage, watermark: Bool, title: String, timeLabel: String) -> CGImage {
        guard watermark else { return raw }
        let w = raw.width
        let h = raw.height
        guard w > 0, h > 0, let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return raw }

        ctx.draw(raw, in: CGRect(x: 0, y: 0, width: w, height: h))

        let scale = max(0.75, min(1.6, CGFloat(h) / 1080.0))
        let fontSize = 15.0 * scale
        let logoSize = 18.0 * scale
        let padX = 14.0 * scale
        let padY = 8.0 * scale
        let margin = 24.0 * scale
        let text = "Aroha · \(title) · \(timeLabel)"
        let font = CTFontCreateWithName("SF Pro Text" as CFString, fontSize, nil)
        let textColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.94)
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

        let pillW = padX * 2 + logoSize + 8 * scale + textWidth
        let pillH = max(logoSize, ascent + descent) + padY * 2
        let pillRect = CGRect(x: CGFloat(w) - margin - pillW, y: margin, width: pillW, height: pillH)
        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil)

        ctx.saveGState()
        ctx.addPath(pillPath)
        ctx.setFillColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 0.56)
        ctx.fillPath()
        ctx.addPath(pillPath)
        ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.16)
        ctx.setLineWidth(max(1.0, scale))
        ctx.strokePath()
        ctx.restoreGState()

        let logoY = pillRect.minY + (pillH - logoSize) * 0.5
        drawArohaLogo(in: ctx, origin: CGPoint(x: pillRect.minX + padX, y: logoY), size: logoSize)

        ctx.saveGState()
        ctx.textMatrix = .identity
        let baselineY = pillRect.midY - (ascent - descent) * 0.5
        ctx.textPosition = CGPoint(x: pillRect.minX + padX + logoSize + 8 * scale, y: baselineY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()

        return ctx.makeImage() ?? raw
    }

    nonisolated private static func drawArohaLogo(in ctx: CGContext, origin: CGPoint, size: CGFloat) {
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.96)
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y + size)
        ctx.scaleBy(x: size / 24.0, y: -size / 24.0)
        ctx.setFillColor(white)
        ctx.setStrokeColor(white)

        let p1 = CGMutablePath()
        p1.move(to: CGPoint(x: 4.6, y: 18.8))
        p1.addLine(to: CGPoint(x: 10.1, y: 6.2))
        p1.addCurve(to: CGPoint(x: 12.2, y: 6.0), control1: CGPoint(x: 10.5, y: 5.3), control2: CGPoint(x: 11.7, y: 5.2))
        p1.addLine(to: CGPoint(x: 13.4, y: 7.7))
        p1.addLine(to: CGPoint(x: 8.9, y: 19.0))
        p1.addCurve(to: CGPoint(x: 7.3, y: 20.0), control1: CGPoint(x: 8.6, y: 19.6), control2: CGPoint(x: 8.0, y: 20.0))
        p1.addLine(to: CGPoint(x: 5.6, y: 20.0))
        p1.addCurve(to: CGPoint(x: 4.6, y: 18.8), control1: CGPoint(x: 4.7, y: 20.0), control2: CGPoint(x: 4.2, y: 19.5))
        p1.closeSubpath()
        ctx.addPath(p1)
        ctx.fillPath()

        let p2 = CGMutablePath()
        p2.move(to: CGPoint(x: 12.1, y: 7.0))
        p2.addCurve(to: CGPoint(x: 14.0, y: 7.0), control1: CGPoint(x: 12.5, y: 6.3), control2: CGPoint(x: 13.5, y: 6.3))
        p2.addLine(to: CGPoint(x: 19.6, y: 15.0))
        p2.addCurve(to: CGPoint(x: 19.0, y: 16.9), control1: CGPoint(x: 20.1, y: 15.7), control2: CGPoint(x: 19.8, y: 16.7))
        p2.addLine(to: CGPoint(x: 10.9, y: 19.4))
        p2.addCurve(to: CGPoint(x: 9.8, y: 18.0), control1: CGPoint(x: 10.1, y: 19.7), control2: CGPoint(x: 9.4, y: 18.8))
        p2.addLine(to: CGPoint(x: 11.0, y: 15.5))
        p2.addLine(to: CGPoint(x: 15.7, y: 14.2))
        p2.addLine(to: CGPoint(x: 12.1, y: 9.3))
        p2.closeSubpath()
        ctx.addPath(p2)
        ctx.fillPath()

        let p3 = CGMutablePath()
        p3.move(to: CGPoint(x: 11.8, y: 12.2))
        p3.addLine(to: CGPoint(x: 14.2, y: 13.6))
        p3.addLine(to: CGPoint(x: 11.8, y: 15.0))
        p3.closeSubpath()
        ctx.addPath(p3)
        ctx.fillPath()

        ctx.translateBy(x: 13.2, y: 6.2)
        ctx.rotate(by: 16.0 * .pi / 180.0)
        ctx.setLineWidth(1.35)
        ctx.strokeEllipse(in: CGRect(x: -5.6, y: -1.65, width: 11.2, height: 3.3))
        ctx.restoreGState()
    }
}
