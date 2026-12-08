import SwiftUI
import AppKit
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// Menu-button look shared by the control bar's menus.
private struct PlayerMenuLabel: View {
    let symbol: String
    var text: String?
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium))
            if let text { Text(text).font(.system(size: 11, weight: .semibold).monospacedDigit()) }
        }
        .foregroundStyle(.white)
        .frame(minWidth: 30, minHeight: 30)
        .contentShape(Rectangle())
    }
}

private extension View {
    func playerMenuStyle(_ help: String) -> some View {
        self.menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(help)
    }
}

// MARK: - Track menus

struct PlayerAudioMenu: View {
    let model: PlayerModel
    var body: some View {
        Menu {
            PlayerAudioItems(model: model)
        } label: {
            PlayerMenuLabel(symbol: "waveform")
        }
        .playerMenuStyle("音轨 (A)")
    }
}

struct PlayerAudioItems: View {
    let model: PlayerModel
    var body: some View {
        let audio = model.tracks.filter { $0.kind == .audio }
        if audio.isEmpty { Text("无音轨") }
        ForEach(audio) { track in
            Toggle(track.displayTitle, isOn: Binding(get: { track.isSelected }, set: { _ in model.selectTrack(.audio, id: track.id) }))
        }
    }
}

struct PlayerSubtitleItems: View {
    let model: PlayerModel
    var body: some View {
        let subs = model.tracks.filter { $0.kind == .subtitle }
        Toggle("关闭", isOn: Binding(get: { model.selectedSubtitle == nil }, set: { _ in model.selectTrack(.subtitle, id: nil) }))
        ForEach(subs) { track in
            Toggle(track.displayTitle + (track.isExternal ? "（外挂）" : ""),
                   isOn: Binding(get: { track.isSelected }, set: { _ in model.selectTrack(.subtitle, id: track.id) }))
        }
    }
}

/// Subtitle tracks + "字幕样式…", which opens the style popover on this button.
struct PlayerSubtitleMenu: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    @State private var styleOpen = false

    var body: some View {
        Menu {
            PlayerSubtitleItems(model: model)
            Divider()
            Button("字幕样式…") { styleOpen = true }
        } label: {
            PlayerMenuLabel(symbol: model.selectedSubtitle == nil ? "captions.bubble" : "captions.bubble.fill")
        }
        .playerMenuStyle("字幕 (S)")
        .popover(isPresented: $styleOpen, arrowEdge: .top) {
            PlayerSubtitleStylePopover(model: model)
        }
        .onChange(of: styleOpen) { _, open in chrome.popoverOpen = open }
    }
}

struct PlayerSpeedItems: View {
    let model: PlayerModel
    var body: some View {
        ForEach(PlayerChrome.speeds, id: \.self) { speed in
            Toggle(PlayerFormat.speed(speed) + (speed == 1 ? "（正常）" : ""),
                   isOn: Binding(get: { abs(model.speed - speed) < 0.01 }, set: { _ in model.setSpeed(speed) }))
        }
    }
}

struct PlayerSpeedMenu: View {
    let model: PlayerModel
    var body: some View {
        Menu {
            PlayerSpeedItems(model: model)
        } label: {
            if abs(model.speed - 1) < 0.01 {
                PlayerMenuLabel(symbol: "gauge.with.dots.needle.67percent")
            } else {
                PlayerMenuLabel(symbol: "gauge.with.dots.needle.67percent", text: PlayerFormat.speed(model.speed))
            }
        }
        .playerMenuStyle("播放速度 ([ / ])")
    }
}

// MARK: - "…" menu

struct PlayerMoreMenu: View {
    let model: PlayerModel
    let chrome: PlayerChrome

