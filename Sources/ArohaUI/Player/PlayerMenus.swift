import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

// MARK: - Shared popover row / chrome helpers

private struct PopoverOptionRow: View {
    let title: String
    var badge: String? = nil
    let selected: Bool
    var disabled: Bool = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 14)
                    .opacity(selected ? 1 : 0)
                Text(title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(disabled ? .white.opacity(0.35) : (selected ? .white : .white.opacity(0.86)))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                if let badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.white.opacity(0.10), in: Capsule())
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? Theme.accent.opacity(0.16) : (hovering && !disabled ? .white.opacity(0.08) : .clear))
            )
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
            .foregroundStyle(.white.opacity(0.5))
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .padding(.bottom, 2)
    }
}

// MARK: - Audio popover

struct PlayerAudioButton: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    @State private var open = false

    var body: some View {
        PlayerIconButton(symbol: "waveform", help: "音轨 (A)", active: open) {
            open.toggle()
        }
        .popover(isPresented: $open, arrowEdge: .top) {
            PlayerAudioPopover(model: model, dismiss: { open = false })
        }
        .onChange(of: open) { _, isOpen in chrome.setPopover("audio", isOpen) }
        .onDisappear { chrome.setPopover("audio", false) }
    }
}

private struct PlayerAudioPopover: View {
    let model: PlayerModel
    let dismiss: () -> Void

    var body: some View {
        let tracks = model.tracks.filter { $0.kind == .audio }
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("音轨")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                if !tracks.isEmpty {
                    Text("\(tracks.count) 条")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .padding(.horizontal, 10)

            Divider().overlay(.white.opacity(0.08))

            if tracks.isEmpty {
                Text("无音轨")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 14)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(tracks) { track in
                            PopoverOptionRow(
                                title: track.displayTitle,
                                badge: track.isExternal ? "外挂" : nil,
                                selected: track.isSelected
                            ) {
                                model.selectTrack(.audio, id: track.id)
                                dismiss()
                            }
                        }
                    }
                }
                .frame(maxHeight: 240)
            }
        }
        .padding(10)
        .frame(width: 280)
        .background(Color(rgb: 0x14151A, opacity: 0.92))
        .environment(\.colorScheme, .dark)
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
            help: "字幕 (S)",
            active: open || hasActiveSubtitle
        ) {
            open.toggle()
        }
        .popover(isPresented: $open, arrowEdge: .top) {
            PlayerSubtitlePopover(model: model, closePopover: { open = false })
        }
        .onChange(of: open) { _, isOpen in chrome.setPopover("subtitle", isOpen) }
        .onDisappear { chrome.setPopover("subtitle", false) }
    }
}

