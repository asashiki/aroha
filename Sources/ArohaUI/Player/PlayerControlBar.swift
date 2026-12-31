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
            if chrome.showsModules {
                // A click beside the panel closes it and does not pause the film.
                Color.clear.contentShape(Rectangle()).onTapGesture { chrome.showsModules = false }
            }
            if chrome.isPositionPreviewing { SubtitlePositionSample(model: model) }
            if chrome.controlsObscureSubtitles {
                VStack(spacing: 0) {
                    LinearGradient(colors: [Theme.Panel.shade.opacity(0.60), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 110)
                    Spacer()
                    LinearGradient(colors: [.clear, Theme.Panel.shade.opacity(0.60)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 180)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
            VStack(spacing: 0) {
                if chrome.controlsObscureSubtitles {
                    PlayerTopBar(model: model, chrome: chrome)
                        .transition(.opacity)
                }
                Spacer(minLength: 0)
                PlayerPills(model: model)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 12)
                if chrome.controlsVisible, model.phase != .loading || model.duration > 0 {
                    PlayerControlBar(model: model, chrome: chrome)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 20)
                        .opacity(chrome.isPositionPreviewing ? 0 : 1)
                        .allowsHitTesting(!chrome.isPositionPreviewing)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                }
            }
            if chrome.controlsObscureSubtitles, PlayerModules.shared.showsFloatingBar {
                PlayerFloatingModules(model: model, chrome: chrome).transition(.opacity)
            }
            if chrome.showsModules, chrome.controlsObscureSubtitles {
                // Above the control bar, which is 92 high and 20 from the window's edge.
                PlayerModulesPanel(model: model, chrome: chrome)
                    .padding(.trailing, 42)
                    .frame(maxWidth: 940, alignment: .trailing)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 120)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(.opacity)
            }
            PlayerModuleDragPreview()
        }
        .coordinateSpace(.named(PlayerModules.space))
        .overlayPreferenceValue(PlayerTooltipKey.self) { tooltip in
            if let tooltip, chrome.controlsObscureSubtitles {
                GeometryReader { geometry in
                    let button = geometry[tooltip.bounds]
                    PlayerTooltipLabel(tooltip: tooltip)
                        .position(
                            x: min(max(button.midX, 90), geometry.size.width - 90),
                            y: geometry.size.height - 130
                        )
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .animation(Motion.tooltip, value: chrome.isPositionPreviewing)
        .animation(Motion.tooltip, value: chrome.showsModules)
        .animation(Motion.tooltip, value: PlayerModules.shared.showsFloatingBar)
    }
}

// MARK: - Top bar

struct ShellBackButton: View {
    var showsEscape = true
    let action: () -> Void
    @State private var backHover = false

    var body: some View {
            Button(action: action) {
                Image(systemName: "chevron.backward")
                    .font(.system(size: FontSize.subtitle, weight: .medium))
                    .foregroundStyle(Theme.Panel.text.opacity(backHover ? 1 : 0.90))
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial, in: Circle())
                    .background(Theme.Panel.ink.opacity(backHover ? 0.16 : 0.05), in: Circle())
                    .overlay(Circle().strokeBorder(Theme.Panel.ink.opacity(0.12), lineWidth: 0.75))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { backHover = $0 }
            .environment(\.colorScheme, .dark)
            .help(showsEscape ? "返回 (Esc)" : "返回")
            .accessibilityLabel("返回")
    }
}

struct PlayerTopBar: View {
    let model: PlayerModel
    let chrome: PlayerChrome

    var body: some View {
        HStack(spacing: 10) {
            ShellBackButton(showsEscape: !chrome.isFullscreen) { chrome.close() }

            VStack(alignment: .leading, spacing: 1) {
                Text(model.request?.title ?? "")
                    .font(.system(size: FontSize.row, weight: .semibold))
                    .lineLimit(1)
                if let subtitle = model.request?.subtitle {
                    Text(subtitle)
                        .font(.system(size: FontSize.footnote))
                        .foregroundStyle(Theme.Panel.text.opacity(0.72))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(Theme.Panel.text)
            .shadow(color: Theme.Panel.shade.opacity(0.45), radius: 4)
            Spacer(minLength: 0)
        }
        .padding(.leading, chrome.isFullscreen ? 16 : 86)
        .padding(.trailing, 16 + model.titleTrailingReserve)
        .padding(.top, chrome.isFullscreen ? 14 : 4)
        .padding(.bottom, 6)
        .onHover { chrome.setHovering("topBar", $0) }
        .onDisappear { chrome.setHovering("topBar", false) }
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
                        PlayerIconButton(symbol: "backward.end.fill", tooltip: "上一集", size: FontSize.row) {
                            Task { try? await launcher.previous() }
                        }
                    }
                    PlayerPlayButton(model: model)
                    if launcher.hasNext {
                        PlayerIconButton(symbol: "forward.end.fill", tooltip: "下一集", size: FontSize.row) {
                            Task { try? await launcher.next() }
                        }
                    }
                }

                // Trailing: Unified glass popover controls with crisp visual rhythm
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        PlayerPinnedModules(model: model)
                        ForEach(PluginHost.shared.fixedControls) { control in
                            // These open their own popovers, which would cover the panel.
                            control.content(model)
                                .simultaneousGesture(TapGesture().onEnded { chrome.showsModules = false })
                        }
                        PlayerSubtitleButton(model: model, chrome: chrome)
                        PlayerBarDivider()
                        PlayerModulesButton(chrome: chrome)
                        PlayerSpeedButton(model: model, chrome: chrome)
                        PlayerMoreButton(model: model, chrome: chrome)
                        PlayerIconButton(
                            symbol: chrome.isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                            tooltip: chrome.isFullscreen ? "退出全屏" : "全屏",
                            shortcut: "F",
                            size: FontSize.row
                        ) { chrome.toggleFullscreen() }
                    }
                }
            }
            .frame(height: 36)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: 940)
        .frostedPanel(cornerRadius: Radius.large)
        .contentShape(RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PlayerModules.space)) } action: {
            PlayerModules.shared.barFrame = $0
        }
        .onHover { chrome.setHovering("controlBar", $0) }
        .onDisappear { chrome.setHovering("controlBar", false) }
    }
}

