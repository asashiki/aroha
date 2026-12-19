import SwiftUI
import AppKit
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// Top bar (back, title), the floating obsidian glass control bar, and the skip / next-episode pills.
struct PlayerChromeLayer: View {
    let model: PlayerModel
    let chrome: PlayerChrome

    var body: some View {
        ZStack {
            if chrome.controlsVisible {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(0.62), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 110)
                    Spacer()
                    LinearGradient(colors: [.clear, .black.opacity(0.60)], startPoint: .top, endPoint: .bottom)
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

/// Cleanly separated from macOS traffic lights so `< 返回` is unobstructed and responsive at all times.
struct PlayerTopBar: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    @State private var backHover = false

    var body: some View {
        HStack(spacing: 12) {
            Button { chrome.close() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("返回")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(Color(rgb: 0xF5F3EE))
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background {
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay(Capsule().fill(Color(rgb: 0x0F101C, opacity: backHover ? 0.84 : 0.68)))
                }
                .overlay(Capsule().strokeBorder(.white.opacity(backHover ? 0.24 : 0.12), lineWidth: 1))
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
                        .foregroundStyle(Color(rgb: 0xF5F3EE, opacity: 0.72))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(Color(rgb: 0xF5F3EE))
            .shadow(color: .black.opacity(0.45), radius: 4)
            Spacer(minLength: 0)
        }
        .padding(.leading, chrome.isFullscreen ? 18 : 82)
        .padding(.trailing, 18)
        .padding(.top, chrome.isFullscreen ? 14 : 10)
        .padding(.bottom, 6)
        .onHover { chrome.setHovering("topBar", $0) }
    }
}

// MARK: - Control bar

/// Two strictly separated rows inside a unified translucent obsidian glass capsule:
/// - Row 1 (TOP, 22pt): Full-width timeline scrubber with monospaced elapsed & duration labels.
/// - Row 2 (BOTTOM, 36pt): Mathematically aligned 3-zone transport row (leading volume, true-center transport,
///   trailing unified glass popover tools).
struct PlayerControlBar: View {
    let model: PlayerModel
    let chrome: PlayerChrome

    var body: some View {
        let launcher = PlaybackLauncher.shared
        VStack(spacing: 10) {
            // Row 1 (TOP): Full-width scrubber
            PlayerTimelineRow(model: model, chrome: chrome)
                .frame(height: 22)

            // Row 2 (BOTTOM): 3-zone transport row
            ZStack {
                // Leading: Volume
                HStack(spacing: 0) {
                    PlayerVolumeControl(model: model, chrome: chrome)
                    Spacer(minLength: 0)
                }

                // True Center: Transport cluster
                HStack(spacing: 12) {
                    if launcher.hasPrevious {
                        PlayerIconButton(symbol: "backward.end.fill", help: "上一集", size: 13.5) {
                            Task { try? await launcher.previous() }
                        }
                    }
                    PlayerIconButton(
                        symbol: "gobackward.\(Self.seekSymbol(model.seekShortSeconds))",
                        help: "快退 \(Int(model.seekShortSeconds)) 秒 (←)",
                        size: 15
                    ) {
                        chrome.seek(-model.seekShortSeconds)
                    }
                    PlayerPlayButton(model: model)
                    PlayerIconButton(
                        symbol: "goforward.\(Self.seekSymbol(model.seekShortSeconds))",
                        help: "快进 \(Int(model.seekShortSeconds)) 秒 (→)",
                        size: 15
                    ) {
                        chrome.seek(model.seekShortSeconds)
                    }
                    if launcher.hasNext {
                        PlayerIconButton(symbol: "forward.end.fill", help: "下一集", size: 13.5) {
                            Task { try? await launcher.next() }
                        }
                    }
                }

                // Trailing: Unified glass popover controls with crisp visual rhythm
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    let pluginControls = PluginHost.shared.visibleControls
                    HStack(spacing: 6) {
                        Rectangle()
                            .fill(.white.opacity(0.14))
                            .frame(width: 1, height: 16)
                            .padding(.trailing, 4)

                        if !pluginControls.isEmpty {
                            HStack(spacing: 6) {
                                ForEach(pluginControls) { control in
                                    control.content(model)
                                }
                            }
                            Rectangle()
                                .fill(.white.opacity(0.12))
                                .frame(width: 1, height: 14)
                                .padding(.horizontal, 2)
                        }

                        PlayerSubtitleButton(model: model, chrome: chrome)
                        PlayerAudioButton(model: model, chrome: chrome)
                        PlayerSpeedButton(model: model, chrome: chrome)
                        PlayerIconButton(symbol: "camera", help: "截图 (⌘⇧S)", size: 14) {
                            chrome.takeScreenshot()
                        }
                        PlayerMoreButton(model: model, chrome: chrome)
                        PlayerIconButton(
                            symbol: chrome.isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                            help: chrome.isFullscreen ? "退出全屏 (F)" : "全屏 (F)",
                            size: 13.5
                        ) { chrome.toggleFullscreen() }
                    }
                }
            }
            .frame(height: 36)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: 960)
        .frostedPanel(cornerRadius: 20)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onHover { chrome.setHovering("controlBar", $0) }
    }

    /// SF Symbols has gobackward.5/10/15/30/45/60/75/90.
    static func seekSymbol(_ seconds: Double) -> String {
        let options = [5, 10, 15, 30, 45, 60, 75, 90]
        let s = Int(seconds)
        return String(options.min { abs($0 - s) < abs($1 - s) } ?? 10)
    }
}

/// Uniform 28×28 round icon button with restrained warm-gold active state.
struct PlayerIconButton: View {
    let symbol: String
    var help: String = ""
    var size: CGFloat = 14
    var active = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(active ? Theme.accent : Color(rgb: 0xF5F3EE, opacity: 0.90))
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(active ? Theme.accentSoft : .white.opacity(hovering ? 0.12 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Center solid warm-ivory 36×36 play/pause circle with dark cinema-ink glyph.
struct PlayerPlayButton: View {
    let model: PlayerModel
    @State private var hovering = false

    private var showsPlay: Bool { model.isPaused || model.phase == .ended }

    var body: some View {
        Button { model.togglePause() } label: {
            Image(systemName: showsPlay ? "play.fill" : "pause.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Color(rgb: 0x121018))
                .offset(x: showsPlay ? 1 : 0)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color(rgb: 0xF5F3EE, opacity: hovering ? 1.0 : 0.95)))
                .shadow(color: .black.opacity(0.28), radius: 6, y: 2)
                .scaleEffect(hovering ? 1.04 : 1.0)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(model.isPaused ? "播放 (空格)" : "暂停 (空格)")
    }
}

struct PlayerVolumeControl: View {
    let model: PlayerModel
    let chrome: PlayerChrome

    var body: some View {
        HStack(spacing: 6) {
            PlayerIconButton(symbol: volumeSymbol, help: model.isMuted ? "取消静音 (M)" : "静音 (M)", size: 14) {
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
            .frame(width: 82)
            .help("音量 \(Int(model.isMuted ? 0 : model.volume))%（↑/↓）")

            Text("\(Int(model.isMuted ? 0 : model.volume))%")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.62))
                .frame(width: 34, alignment: .leading)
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
        HStack(spacing: 12) {
            Text(PlayerFormat.time(model.position))
                .foregroundStyle(Color(rgb: 0xF5F3EE, opacity: 0.80))
                .frame(width: 48, alignment: .trailing)
            PlayerScrubber(model: model, chrome: chrome)
                .frame(height: 22)
            Text(model.duration > 0 ? PlayerFormat.time(model.duration) : "--:--")
                .foregroundStyle(Color(rgb: 0xF5F3EE, opacity: 0.64))
                .frame(width: 48, alignment: .leading)
        }
        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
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
            .foregroundStyle(Color(rgb: 0xF5F3EE))
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().fill(Color(rgb: 0x0F101C, opacity: 0.72)))
            }
            .overlay(Capsule().strokeBorder(hovering ? Theme.accentBorder : .white.opacity(0.14), lineWidth: 1))
            .environment(\.colorScheme, .dark)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
    }
}