    var body: some View {
        Menu {
            Button("截图") { chrome.takeScreenshot() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            Button("打开截图文件夹") {
                let folder = PlayerModel.screenshotFolder
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                NSWorkspace.shared.open(folder)
            }
            if !model.chapters.isEmpty {
                Menu("章节") {
                    ForEach(Array(model.chapters.enumerated()), id: \.offset) { index, chapter in
                        Button("\(PlayerFormat.time(chapter.start))  \(chapter.title ?? "第 \(index + 1) 章")") {
                            model.seek(to: chapter.start)
                        }
                    }
                }
            }
            Toggle("播放信息 (I)", isOn: Binding(get: { chrome.showStats }, set: { chrome.showStats = $0 }))
            let items = PluginHost.shared.menuItems(.moreMenu, player: model)
            if !items.isEmpty {
                Divider()
                PluginMenuContent(items)
            }
        } label: {
            PlayerMenuLabel(symbol: "ellipsis.circle")
        }
        .playerMenuStyle("更多")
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
        Menu("音轨") { PlayerAudioItems(model: model) }
        Menu("字幕") { PlayerSubtitleItems(model: model) }
        Menu("播放速度") { PlayerSpeedItems(model: model) }
        Button(chrome.isFullscreen ? "退出全屏" : "全屏") { chrome.toggleFullscreen() }
        if model.canPictureInPicture {
            Button(model.isPictureInPicture ? "退出画中画" : "画中画") { model.togglePictureInPicture() }
        }
        let items = PluginHost.shared.menuItems(.contextMenu, player: model)
        if !items.isEmpty {
            Divider()
            PluginMenuContent(items)
        }
    }
}

// MARK: - Subtitle style

struct PlayerSubtitleStylePopover: View {
    let model: PlayerModel

    static let colors: [(String, String)] = [
        ("#FFFFFF", "白"), ("#FFE45C", "黄"), ("#7FE7FF", "青"), ("#A6F4A6", "绿"), ("#FFB3D1", "粉"),
    ]
    static let fonts: [(String, String)] = [
        ("", "默认（Go Noto）"), ("Hiragino Sans GB", "冬青黑体"), ("Songti SC", "宋体"), ("Kaiti SC", "楷体"),
    ]

    var body: some View {
        let style = model.subtitleStyle
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("字幕样式").font(.system(size: 13.5, weight: .semibold))
                Spacer()
                Button("恢复默认") { model.setSubtitleStyle(SubtitleStyle()) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.65))
            }
            row("大小", value: String(format: "%.0f%%", style.scale * 100)) {
                Slider(value: binding(\.scale), in: 0.5...2.0, step: 0.05)
            }
            row("位置", value: "\(Int(style.position))") {
                Slider(value: binding(\.position), in: 50...100, step: 1)
            }
            row("描边", value: String(format: "%.1f", style.borderSize)) {
                Slider(value: binding(\.borderSize), in: 0...6, step: 0.5)
            }
            VStack(alignment: .leading, spacing: 6) {
                label("颜色")
                HStack(spacing: 10) {
                    ForEach(Self.colors, id: \.0) { hex, name in
                        Button {
                            var s = model.subtitleStyle; s.color = hex; model.setSubtitleStyle(s)
                        } label: {
                            Circle().fill(Color(hexString: hex))
                                .frame(width: 20, height: 20)
                                .overlay(Circle().strokeBorder(.white, lineWidth: style.color.uppercased() == hex ? 2 : 0).padding(-3))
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
            Text("只影响文本字幕；ASS 特效字幕保留原样式（大小与位置仍生效）。")
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 280)
        .environment(\.colorScheme, .dark)
    }

    private func binding(_ key: WritableKeyPath<SubtitleStyle, Double>) -> Binding<Double> {
        Binding(get: { model.subtitleStyle[keyPath: key] }, set: { v in
            var s = model.subtitleStyle
            s[keyPath: key] = v
            model.setSubtitleStyle(s)
        })
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.6))
    }

    private func row<C: View>(_ title: String, value: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                label(title)
                Spacer()
                Text(value).font(.system(size: 11).monospacedDigit()).foregroundStyle(.white.opacity(0.75))
            }
            content().controlSize(.small)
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