// MARK: - Instant floating hover tooltip

/// Resolve the anchor above the whole toolbar, outside button bounds/material and sibling rows.
private struct PlayerTooltip {
    let title: String
    let shortcut: String?
    let bounds: Anchor<CGRect>
}

private struct PlayerTooltipKey: PreferenceKey {
    static var defaultValue: PlayerTooltip? { nil }
    static func reduce(value: inout PlayerTooltip?, nextValue: () -> PlayerTooltip?) {
        if let tooltip = nextValue() { value = tooltip }
    }
}

private struct PlayerTooltipLabel: View {
    let tooltip: PlayerTooltip

    var body: some View {
        HStack(spacing: 6) {
            Text(tooltip.title)
            if let shortcut = tooltip.shortcut {
                Text(shortcut).monospacedDigit().foregroundStyle(Theme.Panel.ink.opacity(0.72))
            }
        }
        .font(.system(size: FontSize.body, weight: .medium))
        .foregroundStyle(Theme.Panel.ink)
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Theme.Panel.shade.opacity(0.75), in: Capsule())
        .background(.ultraThinMaterial, in: Capsule())
    }
}

private struct PlayerHoverTooltip: ViewModifier {
    let title: String
    let shortcut: String?
    let hovering: Bool
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .accessibilityLabel(title)
            .accessibilityHint(shortcut ?? "")
            .anchorPreference(key: PlayerTooltipKey.self, value: .bounds) { anchor in
                shown && hovering ? PlayerTooltip(title: title, shortcut: shortcut, bounds: anchor) : nil
            }
            .task(id: hovering) {
                shown = false
                guard hovering else { return }
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                shown = true
            }
    }
}

extension View {
    func playerHoverTooltip(_ title: String, shortcut: String? = nil, hovering: Bool) -> some View {
        modifier(PlayerHoverTooltip(title: title, shortcut: shortcut, hovering: hovering))
    }
}

