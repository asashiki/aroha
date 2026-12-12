import SwiftUI
import AppKit
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// Top bar (back, title), the floating obsidian control bar, and the skip / next-episode pills.
struct PlayerChromeLayer: View {
    let model: PlayerModel
    let chrome: PlayerChrome

    var body: some View {
        ZStack {
            if chrome.controlsVisible {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(0.62), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 120)
                    Spacer()
                    LinearGradient(colors: [.clear, .black.opacity(0.58)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 180)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
            VStack(spacing: 0) {
                if chrome.controlsVisible {
                    PlayerTopBar(model: model, chrome: chrome)
                        .transition(.opacity)
                }
                Spacer(minLength: 0)
                PlayerPills(model: model, chrome: chrome)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 12)
                if chrome.controlsVisible, model.phase != .loading || model.duration > 0 {
                    PlayerControlBar(model: model, chrome: chrome)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 20)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                }
            }
        }
    }
}

// MARK: - Top bar

/// Positioned cleanly below the macOS titlebar/traffic-light drag strip so `< 返回` is 100% responsive at all times.
struct PlayerTopBar: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    @State private var backHover = false

    var body: some View {
        HStack(spacing: 12) {
            Button { chrome.close() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 13, weight: .semibold))
                    Text("返回")
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(
                    Capsule()
                        .fill(Color(rgb: 0x14151A, opacity: backHover ? 0.85 : 0.56))
                )
                .overlay(Capsule().strokeBorder(.white.opacity(backHover ? 0.22 : 0.10), lineWidth: 0.75))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { backHover = $0 }
            .help("返回 (Esc)")
            .accessibilityLabel("返回")

            VStack(alignment: .leading, spacing: 1) {
                Text(model.request?.title ?? "")
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                if let subtitle = model.request?.subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.45), radius: 4)
            Spacer(minLength: 0)
        }
        .padding(.top, chrome.isFullscreen ? 14 : 32)
        .padding(.horizontal, 18)
        .padding(.bottom, 6)
        .onHover { chrome.setHovering("topBar", $0) }
    }
}

// MARK: - Control bar

struct PlayerControlBar: View {
    let model: PlayerModel
    let chrome: PlayerChrome

    var body: some View {
        let launcher = PlaybackLauncher.shared
        VStack(spacing: 8) {
            ZStack {
                // Leading: Volume
                HStack(spacing: 0) {
                    PlayerVolumeControl(model: model, chrome: chrome)
                    Spacer(minLength: 0)
                }

                // True horizontal center: Transport cluster
                HStack(spacing: 10) {
                    if launcher.hasPrevious {
                        PlayerIconButton(symbol: "backward.end.fill", help: "上一集") {
                            Task { try? await launcher.previous() }
                        }
                    }
                    PlayerIconButton(symbol: "gobackward.\(Self.seekSymbol(model.seekShortSeconds))", help: "快退 (←)") {
                        chrome.seek(-model.seekShortSeconds)
                    }
                    PlayerPlayButton(model: model)
                    PlayerIconButton(symbol: "goforward.\(Self.seekSymbol(model.seekShortSeconds))", help: "快进 (→)") {
                        chrome.seek(model.seekShortSeconds)
                    }
                    if launcher.hasNext {
                        PlayerIconButton(symbol: "forward.end.fill", help: "下一集") {
                            Task { try? await launcher.next() }
                        }
                    }
                }

                // Trailing: Tools & plugin controls
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(spacing: 2) {
                        ForEach(PluginHost.shared.visibleControls) { control in
                            control.content(model)
                        }
                        PlayerAudioButton(model: model, chrome: chrome)
                        PlayerSubtitleButton(model: model, chrome: chrome)
                        PlayerSpeedButton(model: model, chrome: chrome)
                        PlayerIconButton(symbol: "camera", help: "截图 (⌘⇧S)") {
                            chrome.takeScreenshot()
                        }
                        if model.canPictureInPicture {
                            PlayerIconButton(
                                symbol: model.isPictureInPicture ? "pip.exit" : "pip.enter",
                                help: model.isPictureInPicture ? "退出画中画" : "画中画",
                                active: model.isPictureInPicture
                            ) {
                                model.togglePictureInPicture()
                            }
                        }
                        PlayerMoreMenu(model: model, chrome: chrome)
                        PlayerIconButton(
                            symbol: chrome.isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                            help: chrome.isFullscreen ? "退出全屏 (F)" : "全屏 (F)"
                        ) { chrome.toggleFullscreen() }
                    }
                }
            }
            .frame(height: 36)

            PlayerTimelineRow(model: model, chrome: chrome)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .frame(maxWidth: 920)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(rgb: 0x14151A, opacity: 0.78))
                )
        }
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.36), radius: 20, y: 8)
        .environment(\.colorScheme, .dark)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onHover { chrome.setHovering("controlBar", $0) }
    }

    /// SF Symbols has gobackward.5/10/15/30/45/60/75/90.
    static func seekSymbol(_ seconds: Double) -> String {
        let options = [5, 10, 15, 30, 45, 60, 75, 90]
        let s = Int(seconds)
        return String(options.min { abs($0 - s) < abs($1 - s) } ?? 10)
    }
}

