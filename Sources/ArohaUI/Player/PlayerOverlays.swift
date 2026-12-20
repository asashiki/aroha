import SwiftUI
import AppKit
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers
import ArohaCore
import ArohaDesign
import ArohaPlayer

/// Episode actions live in the lower corner, separate from transient playback errors.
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
        default:
            EmptyView()
        }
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

// MARK: - Screenshot model & preview

struct ScreenshotOptions: Sendable {
    var subtitles = Settings.bool(.screenshotIncludeSubtitles, default: false)
    var danmaku = Settings.bool(.screenshotIncludeDanmaku, default: false)
    var watermark = Settings.bool(.screenshotWatermark, default: false)

    func persist(_ key: WritableKeyPath<Self, Bool>) {
        switch key {
        case \.subtitles: Settings.set(.screenshotIncludeSubtitles, subtitles)
        case \.danmaku: Settings.set(.screenshotIncludeDanmaku, danmaku)
        case \.watermark: Settings.set(.screenshotWatermark, watermark)
        default: break
        }
    }
}

/// Only retain display metadata from shutter time. Never derive a caption from a stream URL or parent folder.
struct ScreenshotStamp: Sendable {
    let title: String
    let episode: String?
    let time: String

    init(title: String, episode: String?, time: String) {
        var text = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if text.hasPrefix("/") || text.hasPrefix("~/") || text.contains("://") ||
            text.contains("\\") || text.contains("?token=") {
            text = ""
        }
        // A dropped file has no media-server episode metadata. Keep an explicit SxxExx
        // suffix separate so it survives truncation of a long filename.
        var label = episode
        if label == nil, let match = text.range(of: #"(?i)\bS\d{1,3}[: _.-]?E\d{1,4}\b"#, options: .regularExpression) {
            label = String(text[match]).uppercased()
            let prefix = text[..<match.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: " -._[]()"))
            text = prefix.isEmpty ? String(text[match.upperBound...]).trimmingCharacters(in: .whitespaces) : prefix
        }
        self.title = String(text.prefix(512))
        self.episode = label
        self.time = time
    }
}

struct ScreenshotItem: Identifiable, Sendable {
    let id: UUID
    var fileURL: URL
    let frame: ScreenshotFrame
    let danmaku: CGImage?
    let stamp: ScreenshotStamp
    var options: ScreenshotOptions
    var rendered: CGImage

    /// Only publish the new preview after its matching PNG is safely on disk.
    func saved(replacing: Bool) async -> Self? {
        await Task.detached(priority: .userInitiated) {
            let raw = options.subtitles ? (frame.subtitled ?? frame.video) : frame.video
            guard let image = ScreenshotCompositor.render(raw, danmaku: options.danmaku ? danmaku : nil,
                                                          stamp: options.watermark ? stamp : nil),
                  let data = ScreenshotCompositor.png(image) else { return nil as Self? }
            var updated = self
            updated.rendered = image
            do {
                if replacing {
                    try data.write(to: fileURL, options: .atomic)
                } else {
                    // Two shots taken within the same second may start before either has been saved.
                    do { try data.write(to: fileURL, options: .withoutOverwriting) }
                    catch CocoaError.fileWriteFileExists {
                        updated.fileURL = fileURL.deletingPathExtension().appendingPathExtension(
                            "\(id.uuidString.prefix(8)).png")
                        try data.write(to: updated.fileURL, options: .withoutOverwriting)
                    }
                }
                return updated
            } catch {
                return nil
            }
        }.value
    }
}

struct PlayerScreenshotToast: View {
    let chrome: PlayerChrome

    var body: some View {
        VStack {
            HStack {
                Spacer()
                if let item = chrome.screenshot {
                    ScreenshotPreview(item: item, chrome: chrome)
                        .id(item.id)
                        .padding(.top, 56)
                        .padding(.trailing, 20)
                        .transition(.opacity.combined(with: .offset(y: -6)))
                }
            }
            Spacer()
        }
        .animation(.easeOut(duration: 0.18), value: chrome.screenshot?.id)
    }
}

