import SwiftUI
import AppKit
import AVKit
import UniformTypeIdentifiers
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

// MARK: - Unified translucent glass popover primitives

private struct PopoverOptionRow: View {
    let title: String
    var symbol: String? = nil
    var badge: String? = nil
    var trailingChevron: Bool = false
    var selected: Bool = false
    var showCheckSlot: Bool = true
    var disabled: Bool = false
    var selectionNamespace: Namespace.ID? = nil
    var selectionID: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if showCheckSlot {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 14)
                        .opacity(selected ? 1 : 0)
                } else if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(disabled ? .white.opacity(0.32) : (selected ? Theme.accent : Color(rgb: 0xF5F5F7, opacity: 0.80)))
                        .frame(width: 16)
                }
                Text(title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(disabled ? .white.opacity(0.35) : (selected ? Theme.accent : Color(rgb: 0xF5F5F7, opacity: 0.90)))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                if let badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.62))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.white.opacity(0.09), in: Capsule())
                }
                if trailingChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.45))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background {
                if selected {
                    if let ns = selectionNamespace, let id = selectionID {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Theme.accentSoft)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Theme.accentBorder, lineWidth: 0.75)
                            )
                            .matchedGeometryEffect(id: id, in: ns)
                    } else {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Theme.accentSoft)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Theme.accentBorder, lineWidth: 0.75)
                            )
                    }
                } else if hovering && !disabled {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.white.opacity(0.08))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering = $0 }
    }
}

private struct PopoverSectionHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.50))
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .padding(.bottom, 2)
    }
}

private struct PopoverDivider: View {
    var body: some View {
        Rectangle()
            .fill(.white.opacity(0.08))
            .frame(height: 1)
    }
}

/// Built-in native AirPlay / audio output route picker embedded cleanly inside glass popovers.
private struct BuiltinAirPlayPicker: NSViewRepresentable {
    let accent: ThemeAccent

    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.isRoutePickerButtonBordered = false
        applyColors(view)
        return view
    }

    func updateNSView(_ nsView: AVRoutePickerView, context: Context) {
        applyColors(nsView)
    }

    private func applyColors(_ view: AVRoutePickerView) {
        view.setRoutePickerButtonColor(NSColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 0.86), for: .normal)
        let activeColor: NSColor = switch accent {
        case .monochrome: NSColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1.0)
        case .azure: NSColor(red: 0.29, green: 0.61, blue: 1.0, alpha: 1.0)
        case .amber: NSColor(red: 0.96, green: 0.73, blue: 0.26, alpha: 1.0)
        }
        view.setRoutePickerButtonColor(activeColor, for: .active)
    }
}

private struct PopoverAirPlayRow: View {
    let title: String

    var body: some View {
        let accent = ThemeState.shared.accent
        HStack(spacing: 8) {
            Image(systemName: "airplayaudio")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.80))
                .frame(width: 16)
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.90))
                .lineLimit(1)
            Spacer(minLength: 4)
            BuiltinAirPlayPicker(accent: accent)
                .frame(width: 24, height: 24)
                .help("选择隔空播放 / 音频输出设备")
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
    }
}

extension View {
    /// Popovers keep their anchors for editing. The player closes all of them on the
    /// same idle deadline as its controls, without dismissing separate settings windows.
    func playerPopover<Panel: View>(
        _ id: String, chrome: PlayerChrome, isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Panel
    ) -> some View {
        popover(isPresented: isPresented, arrowEdge: .top, content: content)
            .onChange(of: isPresented.wrappedValue) { _, open in chrome.setPopover(id, open) }
            .onReceive(NotificationCenter.default.publisher(for: PlayerChrome.dismissIdlePopovers)) { _ in
                if isPresented.wrappedValue { isPresented.wrappedValue = false }
            }
            .onDisappear { chrome.setPopover(id, false) }
    }
}

// MARK: - Audio popover

