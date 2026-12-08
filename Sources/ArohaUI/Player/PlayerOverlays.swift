import SwiftUI
import AppKit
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
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .environment(\.colorScheme, .dark)
                    .transition(.opacity)
                    .id(message)
            }
            Spacer()
        }
        .padding(.top, 64)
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
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 60)
        .padding(.leading, 16)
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

/// After ⌘⇧S: the shot with "在 Finder 中显示".
struct PlayerScreenshotToast: View {
    let chrome: PlayerChrome
    @State private var image: NSImage?

    var body: some View {
        VStack {
            Spacer()
            HStack {
                if let url = chrome.screenshot {
                    HStack(spacing: 12) {
                        if let image {
                            Image(nsImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 128)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("截图已保存").font(.system(size: 13, weight: .semibold))
                            Text(url.lastPathComponent)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: 200, alignment: .leading)
                            Button("在 Finder 中显示") {
                                NSWorkspace.shared.activateFileViewerSelecting([url])
                            }
                            .controlSize(.small)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(10)
                    .frostedPanel()
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    .onHover { chrome.hoveringControls = $0 }
                }
                Spacer()
            }
            .padding(.leading, 24)
            .padding(.bottom, 130)
        }
        .animation(.snappy(duration: 0.25), value: chrome.screenshot)
        .task(id: chrome.screenshot) {
            guard let url = chrome.screenshot else { image = nil; return }
            let loaded = await Task.detached { NSImage(contentsOf: url).map(UncheckedImage.init) }.value
            image = loaded?.image
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled, chrome.screenshot == url { chrome.screenshot = nil }
        }
    }
}

private struct UncheckedImage: @unchecked Sendable {
    let image: NSImage
}
