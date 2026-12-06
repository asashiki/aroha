#if os(macOS)
import AppKit
import PlezyKit
import SwiftUI

/// Aroha's layers over the picture, under the controls: danmaku, debug HUD, screenshot shutter/preview HUD,
/// short messages, A/B compare pill, and the not-matched banner. Also wires `C`, `I`, and `⌘⇧S` shortcuts
/// as well as the in-player OP/ED auto-skip helper.
struct ArohaVideoLayer: View {
    let playback: PlayerModel
    @State private var dm = ArohaDanmaku.shared
    @State private var player = ArohaPlayerState.shared
    @State private var episode: ArohaWatchedEpisode?
    @State private var keyMonitor: Any?

    var body: some View {
        ZStack {
            if ArohaModule.danmaku.isOn {
                ArohaDanmakuLayer()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            VStack {
                HStack(alignment: .top) {
                    ArohaDebugHud().padding(.top, 56).padding(.leading, 20)
                    Spacer()
                }
                Spacer()
            }
            VStack(spacing: 8) {
                if player.compare {
                    compareBadge.padding(.top, 56)
                }
                ArohaToast().padding(.top, player.compare ? 4 : 64)
                Spacer()
                if ArohaModule.danmaku.isOn { ArohaDanmakuBanner().padding(.bottom, 150) }
            }
            if dm.inlinePanel {
                ArohaDanmakuPanel()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        Button { dm.inlinePanel = false } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                            .buttonStyle(.plain)
                            .padding(8)
                    }
                    .shadow(radius: 20)
            }
            VStack {
                HStack(alignment: .top) {
                    Spacer()
                    if let item = player.currentScreenshot {
                        ArohaScreenshotToast(item: item)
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
            .animation(.spring(response: 0.34, dampingFraction: 0.86), value: player.currentScreenshot?.id)

            if player.screenshotFlash {
                Color.white.opacity(0.68)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.14), value: player.screenshotFlash)
        .onAppear { installKeyMonitor() }
        .onDisappear {
            removeKeyMonitor()
            player.bindShow(key: nil)
            dm.stop()
        }
        .task(id: ObjectIdentifier(playback.playback)) {
            for await info in playback.playback.session.info {
                dm.play(Self.target(info: info, request: playback.playback.request))
                episode = ArohaWatchedEpisode(info: info)
                let showKey = info.item.flatMap { item -> String? in
                    if item.kind == .episode { return item.grandparentTitle ?? item.title }
                    return item.title
                }
                player.bindShow(key: showKey)
                player.screenshotTitle = Self.screenshotTitle(info: info)
            }
        }
        .task(id: autoSkipTaskKey) {
            let prompt = playback.state.state.prompt
            if prompt == nil || (prompt?.text != nil && player.dismissedSkipKey != nil && player.dismissedSkipKey != prompt?.text) {
                if prompt == nil { player.dismissedSkipKey = nil }
            }
            guard let prompt, prompt.kind != .upNext, player.dismissedSkipKey != prompt.text else { return }
            if !player.autoSkipEnabled {
                if prompt.progress != nil {
                    _ = playback.store.onInput(event: InputEventFocusMove.shared)
                }
                return
            }
            guard prompt.progress == nil else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled,
                  player.autoSkipEnabled,
                  player.dismissedSkipKey != prompt.text,
                  playback.state.state.prompt?.kind != .upNext,
                  !playback.state.state.paused else { return }
            playback.store.dispatch(command: prompt.command)
        }
        .task(id: episode) {
            // Bangumi: the episode marked 看过 once 90 % of it has played.
            guard let episode, ArohaModule.bangumi.isOn, ArohaBangumi.shared.token != nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                let c = ArohaPlayback.shared.clock()
                if c.duration > 60, c.position / c.duration >= 0.9 {
                    let line = await ArohaBangumi.shared.markWatched(seriesId: episode.seriesId, series: episode.series, original: nil,
                                                                     season: episode.season, episode: episode.episode, year: nil)
                    ArohaPlayerState.shared.show(line)
                    return
                }
            }
        }
    }

    private var autoSkipTaskKey: String {
        let p = playback.state.state.prompt
        return "\(p?.kind.name ?? "none")|\(p?.text ?? "")|\(p?.progress != nil)|\(player.autoSkipEnabled)|\(playback.state.state.paused)"
    }

    private var compareBadge: some View {
        HStack(spacing: 6) {
            Image(systemName: "rectangle.split.2x1")
                .font(.system(size: 11.5, weight: .semibold))
            Text("原画对比中（已关闭滤镜与补帧）· 按 C 恢复")
                .font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(Palette.onVideo)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.black.opacity(0.62), in: Capsule())
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
        .allowsHitTesting(false)
        .accessibilityIdentifier("aroha.compare.badge")
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Local key monitor always fires on the main thread.
            nonisolated(unsafe) let event = event
            let handled = MainActor.assumeIsolated { Self.handleShortcut(event) }
            return handled ? nil : event
        }
    }

    @MainActor
    private static func handleShortcut(_ event: NSEvent) -> Bool {
        if NSApp.keyWindow?.firstResponder is NSTextView { return false }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }
        if mods == [.command, .shift], chars == "s" {
            ArohaPlayback.shared.captureScreenshot()
            return true
        }
        guard mods.isDisjoint(with: [.command, .control, .option]) else { return false }
        switch chars {
        case "c":
            guard ArohaModule.quality.isOn else { return false }
            let s = ArohaPlayerState.shared
            s.compare.toggle()
            s.show(s.compare ? "已切换为原画对比（按 C 恢复）" : "已恢复画质增强")
            return true
        case "i":
            let s = ArohaPlayerState.shared
            s.debugHud.toggle()
            s.show(s.debugHud ? "渲染性能 HUD 已开启" : "渲染性能 HUD 已关闭")
            return true
        default:
            return false
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private static func screenshotTitle(info: SessionInfo) -> String {
        guard let item = info.item else { return "Aroha" }
        if item.kind == .episode, let series = item.grandparentTitle, !series.isEmpty {
            if let ep = item.index?.intValue {
                let s = item.parentIndex?.intValue ?? 1
                return "\(series) S\(s)E\(ep)"
            }
            return series
        }
        return item.title ?? "Aroha"
    }

    struct ArohaWatchedEpisode: Hashable {
        let seriesId: String, series: String, season: Int, episode: Int
        init?(info: SessionInfo) {
            guard !info.trailer, !info.live, let item = info.item, item.kind == .episode, let sid = item.grandparentId,
                  let series = item.grandparentTitle, let ep = item.index?.intValue else { return nil }
            seriesId = sid; self.series = series; season = item.parentIndex?.intValue ?? 1; episode = ep
        }
    }

    static func target(info: SessionInfo, request: PlayRequest) -> DanmakuTarget? {
        guard !info.trailer, !info.live, let item = info.item else { return nil }
        let server = request.globalKey?.split(separator: ":").first.map(String.init) ?? ""
        switch item.kind {
        case .episode:
            guard let series = item.grandparentTitle, !series.isEmpty else { return nil }
            let season = item.parentIndex?.intValue ?? 1
            return DanmakuTarget(key: "\(server):\(item.grandparentId ?? series)#\(season)", series: series, original: nil,
                                 season: season, episode: item.index?.intValue, movie: false)
        case .movie:
            guard let title = item.title, !title.isEmpty else { return nil }
            return DanmakuTarget(key: "\(server):\(item.id)", series: title, original: item.originalTitle, season: 1,
                                 episode: nil, movie: true)
        default:
            return nil
        }
    }
}

/// macOS-native floating screenshot preview card with instant Copy / Share / Finder / Watermark toggle.
private struct ArohaScreenshotToast: View {
    let item: ArohaScreenshotItem
    @State private var state = ArohaPlayerState.shared
    @State private var hovering = false
    @State private var copied = false
    @State private var shareAnchor: NSView?

    private var previewSize: CGSize {
        let aspect = item.cgImage.height > 0 ? CGFloat(item.cgImage.width) / CGFloat(item.cgImage.height) : 16.0 / 9.0
        let width: CGFloat = 248
        let height = min(176, max(108, width / max(0.5, aspect)))
        return CGSize(width: width, height: height)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                Image(nsImage: NSImage(cgImage: item.cgImage, size: NSSize(width: item.cgImage.width, height: item.cgImage.height)))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: previewSize.width, height: previewSize.height)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                    )

                Button {
                    state.currentScreenshot = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 22, height: 22)
                        .background(.black.opacity(0.62), in: Circle())
                }
                .buttonStyle(.plain)
                .padding(6)
            }

            HStack(spacing: 6) {
                Text("\(item.timeLabel) · 已存至 \(savedFolderLabel)")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.fileURL.deletingLastPathComponent().path)
                Spacer(minLength: 4)
            }

            // Labels differ in width per language; never let them wrap. Fall back to fewer
            // titles (icons keep tooltips + accessibility labels) when the row would overflow.
            ViewThatFits(in: .horizontal) {
                actionRow(showTitles: true, showWatermarkTitle: true)
                actionRow(showTitles: false, showWatermarkTitle: true)
                actionRow(showTitles: false, showWatermarkTitle: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .frame(width: previewSize.width + 20)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.38), radius: 18, y: 8)
        .onHover { hovering = $0 }
        .task(id: "\(item.id.uuidString)|\(item.watermark)|\(hovering)") {
            guard !hovering else { return }
            try? await Task.sleep(for: .seconds(5.5))
            guard !Task.isCancelled, !hovering, state.currentScreenshot?.id == item.id else { return }
            state.currentScreenshot = nil
        }
        .accessibilityIdentifier("aroha.screenshot.preview")
    }

    /// "图片/Aroha" in zh, "Pictures/Aroha" in en — Finder's localized names, relative to home.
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
            actionChip(copied ? "已复制" : "复制", icon: copied ? "checkmark" : "doc.on.doc", showTitle: showTitles) {
                let nsImage = NSImage(cgImage: item.cgImage, size: NSSize(width: item.cgImage.width, height: item.cgImage.height))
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
                // ViewThatFits may build rows it never shows; only keep the on-screen anchor.
                if view.window != nil { shareAnchor = view }
            })
            actionChip("访达", icon: "folder", showTitle: showTitles) {
                NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
            }
            Spacer(minLength: 2)
            actionChip(item.watermark ? "去水印" : "加水印", icon: item.watermark ? "seal.fill" : "seal",
                       showTitle: showWatermarkTitle) {
                ArohaPlayback.shared.toggleCurrentScreenshotWatermark()
            }
        }
    }

    private func actionChip(_ title: LocalizedStringKey, icon: String, showTitle: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if showTitle {
                    HStack(spacing: 3) {
                        Image(systemName: icon)
                        Text(title)
                    }
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 6)
                } else {
                    Image(systemName: icon)
                        .frame(width: 18)
                        .padding(.horizontal, 5)
                }
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white.opacity(0.92))
            .frame(height: 24)
            .background(Color.white.opacity(0.11), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(Text(title))
        .accessibilityLabel(Text(title))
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
#endif