struct PlayerAudioButton: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    @State private var open = false

    var body: some View {
        PlayerIconButton(symbol: "waveform", tooltip: "音轨", shortcut: "A", size: 14, active: open, suppressTooltip: open) {
            open.toggle()
        }
        .playerPopover("audio", chrome: chrome, isPresented: $open) {
            PlayerAudioPopover(model: model, dismiss: { open = false })
                .frostedPanel(cornerRadius: 16)
        }
    }
}

private struct PlayerAudioPopover: View {
    let model: PlayerModel
    let dismiss: () -> Void
    @Namespace private var audioNS

    var body: some View {
        let _ = ThemeState.shared.accent
        let tracks = model.tracks.filter { $0.kind == .audio }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("音轨")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(rgb: 0xF5F5F7))
                Spacer()
                if !tracks.isEmpty {
                    Text("\(tracks.count) 条")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.50))
                }
            }
            .padding(.horizontal, 4)

            PopoverDivider()

            if tracks.isEmpty {
                Text("无音轨")
                    .font(.system(size: 12))
                    .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.50))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 14)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(tracks) { track in
                            PopoverOptionRow(
                                title: track.displayTitle,
                                badge: track.isExternal ? "外挂" : nil,
                                selected: track.isSelected,
                                selectionNamespace: audioNS,
                                selectionID: "audioSelected"
                            ) {
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                    model.selectTrack(.audio, id: track.id)
                                }
                                dismiss()
                            }
                        }
                    }
                    .animation(.spring(response: 0.26, dampingFraction: 0.84), value: model.selectedAudio?.id)
                }
                .frame(maxHeight: 240)
            }

            PopoverDivider()
            PopoverAirPlayRow(title: "隔空播放 / 音频输出")
        }
        .padding(12)
        .frame(width: 280)
    }
}

// MARK: - Subtitle popover (Primary + Secondary + Load External + Inline Style)

struct PlayerSubtitleButton: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    @State private var open = false

    private var hasActiveSubtitle: Bool {
        model.selectedSubtitle != nil || model.secondarySubtitle != nil
    }

    var body: some View {
        PlayerIconButton(
            symbol: hasActiveSubtitle ? "captions.bubble.fill" : "captions.bubble",
            tooltip: "字幕",
            shortcut: "⇧S",
            size: 14,
            active: open,
            suppressTooltip: open
        ) {
            open.toggle()
        }
        .playerPopover("subtitle", chrome: chrome, isPresented: $open) {
            PlayerSubtitlePopover(model: model, chrome: chrome, closePopover: { open = false })
                .frostedPanel(cornerRadius: 16)
                .onDisappear { chrome.isPositionPreviewing = false }
        }
    }
}