private struct ScreenshotPreview: View {
    let item: ScreenshotItem
    let chrome: PlayerChrome
    @State private var sharing = ScreenshotShare()
    @State private var lastInteraction = ContinuousClock.now
    @State private var copied = false
    private var busy: Bool { sharing.isPresented || chrome.isEditingScreenshot }

    private var image: NSImage {
        NSImage(cgImage: item.rendered, size: NSSize(width: item.rendered.width, height: item.rendered.height))
    }

    var body: some View {
        VStack(spacing: 5) {
            let ratio = CGFloat(item.rendered.width) / CGFloat(max(1, item.rendered.height))
            Image(nsImage: image)
                .resizable().scaledToFit()
                .frame(width: min(264, 208 * ratio), height: min(208, 264 / ratio))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topTrailing) {
                    Button {
                        guard chrome.screenshot?.id == item.id else { return }
                        sharing.close()
                        chrome.dismissScreenshot()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .frame(width: 22, height: 22)
                            .background(.black.opacity(0.65), in: Circle())
                    }
                    .buttonStyle(.plain).padding(6).help("关闭截图")
                }
                .overlay(alignment: .bottomLeading) {
                    Text(item.stamp.time).monospacedDigit().font(.system(size: 11, weight: .medium))
                        .shadow(color: .black, radius: 3).padding(7).allowsHitTesting(false)
                }

            HStack(spacing: 2) {
                option("字幕", \.subtitles, enabled: item.frame.subtitled != nil)
                option("弹幕", \.danmaku, enabled: item.danmaku != nil)
                option("水印", \.watermark)
                Spacer(minLength: 4)
                action(copied ? "已复制" : "复制", icon: copied ? "checkmark" : "doc.on.doc") {
                    let board = NSPasteboard.general
                    board.clearContents()
                    copied = board.writeObjects([image])
                }
                action("在访达中显示", icon: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
                }
                action("分享", icon: "square.and.arrow.up") {
                    sharing.present(item.fileURL)
                }
                .background(ShareAnchorView(session: sharing))
            }
            .disabled(busy)
            .font(.system(size: 12, weight: .medium))
            .frame(width: 264)
        }
        .padding(8)
        .foregroundStyle(.white)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.24), radius: 14, y: 5)
        .onContinuousHover { _ in lastInteraction = .now }
        .onDisappear { sharing.close() }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { copied = false }
        }
        .task(id: busy) {
            // Mouse exit events can be lost while the picker owns the pointer. Track actual
            // interaction instead of letting a stale hover flag pin the preview forever.
            guard !busy else { return }
            lastInteraction = .now
            while !Task.isCancelled {
                let deadline = lastInteraction.advanced(by: .milliseconds(5500))
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                guard !busy, chrome.screenshot?.id == item.id else { return }
                if lastInteraction.advanced(by: .milliseconds(5500)) <= .now {
                    chrome.dismissScreenshot()
                    return
                }
            }
        }
    }

    private func option(_ title: String, _ key: WritableKeyPath<ScreenshotOptions, Bool>, enabled: Bool = true) -> some View {
        let selected = enabled && item.options[keyPath: key]
        return Button {
            copied = false
            lastInteraction = .now
            chrome.editScreenshot(key)
        } label: {
            Text(title).padding(.horizontal, 7).frame(height: 25)
                .foregroundStyle(selected ? Color.black : Color.white.opacity(0.85))
                .background(selected ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.45)
        .help(enabled ? (selected ? "移除" : "添加") + title : "当前帧没有可切换的" + title)
        .accessibilityValue(selected ? "已开" : "已关")
    }

    private func action(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
        Button {
            lastInteraction = .now
            perform()
        } label: {
            Image(systemName: icon).frame(width: 29, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
}

@MainActor @Observable
private final class ScreenshotShare: NSObject, @preconcurrency NSSharingServicePickerDelegate {
    @ObservationIgnored weak var anchor: NSView?
    private var picker: NSSharingServicePicker?
    var isPresented: Bool { picker != nil }

    func present(_ url: URL) {
        guard let anchor, anchor.window != nil, picker == nil else { return }
        let servicePicker = NSSharingServicePicker(items: [url])
        picker = servicePicker
        servicePicker.delegate = self
        servicePicker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    func sharingServicePicker(_ sender: NSSharingServicePicker, didChoose service: NSSharingService?) {
        // AppKit passes nil for a cancelled picker.
        if picker === sender { picker = nil }
    }

    func close() {
        picker?.delegate = nil
        picker?.close()
        picker = nil
    }
}

private struct ShareAnchorView: NSViewRepresentable {
    let session: ScreenshotShare

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        session.anchor = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        session.anchor = nsView
    }
}

enum ScreenshotCompositor {
    static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    static func render(_ raw: CGImage, danmaku: CGImage?, stamp: ScreenshotStamp?) -> CGImage? {
        guard stamp != nil || danmaku != nil else { return raw }
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: raw.width, height: raw.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        let canvas = CGRect(x: 0, y: 0, width: raw.width, height: raw.height)
        ctx.draw(raw, in: canvas)
        if let danmaku { ctx.draw(danmaku, in: canvas) }
        if let stamp { draw(stamp, on: raw, in: ctx, canvas: canvas) }
        return ctx.makeImage()
    }

    private static func draw(_ stamp: ScreenshotStamp, on raw: CGImage, in ctx: CGContext, canvas: CGRect) {
        let size = min(canvas.width / 28, max(8, min(canvas.width / 91, canvas.height / 51)))
        let inset = 1.4 * size
        let gap = 0.72 * size
        func line(_ text: String, size: CGFloat, font: String) -> CTLine {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: CTFontCreateWithName(font as CFString, size, nil),
                NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
            ]
            return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        }
        func width(_ line: CTLine) -> CGFloat { CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) }

        // Keep the title in its own bidirectional text run. Only this run can be truncated.
        let brand = line("Aroha", size: size * 1.1, font: "HelveticaNeue-Bold")
        let detail = line([stamp.episode, stamp.time].compactMap { $0 }.joined(separator: "  ·  "),
                          size: size * 0.93, font: "HelveticaNeue-Medium")
        let maxWidth = min(canvas.width - 2 * inset, max(canvas.width * 0.52, 27 * size))
        var runs = [brand]
        let titleWidth = maxWidth - width(brand) - width(detail) - 2 * gap
        if !stamp.title.isEmpty, titleWidth > size {
            let title = line(stamp.title, size: size, font: "HelveticaNeue-Medium")
            let ellipsis = line("…", size: size, font: "HelveticaNeue-Medium")
            if let fitted = CTLineCreateTruncatedLine(title, titleWidth, .end, ellipsis) { runs.append(fitted) }
        }
        runs.append(detail)
        let total = runs.map(width).reduce(0, +) + gap * CGFloat(runs.count - 1)
        let left = canvas.width - inset - total
        let sample = CGRect(x: left, y: canvas.height - inset - size, width: total, height: size)
        let light = isLight(raw, in: sample)
        ctx.setFillColor(gray: light ? 0.055 : 1, alpha: 0.89)
        ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.045), blur: size * 0.16,
                      color: CGColor(gray: light ? 1 : 0, alpha: 0.85))
        var x = left
        for run in runs {
            ctx.textPosition = CGPoint(x: x, y: inset)
            CTLineDraw(run, ctx)
            x += width(run) + gap
        }
    }

    private static func isLight(_ image: CGImage, in area: CGRect) -> Bool {
        guard let strip = image.cropping(to: area.integral),
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return false }
        context.interpolationQuality = .high
        context.draw(strip, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (context.data?.load(as: UInt8.self) ?? 0) > 146
    }
}