private struct PlayerSubtitlePopover: View {
    let model: PlayerModel
    let closePopover: () -> Void
    @State private var tab = 0 // 0 = 轨道, 1 = 样式

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    tabPill("轨道", index: 0)
                    tabPill("样式", index: 1)
                }
                .padding(2)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Spacer()
                if tab == 1 {
                    Button("重置") { model.setSubtitleStyle(SubtitleStyle()) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.accent)
                }
            }

            Divider().overlay(.white.opacity(0.08))

            if tab == 0 {
                tracksTab
            } else {
                PlayerSubtitleStyleContent(model: model)
            }
        }
        .padding(12)
        .frame(width: 300)
        .background(Color(rgb: 0x14151A, opacity: 0.92))
        .environment(\.colorScheme, .dark)
    }

    private func tabPill(_ title: String, index: Int) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.18)) { tab = index }
        } label: {
            Text(title)
                .font(.system(size: 12, weight: tab == index ? .semibold : .medium))
                .foregroundStyle(tab == index ? .white : .white.opacity(0.62))
                .padding(.horizontal, 12)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(tab == index ? .white.opacity(0.14) : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var tracksTab: some View {
        let subs = model.tracks.filter { $0.kind == .subtitle }
        return VStack(alignment: .leading, spacing: 6) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    PopoverSectionHeader(title: "主字幕")
                    PopoverOptionRow(title: "关闭", selected: model.selectedSubtitle == nil) {
                        model.selectTrack(.subtitle, id: nil)
                    }
                    ForEach(subs) { track in
                        PopoverOptionRow(
                            title: track.displayTitle,
                            badge: track.isExternal ? "外挂" : nil,
                            selected: track.isSelected
                        ) {
                            model.selectTrack(.subtitle, id: track.id)
                        }
                    }

                    if !subs.isEmpty {
                        Divider().overlay(.white.opacity(0.08)).padding(.vertical, 4)
                        PopoverSectionHeader(title: "第二字幕")
                        PopoverOptionRow(title: "关闭", selected: model.secondarySubtitleId == nil) {
                            model.selectSecondarySubtitle(nil)
                        }
                        ForEach(subs) { track in
                            let isPrimary = track.isSelected
                            PopoverOptionRow(
                                title: track.displayTitle,
                                badge: isPrimary ? "主" : (track.isExternal ? "外挂" : nil),
                                selected: model.secondarySubtitleId == track.id,
                                disabled: isPrimary
                            ) {
                                model.selectSecondarySubtitle(track.id)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 280)

            Divider().overlay(.white.opacity(0.08))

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
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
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

// MARK: - Speed popover (Fixed-width slot — ZERO layout shift)

struct PlayerSpeedButton: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    @State private var open = false
    @State private var hovering = false

    private var isCustom: Bool { abs(model.speed - 1) > 0.01 }

    var body: some View {
        Button { open.toggle() } label: {
            Text(PlayerFormat.speed(model.speed))
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle((open || isCustom) ? Theme.accent : .white.opacity(0.92))
                .lineLimit(1)
                .frame(width: 44, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.white.opacity(hovering || open ? 0.14 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("播放速度 ([ / ])")
        .accessibilityLabel("播放速度 \(PlayerFormat.speed(model.speed))")
        .popover(isPresented: $open, arrowEdge: .top) {
            PlayerSpeedPopover(model: model)
        }
        .onChange(of: open) { _, isOpen in chrome.setPopover("speed", isOpen) }
        .onDisappear { chrome.setPopover("speed", false) }
    }
}

private struct PlayerSpeedPopover: View {
    let model: PlayerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("播放速度")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(PlayerFormat.speed(model.speed))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.accent)
                if abs(model.speed - 1) > 0.01 {
                    Button("重置") { model.setSpeed(1) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .padding(.leading, 4)
                }
            }

            HStack(spacing: 4) {
                ForEach(PlayerChrome.speeds, id: \.self) { speed in
                    let selected = abs(model.speed - speed) < 0.01
                    Button { model.setSpeed(speed) } label: {
                        Text(PlayerFormat.speed(speed))
                            .font(.system(size: 11.5, weight: selected ? .semibold : .medium).monospacedDigit())
                            .foregroundStyle(selected ? Theme.accent : .white.opacity(0.85))
                            .frame(maxWidth: .infinity)
                            .frame(height: 26)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(selected ? Theme.accent.opacity(0.20) : .white.opacity(0.07))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(selected ? Theme.accent.opacity(0.55) : .clear, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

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
        .background(Color(rgb: 0x14151A, opacity: 0.92))
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - "…" menu

struct PlayerMoreMenu: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    @State private var hovering = false

    var body: some View {
        Menu {
            if !model.chapters.isEmpty {
                Menu("章节") {
                    ForEach(Array(model.chapters.enumerated()), id: \.offset) { index, chapter in
                        Button("\(PlayerFormat.time(chapter.start))  \(chapter.title ?? "第 \(index + 1) 章")") {
                            model.seek(to: chapter.start)
                        }
                    }
                }
            }
            Menu("画面比例") {
                ForEach(VideoZoomMode.allCases) { mode in
                    Toggle(mode.label, isOn: Binding(
                        get: { model.videoZoomMode == mode },
                        set: { _ in model.setVideoZoomMode(mode) }
                    ))
                }
            }
            Toggle("播放信息 (I)", isOn: Binding(get: { chrome.showStats }, set: { chrome.showStats = $0 }))
            Button("打开截图文件夹") {
                let folder = PlayerModel.screenshotFolder
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                NSWorkspace.shared.open(folder)
            }
            let items = PluginHost.shared.menuItems(.moreMenu, player: model)
            if !items.isEmpty {
                Divider()
                PluginMenuContent(items)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
                .frame(width: 30, height: 30)
                .background(Circle().fill(.white.opacity(hovering ? 0.14 : 0)))
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .help("更多")
    }
}

// MARK: - Right-click on the video

struct PlayerContextMenu: View {
    let model: PlayerModel
    let chrome: PlayerChrome

    var body: some View {
        Button(model.isPaused ? "播放" : "暂停") { model.togglePause() }
        Button("截图") { chrome.takeScreenshot() }
            .keyboardShortcut("s", modifiers: [.command, .shift])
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

// MARK: - Subtitle style (tickless ArohaSlider, zero AI footnotes)

struct PlayerSubtitleStyleContent: View {
    let model: PlayerModel

    static let colors: [(String, String)] = [
        ("#FFFFFF", "白"), ("#FFE45C", "黄"), ("#7FE7FF", "青"), ("#A6F4A6", "绿"), ("#FFB3D1", "粉"),
    ]
    static let fonts: [(String, String)] = [
        ("", "默认"), ("Hiragino Sans GB", "冬青黑体"), ("Songti SC", "宋体"), ("Kaiti SC", "楷体"),
    ]

    var body: some View {
        let style = model.subtitleStyle
        VStack(alignment: .leading, spacing: 12) {
            sliderRow("大小", value: String(format: "%.0f%%", style.scale * 100)) {
                ArohaSlider(value: binding(\.scale), in: 0.5...2.0, step: 0.05)
            }
            sliderRow("位置", value: "\(Int(style.position))") {
                ArohaSlider(value: binding(\.position), in: 50...100, step: 1)
            }
            sliderRow("描边", value: String(format: "%.1f", style.borderSize)) {
                ArohaSlider(value: binding(\.borderSize), in: 0...6, step: 0.5)
            }
            VStack(alignment: .leading, spacing: 6) {
                label("颜色")
                HStack(spacing: 10) {
                    ForEach(Self.colors, id: \.0) { hex, name in
                        let selected = style.color.uppercased() == hex
                        Button {
                            var s = model.subtitleStyle; s.color = hex; model.setSubtitleStyle(s)
                        } label: {
                            Circle()
                                .fill(Color(hexString: hex))
                                .frame(width: 20, height: 20)
                                .overlay(
                                    Circle()
                                        .strokeBorder(selected ? Theme.accent : .white.opacity(0.25), lineWidth: selected ? 2 : 0.75)
                                        .padding(selected ? -3 : 0)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(name)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                label("字体")
                Picker("", selection: Binding(get: { model.subtitleStyle.font }, set: { f in
                    var s = model.subtitleStyle; s.font = f; model.setSubtitleStyle(s)
                })) {
                    ForEach(Self.fonts, id: \.0) { Text($0.1).tag($0.0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
        }
    }

    private func binding(_ key: WritableKeyPath<SubtitleStyle, Double>) -> Binding<Double> {
        Binding(get: { model.subtitleStyle[keyPath: key] }, set: { v in
            var s = model.subtitleStyle
            s[keyPath: key] = v
            model.setSubtitleStyle(s)
        })
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.62))
    }

    private func sliderRow<C: View>(_ title: String, value: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                label(title)
                Spacer()
                Text(value).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.white.opacity(0.8))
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