private struct PlayerSubtitlePopover: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    let closePopover: () -> Void
    @State private var tab = 0 // 0 = 轨道, 1 = 样式
    @Namespace private var tabNS
    @Namespace private var primarySubNS
    @Namespace private var secondarySubNS

    var body: some View {
        let _ = ThemeState.shared.accent
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    tabPill("轨道", index: 0)
                    tabPill("样式", index: 1)
                }
                .padding(2)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .animation(.spring(response: 0.24, dampingFraction: 0.85), value: tab)
                Spacer()
                if tab == 1 {
                    Button("重置") {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                            model.setSubtitleStyle(SubtitleStyle())
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.accent)
                } else {
                    Button("跟随默认") { model.resetSubtitleSelection() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.accent)
                        .help("清除本片的双字幕选择，恢复默认字幕语言")
                }
            }
            .opacity(chrome.isPositionPreviewing ? 0 : 1)

            PopoverDivider()

            if tab == 0 {
                tracksTab
            } else {
                PlayerSubtitleStyleContent(model: model, chrome: chrome)
            }
        }
        .padding(14)
        .frame(width: 304)
    }

    private func tabPill(_ title: String, index: Int) -> some View {
        Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) { tab = index }
        } label: {
            Text(title)
                .font(.system(size: 12, weight: tab == index ? .semibold : .medium))
                .foregroundStyle(tab == index ? Color(rgb: 0xF5F5F7) : Color(rgb: 0xF5F5F7, opacity: 0.60))
                .padding(.horizontal, 12)
                .frame(height: 24)
                .background {
                    if tab == index {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(.white.opacity(0.14))
                            .matchedGeometryEffect(id: "subTabActive", in: tabNS)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var tracksTab: some View {
        let subs = model.tracks.filter { $0.kind == .subtitle }
        return VStack(alignment: .leading, spacing: 6) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    PopoverSectionHeader(title: "主字幕 · 下方")
                    VStack(alignment: .leading, spacing: 2) {
                        PopoverOptionRow(
                            title: "关闭",
                            selected: model.selectedSubtitle == nil,
                            selectionNamespace: primarySubNS,
                            selectionID: "primarySubSelected"
                        ) {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                model.selectTrack(.subtitle, id: nil)
                            }
                        }
                        ForEach(subs) { track in
                            PopoverOptionRow(
                                title: track.displayTitle,
                                badge: track.isExternal ? "外挂" : nil,
                                selected: track.isSelected,
                                selectionNamespace: primarySubNS,
                                selectionID: "primarySubSelected"
                            ) {
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                    model.selectTrack(.subtitle, id: track.id)
                                }
                            }
                        }
                    }
                    .animation(.spring(response: 0.26, dampingFraction: 0.84), value: model.selectedSubtitle?.id)

                    if !subs.isEmpty {
                        PopoverDivider().padding(.vertical, 4)
                        PopoverSectionHeader(title: "第二字幕 · 上方")
                        VStack(alignment: .leading, spacing: 2) {
                            PopoverOptionRow(
                                title: "关闭",
                                selected: model.secondarySubtitleId == nil,
                                selectionNamespace: secondarySubNS,
                                selectionID: "secondarySubSelected"
                            ) {
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                    model.selectSecondarySubtitle(nil)
                                }
                            }
                            ForEach(subs) { track in
                                let isPrimary = track.isSelected
                                PopoverOptionRow(
                                    title: track.displayTitle,
                                    badge: isPrimary ? "主" : (track.isExternal ? "外挂" : nil),
                                    selected: model.secondarySubtitleId == track.id,
                                    disabled: isPrimary,
                                    selectionNamespace: secondarySubNS,
                                    selectionID: "secondarySubSelected"
                                ) {
                                    withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                        model.selectSecondarySubtitle(track.id)
                                    }
                                }
                            }
                        }
                        .animation(.spring(response: 0.26, dampingFraction: 0.84), value: model.secondarySubtitleId)
                    }
                }
            }
            .frame(maxHeight: 280)

            PopoverDivider()

            Button {
                closePopover()
                openSubtitlePanel()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 12.5, weight: .medium))
                    Text("加载外挂字幕…")
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer()
                }
                .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.90))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    @MainActor
    private func openSubtitlePanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        let extensions = ["srt", "ass", "ssa", "vtt", "sub", "sup", "lrc", "smi"]
        let types = extensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowedContentTypes = types.isEmpty ? [.data] : types
        panel.message = "选择外挂字幕文件"
        panel.prompt = "加载"
        panel.begin { response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url else { return }
                model.loadExternalSubtitle(url)
            }
        }
    }
}

// MARK: - Speed popover (Fixed-width 46×28 slot — ZERO layout shift)