/// Uniform 28×28 round icon button with restrained theme-accent active state and instant hover tooltip.
struct PlayerIconButton: View {
    var symbol = ""
    var glyph: Glyph.Kind?
    /// Shown instead of the icon, in a wider button.
    var text: String?
    var tooltip: String = ""
    var shortcut: String? = nil
    var size: CGFloat = FontSize.heading
    var active = false
    /// What the button is for is off.
    var dimmed = false
    var suppressTooltip = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Group {
                if let text {
                    Text(text).font(.system(size: FontSize.body, weight: .semibold).monospacedDigit()).fixedSize()
                } else if let glyph {
                    Glyph(glyph)
                } else {
                    Image(systemName: symbol).font(.system(size: size, weight: .medium))
                }
            }
                .foregroundStyle(active ? Theme.accent : Theme.Panel.text.opacity(dimmed && !hovering ? 0.60 : 0.90))
                .frame(width: text == nil ? 28 : 42, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                        .fill(active ? Theme.accentSoft : Theme.Panel.ink.opacity(hovering ? 0.12 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .playerHoverTooltip(tooltip, shortcut: shortcut, hovering: hovering && !suppressTooltip && !tooltip.isEmpty)
    }
}

/// Center solid crisp-white 36×36 play/pause circle with dark cinema-ink glyph.
struct PlayerPlayButton: View {
    let model: PlayerModel
    @State private var hovering = false

    private var showsPlay: Bool { model.showsPlay }

    var body: some View {
        Button { model.togglePause() } label: {
            Image(systemName: showsPlay ? "play.fill" : "pause.fill")
                .font(.system(size: FontSize.subtitle, weight: .bold))
                .foregroundStyle(Theme.Panel.onText)
                .offset(x: showsPlay ? 1 : 0)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 36, height: 36)
                .background(Circle().fill(Theme.Panel.text.opacity(hovering ? 1.0 : 0.95)))
                .shadow(color: Theme.Panel.shade.opacity(0.28), radius: 6, y: 2)
                .scaleEffect(hovering ? 1.04 : 1.0)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .playerHoverTooltip(model.showsPlay ? "播放" : "暂停", shortcut: "Space", hovering: hovering)
    }
}

struct PlayerVolumeControl: View {
    let model: PlayerModel
    let chrome: PlayerChrome

    var body: some View {
        HStack(spacing: 6) {
            PlayerIconButton(
                symbol: volumeSymbol,
                tooltip: model.isMuted ? "取消静音" : "静音",
                shortcut: "M",
                size: FontSize.heading
            ) {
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
            .help("音量 \(Int(model.isMuted ? 0 : model.volume))% (↑ / ↓)")

            Text("\(Int(model.isMuted ? 0 : model.volume))%")
                .font(.system(size: FontSize.caption, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.Panel.ink.opacity(0.62))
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
                .foregroundStyle(Theme.Panel.choiceText)
                .frame(width: 48, alignment: .trailing)
            PlayerScrubber(model: model, chrome: chrome)
                .frame(height: 22)
            Text(model.duration > 0 ? PlayerFormat.time(model.duration) : "--:--")
                .foregroundStyle(Theme.Panel.text.opacity(0.64))
                .frame(width: 48, alignment: .leading)
        }
        .font(.system(size: FontSize.footnote, weight: .medium).monospacedDigit())
    }
}

// MARK: - One playback action at a time

struct PlayerPills: View {
    let model: PlayerModel
    @AppStorage(SettingKey.autoSkipIntro.rawValue) private var skipIntro = false
    @AppStorage(SettingKey.autoSkipCredits.rawValue) private var skipCredits = false
    @AppStorage(SettingKey.autoPlayNext.rawValue) private var autoNext = true
    @State private var hovering = false
    @State private var cancelHover = false

    var body: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            if let action = model.episodeAction {
                Button {
                    guard model.episodeAction == action else { return }
                    model.cancelEpisodeAction()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: FontSize.caption, weight: .medium))
                        .frame(width: 32, height: 32)
                        .background(cancelHover ? Theme.Panel.ink.opacity(0.10) : Theme.Panel.shade.opacity(0.20), in: Circle())
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(rim, lineWidth: 0.65))
                        .contentShape(Circle())
                }
                .onHover { cancelHover = $0 }
                .animation(Motion.tooltip, value: cancelHover)
                .accessibilityLabel("取消本次" + label(action))
                .help("取消本次" + label(action))
                Button {
                    guard model.episodeAction == action else { return }
                    model.performEpisodeAction()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: symbol(action)).font(.system(size: FontSize.caption, weight: .medium))
                        Text(label(action)).font(.system(size: FontSize.text, weight: .semibold))
                    }
                    .shadow(color: Theme.Panel.shade.opacity(0.24), radius: 1, y: 0.5)
                    .padding(.horizontal, 17)
                    .frame(height: 36)
                    .background {
                        // Only the glass fills. Text and symbol never move during the countdown.
                        Rectangle()
                            .fill(.linearGradient(colors: [Theme.Panel.ink.opacity(0.30), Theme.Panel.ink.opacity(0.21)],
                                                  startPoint: .top, endPoint: .bottom))
                            .scaleEffect(x: model.episodeActionProgress, anchor: .leading)
                            .animation(Motion.countdown, value: model.episodeActionProgress)
                            .background(Theme.Panel.shade.opacity(hovering ? 0.08 : 0.24))
                            .clipShape(Capsule())
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(rim, lineWidth: 0.65))
                            .allowsHitTesting(false)
                    }
                    .contentShape(Capsule())
                }
                .animation(Motion.tooltip, value: hovering)
                .onHover { hovering = $0 }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.Panel.ink)
        .environment(\.colorScheme, .dark)
        .shadow(color: Theme.Panel.shade.opacity(0.24), radius: 7, y: 2)
        .animation(Motion.popUp, value: model.episodeAction)
        .onChange(of: [skipIntro, skipCredits, autoNext]) { model.refreshEpisodeActions() }
    }

    private var rim: LinearGradient {
        LinearGradient(colors: [Theme.Panel.ink.opacity(0.29), Theme.Panel.ink.opacity(0.09)], startPoint: .top, endPoint: .bottom)
    }

    private func symbol(_ action: EpisodeAction) -> String {
        switch action {
        case .skip: "forward.fill"
        case .next: "forward.end.fill"
        }
    }

    private func label(_ action: EpisodeAction) -> String {
        switch action {
        case .skip(let marker): marker.kind == .credits ? "跳过片尾" : "跳过片头"
        case .next(let episode): "下一集" + (episode.map { " · " + $0 } ?? "")
        }
    }
}