/// Plain round icon button with a hover highlight (dark player chrome).
struct PlayerIconButton: View {
    let symbol: String
    var help: String = ""
    var size: CGFloat = 15
    var active = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(active ? Theme.accent : .white.opacity(0.92))
                .frame(width: 30, height: 30)
                .background(Circle().fill(.white.opacity(hovering ? 0.14 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

struct PlayerPlayButton: View {
    let model: PlayerModel
    @State private var hovering = false

    var body: some View {
        Button { model.togglePause() } label: {
            Image(systemName: model.isPaused || model.phase == .ended ? "play.fill" : "pause.fill")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 40, height: 36)
                .background(Circle().fill(.white.opacity(hovering ? 0.14 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(model.isPaused ? "播放 (空格)" : "暂停 (空格)")
    }
}

struct PlayerVolumeControl: View {
    let model: PlayerModel
    let chrome: PlayerChrome

    var body: some View {
        HStack(spacing: 6) {
            PlayerIconButton(symbol: volumeSymbol, help: model.isMuted ? "取消静音 (M)" : "静音 (M)") {
                let nextMuted = !model.isMuted
                model.toggleMute()
                model.osdMessage = nextMuted ? "静音" : "取消静音"
                chrome.activity()
            }
            ArohaSlider(
                value: Binding(
                    get: { model.isMuted ? 0 : min(model.volume, 100) },
                    set: { v in
                        if model.isMuted, v > 0 { model.toggleMute() }
                        model.setVolume(v)
                        chrome.activity()
                    }
                ),
                in: 0...100
            )
            .frame(width: 84)
            .help("音量 \(Int(model.isMuted ? 0 : model.volume))%（↑/↓）")
        }
    }

    private var volumeSymbol: String {
        if model.isMuted || model.volume == 0 { return "speaker.slash.fill" }
        return model.volume < 34 ? "speaker.wave.1.fill" : model.volume < 67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }
}

// MARK: - Timeline

struct PlayerTimelineRow: View {
    let model: PlayerModel
    let chrome: PlayerChrome

    var body: some View {
        HStack(spacing: 10) {
            Text(PlayerFormat.time(model.position))
                .frame(minWidth: 42, alignment: .leading)
            PlayerScrubber(model: model, chrome: chrome)
                .frame(height: 16)
            Text(remaining)
                .frame(minWidth: 42, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .foregroundStyle(.white.opacity(0.82))
    }

    private var remaining: String {
        guard model.duration > 0 else { return "--:--" }
        return "-\(PlayerFormat.time(max(model.duration - model.position, 0))) · \(PlayerFormat.time(model.duration))"
    }
}

// MARK: - Pills

/// Skip intro / credits while inside a marker; next episode near the end.
struct PlayerPills: View {
    let model: PlayerModel
    let chrome: PlayerChrome

    var body: some View {
        let launcher = PlaybackLauncher.shared
        HStack(spacing: 10) {
            Spacer()
            if let marker = model.activeMarker {
                PlayerPill(symbol: "forward.fill", title: Self.skipTitle(marker.kind)) {
                    model.skipActiveMarker()
                    chrome.activity()
                }
            }
            if launcher.hasNext, showsNext, let next = launcher.nextItem {
                PlayerPill(symbol: "forward.end.fill", title: "下一集" + (next.episodeLabel.map { " · \($0)" } ?? "")) {
                    chrome.activity()
                    Task { try? await launcher.next() }
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.activeMarker)
        .onHover { chrome.setHovering("pills", $0) }
    }

    private var showsNext: Bool {
        model.phase == .ended || model.activeMarker?.kind == .credits
            || (model.duration > 60 && model.duration - model.position < 40)
    }

    static func skipTitle(_ kind: Marker.Kind) -> String {
        switch kind {
        case .intro: "跳过片头"
        case .credits: "跳过片尾"
        case .recap: "跳过回顾"
        case .preview: "跳过预告"
        }
    }
}

struct PlayerPill: View {
    let symbol: String
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().fill(Color(rgb: 0x14151A, opacity: 0.78)))
            }
            .overlay(Capsule().strokeBorder(.white.opacity(hovering ? 0.36 : 0.14), lineWidth: 0.75))
            .environment(\.colorScheme, .dark)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
    }
}