struct PlayerSpeedButton: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    @State private var open = false
    @State private var hovering = false

    private var isCustom: Bool { abs(model.speed - 1) > 0.01 }

    var body: some View {
        let _ = ThemeState.shared.accent
        Button { open.toggle() } label: {
            Text(PlayerFormat.speed(model.speed))
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle((open || isCustom) ? Theme.accent : Color(rgb: 0xF5F5F7, opacity: 0.90))
                .lineLimit(1)
                .frame(width: 46, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(open ? Theme.accentSoft : .white.opacity(hovering ? 0.12 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .playerHoverTooltip("倍速", shortcut: "[ / ]", hovering: hovering && !open)
        .playerPopover("speed", chrome: chrome, isPresented: $open) {
            PlayerSpeedPopover(model: model, dismiss: { open = false })
                .frostedPanel(cornerRadius: 16)
        }
    }
}

private struct PlayerSpeedPopover: View {
    let model: PlayerModel
    let dismiss: () -> Void
    @Namespace private var speedNS

    var body: some View {
        let _ = ThemeState.shared.accent
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("播放速度")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(rgb: 0xF5F5F7))
                Spacer()
                Text(PlayerFormat.speed(model.speed))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.accent)
                if abs(model.speed - 1) > 0.01 {
                    Button("重置") {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) { model.setSpeed(1) }
                        dismiss()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.65))
                    .padding(.leading, 4)
                }
            }

            HStack(spacing: 3) {
                ForEach(PlayerChrome.speeds, id: \.self) { speed in
                    let selected = abs(model.speed - speed) < 0.01
                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) { model.setSpeed(speed) }
                        dismiss()
                    } label: {
                        Text(PlayerFormat.speed(speed))
                            .font(.system(size: 11.5, weight: selected ? .semibold : .medium).monospacedDigit())
                            .foregroundStyle(selected ? Theme.accent : Color(rgb: 0xF5F5F7, opacity: 0.82))
                            .frame(maxWidth: .infinity)
                            .frame(height: 26)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .fill(Theme.accentSoft)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                                .strokeBorder(Theme.accentBorder, lineWidth: 1)
                                        )
                                        .matchedGeometryEffect(id: "speedActive", in: speedNS)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
            .animation(.spring(response: 0.24, dampingFraction: 0.85), value: model.speed)

            ArohaSlider(
                value: Binding(
                    get: { min(max(model.speed, 0.25), 3.0) },
                    set: { model.setSpeed($0) }
                ),
                in: 0.25...3.0,
                step: 0.05
            )
        }
        .padding(14)
        .frame(width: 316)
    }
}

// MARK: - "…" More unified translucent glass popover (drill-down navigation, ZERO accordion clipping!)

struct PlayerMoreButton: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    @State private var open = false

    var body: some View {
        PlayerIconButton(symbol: "ellipsis.circle", tooltip: "更多", size: 14, active: open, suppressTooltip: open) {
            open.toggle()
        }
        .playerPopover("more", chrome: chrome, isPresented: $open) {
            PlayerMorePopover(model: model, chrome: chrome, dismiss: { open = false })
                .frostedPanel(cornerRadius: 16)
        }
    }
}

private struct MoreSubmenuPage {
    let title: String
    let items: [PluginMenuItem]
}

private struct PlayerMorePopover: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    let dismiss: () -> Void

    @State private var showChapters = false
    @AppStorage(SettingKey.autoSkipIntro.rawValue) private var skipIntro = false
    @AppStorage(SettingKey.autoSkipCredits.rawValue) private var skipCredits = false
    @AppStorage(SettingKey.autoPlayNext.rawValue) private var autoNext = true
    @State private var submenuStack: [MoreSubmenuPage] = []
    @State private var refreshTick = 0
    @Namespace private var zoomNS

    var body: some View {
        let _ = refreshTick
        VStack(alignment: .leading, spacing: 10) {
            if showChapters {
                chaptersPage
            } else if let subpage = submenuStack.last {
                submenuView(subpage)
            } else {
                rootPage
            }
        }
        .padding(12)
        .frame(width: 280)
        .animation(.snappy(duration: 0.18), value: showChapters)
        .animation(.snappy(duration: 0.18), value: submenuStack.count)
    }

    private var rootPage: some View {
        let overflowItems = PluginHost.shared.overflowMoreMenuItems(player: model)
        return VStack(alignment: .leading, spacing: 10) {
            // Video zoom / aspect segmented pills
            VStack(alignment: .leading, spacing: 6) {
                Text("画面比例")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.58))
                    .padding(.horizontal, 4)
                HStack(spacing: 3) {
                    ForEach(VideoZoomMode.allCases) { mode in
                        let selected = model.videoZoomMode == mode
                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                                model.setVideoZoomMode(mode)
                            }
                        } label: {
                            Text(shortZoomLabel(mode))
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? Theme.accent : Color(rgb: 0xF5F5F7, opacity: 0.82))
                                .frame(maxWidth: .infinity)
                                .frame(height: 26)
                                .background {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                            .fill(Theme.accentSoft)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                                    .strokeBorder(Theme.accentBorder, lineWidth: 1)
                                            )
                                            .matchedGeometryEffect(id: "zoomActive", in: zoomNS)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                .animation(.spring(response: 0.24, dampingFraction: 0.85), value: model.videoZoomMode)
            }

            PopoverDivider()

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    playbackToggle("自动跳过片头", "forward.fill", $skipIntro)
                    playbackToggle("自动跳过片尾", "forward.end.fill", $skipCredits)
                    playbackToggle("自动播放下一集", "play.square.stack", $autoNext)
                    PopoverDivider().padding(.vertical, 4)
                    if !model.chapters.isEmpty {
                        PopoverOptionRow(
                            title: "章节",
                            symbol: "list.bullet",
                            badge: "\(model.chapters.count)",
                            trailingChevron: true,
                            showCheckSlot: false
                        ) {
                            showChapters = true
                        }
                    }

                    if model.canPictureInPicture {
                        PopoverOptionRow(
                            title: model.isPictureInPicture ? "退出画中画" : "画中画",
                            symbol: model.isPictureInPicture ? "pip.exit" : "pip.enter",
                            selected: model.isPictureInPicture,
                            showCheckSlot: false
                        ) {
                            model.togglePictureInPicture()
                            dismiss()
                        }
                    }

                    PopoverAirPlayRow(title: "投屏 / 隔空播放")

                    HStack(spacing: 8) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.80))
                            .frame(width: 16)
                        Text("播放信息")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.90))
                        Text("I")
                            .font(.system(size: 10, weight: .medium).monospaced())
                            .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.45))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        Spacer()
                        Toggle("", isOn: Binding(get: { chrome.showStats }, set: {
                            chrome.showStats = $0
                            dismiss()
                        }))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .tint(Theme.accent)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)

                    PopoverOptionRow(title: "打开截图文件夹", symbol: "folder", showCheckSlot: false) {
                        let folder = PlayerModel.screenshotFolder
                        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(folder)
                        dismiss()
                    }

                    if !overflowItems.isEmpty {
                        PopoverDivider().padding(.vertical, 4)
                        flatPluginRows(overflowItems)
                    }
                }
            }
            .frame(maxHeight: 340)
        }
    }

    private func playbackToggle(_ title: String, _ symbol: String, _ binding: Binding<Bool>) -> some View {
        Toggle(isOn: binding) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 16)
                Text(title)
                Spacer()
            }
            .font(.system(size: 12.5))
            .foregroundStyle(.white.opacity(0.9))
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .tint(Theme.accent)
        .padding(.horizontal, 10)
        .frame(height: 32)
    }

    private var chaptersPage: some View {
        VStack(alignment: .leading, spacing: 8) {
            subpageHeader("章节", trailing: "\(model.chapters.count)") {
                showChapters = false
            }
            PopoverDivider()
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(model.chapters.enumerated()), id: \.offset) { index, chapter in
                        let isCurrent = currentChapterIndex == index
                        PopoverOptionRow(
                            title: chapter.title.flatMap { $0.isEmpty ? nil : $0 } ?? "第 \(index + 1) 章",
                            badge: PlayerFormat.time(chapter.start),
                            selected: isCurrent
                        ) {
                            model.seek(to: chapter.start)
                            dismiss()
                        }
                    }
                }
            }
            .frame(maxHeight: 320)
        }
    }

    private func submenuView(_ page: MoreSubmenuPage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            subpageHeader(page.title) {
                if !submenuStack.isEmpty { submenuStack.removeLast() }
            }
            PopoverDivider()
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    flatPluginRows(page.items)
                }
            }
            .frame(maxHeight: 320)
        }
    }

    private func subpageHeader(_ title: String, trailing: String? = nil, onBack: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Button(action: onBack) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 11, weight: .semibold))
                    Text("返回")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(Theme.accent)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 4)
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color(rgb: 0xF5F5F7))
                .lineLimit(1)
            Spacer(minLength: 4)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.48))
            } else {
                Color.clear.frame(width: 36, height: 1)
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 24)
    }

    @ViewBuilder
    private func flatPluginRows(_ items: [PluginMenuItem]) -> some View {
        ForEach(items) { item in
            switch item.kind {
            case .divider:
                PopoverDivider().padding(.vertical, 4)
            case .action(let run):
                PopoverOptionRow(
                    title: item.title,
                    symbol: item.symbol,
                    showCheckSlot: false,
                    disabled: item.disabled
                ) {
                    run()
                    dismiss()
                }
            case .toggle(let isOn, let set):
                HStack(spacing: 8) {
                    if let symbol = item.symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.80))
                            .frame(width: 16)
                    }
                    Text(item.title)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.90))
                        .lineLimit(1)
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { isOn() },
                        set: { newValue in
                            set(newValue)
                            refreshTick += 1
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(Theme.accent)
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
            case .picker(let options, let selected, let select):
                let current = selected()
                VStack(alignment: .leading, spacing: 2) {
                    PopoverSectionHeader(title: item.title)
                    ForEach(Array(options.enumerated()), id: \.offset) { _, opt in
                        PopoverOptionRow(title: opt.1, selected: current == opt.0) {
                            select(opt.0)
                            refreshTick += 1
                        }
                    }
                }
            case .submenu(let children):
                PopoverOptionRow(
                    title: item.title,
                    symbol: item.symbol,
                    trailingChevron: true,
                    showCheckSlot: false
                ) {
                    submenuStack.append(MoreSubmenuPage(title: item.title, items: children))
                }
            }
        }
    }

    private var currentChapterIndex: Int? {
        model.chapters.lastIndex { $0.start <= model.position + 0.5 }
    }

    private func shortZoomLabel(_ mode: VideoZoomMode) -> String {
        switch mode {
        case .fit: "适应"
        case .fill: "铺满"
        case .aspect16x9: "16:9"
        case .aspect4x3: "4:3"
        }
    }
}

// MARK: - Right-click context menu on the video surface

struct PlayerContextMenu: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    @AppStorage(SettingKey.screenshotShortcut.rawValue) private var screenshotKey = ScreenshotShortcut.defaultKey

    var body: some View {
        Button(model.showsPlay ? "播放" : "暂停") { model.togglePause() }
        if let key = ScreenshotShortcut.effective(screenshotKey) {
            Button("截图") { chrome.takeScreenshot() }
                .keyboardShortcut(KeyEquivalent(Character(key.lowercased())), modifiers: [])
        } else {
            Button("截图") { chrome.takeScreenshot() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
        }
        Divider()
        Menu("音轨") {
            let audio = model.tracks.filter { $0.kind == .audio }
            if audio.isEmpty { Text("无音轨") }
            ForEach(audio) { track in
                Toggle(track.displayTitle, isOn: Binding(get: { track.isSelected }, set: { _ in model.selectTrack(.audio, id: track.id) }))
            }
        }
        Menu("字幕") {
            let subs = model.tracks.filter { $0.kind == .subtitle }
            Toggle("关闭", isOn: Binding(get: { model.selectedSubtitle == nil }, set: { _ in model.selectTrack(.subtitle, id: nil) }))
            ForEach(subs) { track in
                Toggle(track.displayTitle + (track.isExternal ? " · 外挂" : ""),
                       isOn: Binding(get: { track.isSelected }, set: { _ in model.selectTrack(.subtitle, id: track.id) }))
            }
            if !subs.isEmpty {
                Divider()
                Menu("第二字幕") {
                    Toggle("关闭", isOn: Binding(get: { model.secondarySubtitleId == nil }, set: { _ in model.selectSecondarySubtitle(nil) }))
                    ForEach(subs) { track in
                        if !track.isSelected {
                            Toggle(track.displayTitle, isOn: Binding(
                                get: { model.secondarySubtitleId == track.id },
                                set: { _ in model.selectSecondarySubtitle(track.id) }
                            ))
                        }
                    }
                }
            }
        }
        Menu("播放速度") {
            ForEach(PlayerChrome.speeds, id: \.self) { speed in
                Toggle(PlayerFormat.speed(speed),
                       isOn: Binding(get: { abs(model.speed - speed) < 0.01 }, set: { _ in model.setSpeed(speed) }))
            }
        }
        Menu("画面比例") {
            ForEach(VideoZoomMode.allCases) { mode in
                Toggle(mode.label, isOn: Binding(get: { model.videoZoomMode == mode }, set: { _ in model.setVideoZoomMode(mode) }))
            }
        }
        Divider()
        Button(chrome.isFullscreen ? "退出全屏" : "全屏") { chrome.toggleFullscreen() }
        if model.canPictureInPicture {
            Button(model.isPictureInPicture ? "退出画中画" : "画中画") { model.togglePictureInPicture() }
        }
        Toggle("播放信息", isOn: Binding(get: { chrome.showStats }, set: { chrome.showStats = $0 }))
        let items = PluginHost.shared.menuItems(.contextMenu, player: model)
        if !items.isEmpty {
            Divider()
            PluginMenuContent(items)
        }
    }
}

// MARK: - Subtitle style (tickless ArohaSlider, glass pills, zero AI footnotes)

/// Use the actual subtitle when a cue is active. With no dialogue, anchor an example
/// to the same 720-unit canvas as plain-text subtitles, independently of the film aspect ratio.
struct SubtitlePositionSample: View {
    let model: PlayerModel
    @State private var showSample = false
    var body: some View {
        GeometryReader { bounds in
            if showSample {
                let style = model.subtitleStyle
                let unit = bounds.size.height / 720
                let fontSize = 38 * unit * style.scale
                let margin = CGFloat(SubtitleStyle.marginY) * unit
                Text("字幕预览 Subtitle preview")
                    .font(style.font.isEmpty ? .system(size: fontSize) : .custom(style.font, size: fontSize))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(Color(hexString: style.color))
                    .shadow(color: .black, radius: max(1, style.borderSize * unit))
                    .frame(width: bounds.size.width * 0.92)
                    .position(x: bounds.size.width / 2,
                              y: (bounds.size.height - margin) * style.position / 100 - fontSize * 0.47)
            }
        }
        .allowsHitTesting(false)
        .task {
            // sub-text can be empty for bitmap subtitles. sub-start is present for active image cues.
            while !Task.isCancelled {
                let start = await model.property("sub-start")
                let text = await model.property("sub-text")
                guard !Task.isCancelled else { return }
                showSample = (start.flatMap(Double.init)?.isFinite != true) && (text ?? "").isEmpty
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }
}

struct PlayerSubtitleStyleContent: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    @GestureState private var positioning = false
    @Namespace private var colorNS
    @Namespace private var fontNS

    static let colors: [(String, String)] = [
        ("#FFFFFF", "白"), ("#FFE45C", "黄"), ("#7FE7FF", "青"), ("#A6F4A6", "绿"), ("#FFB3D1", "粉"),
    ]
    static let fonts: [(String, String)] = [
        ("", "默认"), ("Hiragino Sans GB", "冬青黑体"), ("Songti SC", "宋体"), ("Kaiti SC", "楷体"),
    ]

    var body: some View {
        let _ = ThemeState.shared.accent
        let style = model.subtitleStyle
        VStack(alignment: .leading, spacing: 12) {
            sliderRow("大小", value: String(format: "%.0f%%", style.scale * 100)) {
                ArohaSlider(value: binding(\.scale), in: 0.5...2.0, step: 0.05)
            }
            .opacity(chrome.isPositionPreviewing ? 0 : 1)
            sliderRow("位置", value: "\(Int(style.position))") {
                ArohaSlider(value: binding(\.position), in: 50...100, step: 1)
                    .simultaneousGesture(DragGesture(minimumDistance: 0)
                        .updating($positioning) { _, state, _ in state = true })
                    .task(id: positioning) {
                        if positioning { chrome.isPositionPreviewing = true }
                        else if chrome.isPositionPreviewing {
                            try? await Task.sleep(for: .milliseconds(650))
                            if !Task.isCancelled { chrome.isPositionPreviewing = false }
                        }
                    }
            }
            sliderRow("描边", value: String(format: "%.1f", style.borderSize)) {
                ArohaSlider(value: binding(\.borderSize), in: 0...6, step: 0.5)
            }
            .opacity(chrome.isPositionPreviewing ? 0 : 1)
            VStack(alignment: .leading, spacing: 6) {
                label("颜色")
                HStack(spacing: 10) {
                    ForEach(Self.colors, id: \.0) { hex, name in
                        let selected = style.color.uppercased() == hex
                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                                var s = model.subtitleStyle; s.color = hex; model.setSubtitleStyle(s)
                            }
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(Color(hexString: hex))
                                    .frame(width: 20, height: 20)
                                    .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.75))
                                if selected {
                                    Circle()
                                        .strokeBorder(Theme.accent, lineWidth: 2)
                                        .frame(width: 26, height: 26)
                                        .matchedGeometryEffect(id: "subColorRing", in: colorNS)
                                }
                            }
                            .frame(width: 26, height: 26)
                            .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(name)
                    }
                }
                .animation(.spring(response: 0.24, dampingFraction: 0.85), value: style.color)
            }
            .opacity(chrome.isPositionPreviewing ? 0 : 1)
            VStack(alignment: .leading, spacing: 6) {
                label("字体")
                HStack(spacing: 3) {
                    ForEach(Self.fonts, id: \.0) { value, name in
                        let selected = style.font == value
                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                                var s = model.subtitleStyle; s.font = value; model.setSubtitleStyle(s)
                            }
                        } label: {
                            Text(name)
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? Theme.accent : Color(rgb: 0xF5F5F7, opacity: 0.82))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .frame(height: 26)
                                .background {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                            .fill(Theme.accentSoft)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                                    .strokeBorder(Theme.accentBorder, lineWidth: 1)
                                            )
                                            .matchedGeometryEffect(id: "fontActive", in: fontNS)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                .animation(.spring(response: 0.24, dampingFraction: 0.85), value: style.font)
            }
            .opacity(chrome.isPositionPreviewing ? 0 : 1)
        }
        .onDisappear { chrome.isPositionPreviewing = false }
    }

    private func binding(_ key: WritableKeyPath<SubtitleStyle, Double>) -> Binding<Double> {
        Binding(get: { model.subtitleStyle[keyPath: key] }, set: { v in
            var s = model.subtitleStyle
            s[keyPath: key] = v
            model.setSubtitleStyle(s)
        })
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.60))
    }

    private func sliderRow<C: View>(_ title: String, value: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                label(title)
                Spacer()
                Text(value).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.82))
            }
            content()
        }
    }
}

private extension Color {
    /// `#RRGGBB` / `#AARRGGBB`.
    init(hexString: String) {
        var hex = hexString.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var alpha = 1.0
        if hex.count == 8 { alpha = Double(UInt8(hex.prefix(2), radix: 16) ?? 255) / 255; hex = String(hex.dropFirst(2)) }
        let v = UInt32(hex, radix: 16) ?? 0xFFFFFF
        self.init(.sRGB, red: Double(v >> 16 & 0xFF) / 255, green: Double(v >> 8 & 0xFF) / 255, blue: Double(v & 0xFF) / 255, opacity: alpha)
    }
}
