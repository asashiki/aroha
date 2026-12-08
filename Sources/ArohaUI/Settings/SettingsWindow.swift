import SwiftUI
import AppKit
import ArohaCore
import ArohaDesign

/// ⌘, window: macOS Settings-style tabs. App-wide settings only — plugin settings live in 模块.
struct SettingsWindow: View {
    @State private var tab = "servers"
    var body: some View {
        TabView(selection: $tab) {
            ServersSettings().tabItem { Label("媒体服务器", systemImage: "server.rack") }.tag("servers")
            GeneralSettings().tabItem { Label("通用", systemImage: "gearshape") }.tag("general")
            AppearanceSettings().tabItem { Label("外观", systemImage: "paintbrush") }.tag("appearance")
            PlaybackSettings().tabItem { Label("播放", systemImage: "play.rectangle") }.tag("playback")
            SubtitleSettings().tabItem { Label("字幕", systemImage: "captions.bubble") }.tag("subtitles")
            ScreenshotSettings().tabItem { Label("截图", systemImage: "camera") }.tag("screenshots")
            StorageSettings().tabItem { Label("存储", systemImage: "internaldrive") }.tag("storage")
            AboutSettings().tabItem { Label("关于", systemImage: "info.circle") }.tag("about")
        }
        .frame(width: 640)
        .frame(minHeight: 420)
    }
}

private func key(_ k: SettingKey) -> String { k.rawValue }

// MARK: - Servers

struct ServersSettings: View {
    @State private var adding = false
    @State private var removing: ServerAccount?
    @State private var status: [String: Bool] = [:]
    @State private var checking = false

    var body: some View {
        let accounts = ServerManager.shared.accounts
        Form {
            Section {
                if accounts.isEmpty {
                    Text("还没有添加服务器。").foregroundStyle(.secondary)
                }
                List {
                    ForEach(accounts) { a in
                        HStack(spacing: 10) {
                            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).help("拖动以排序")
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(a.name.isEmpty ? a.url : a.name).font(.body.weight(.medium))
                                    Text(a.kind.displayName).font(.caption).padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                                }
                                Text("\(a.userName ?? a.userId) · \(a.url)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            reach(a.id)
                            Button(role: .destructive) { removing = a } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                                .help("移除服务器")
                        }
                        .padding(.vertical, 3)
                    }
                    .onMove { ServerManager.shared.move(fromOffsets: $0, toOffset: $1) }
                }
                .frame(minHeight: CGFloat(max(accounts.count, 1)) * 48 + 8)
                .listStyle(.plain)
                .scrollDisabled(true)
            } header: {
                Text("已登录的服务器")
            } footer: {
                Text("拖动调整顺序；侧栏和首页按此顺序显示。").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button("添加服务器…") { adding = true }
                    Spacer()
                    Button { Task { await check() } } label: {
                        if checking { ProgressView().controlSize(.small) } else { Text("检查连接") }
                    }
                    .disabled(checking || accounts.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .task { await check() }
        .sheet(isPresented: $adding) { AddServerSheet() }
        .confirmationDialog("移除「\(removing?.name ?? "")」？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("移除", role: .destructive) {
                if let r = removing {
                    ServerManager.shared.remove(r.id)
                    MediaCache.shared.remove(prefix: "\(r.id)/")
                    Task { await LibraryStore.shared.load(force: true) }
                }
                removing = nil
            }
        } message: { Text("会退出登录并删除本机保存的令牌。") }
    }

    @ViewBuilder private func reach(_ id: String) -> some View {
        switch status[id] {
        case true?: Label("在线", systemImage: "circle.fill").labelStyle(.titleAndIcon).font(.caption).foregroundStyle(.green)
        case false?: Label("无法连接", systemImage: "circle.fill").font(.caption).foregroundStyle(.red)
        case nil: ProgressView().controlSize(.mini)
        }
    }

    private func check() async {
        checking = true
        defer { checking = false }
        status = [:]
        await withTaskGroup(of: (String, Bool).self) { g in
            for a in ServerManager.shared.accounts {
                let client = ServerManager.shared.client(a.id)
                g.addTask {
                    guard let client else { return (a.id, false) }
                    do { _ = try await client.libraries(); return (a.id, true) } catch { return (a.id, false) }
                }
            }
            for await (id, ok) in g {
                status[id] = ok
                if ok { ServerManager.shared.unreachable.remove(id) } else { ServerManager.shared.unreachable.insert(id) }
            }
        }
    }
}

// MARK: - General

struct GeneralSettings: View {
    @AppStorage(SettingKey.startPage.rawValue) private var startPage = "home"
    var body: some View {
        Form {
            Section {
                Picker("启动时打开", selection: $startPage) {
                    Text("首页").tag("home")
                    ForEach(ServerManager.shared.accounts) { a in
                        let libs = LibraryStore.shared.libraries(of: a.id).filter { $0.collectionType != "livetv" }
                        if !libs.isEmpty {
                            Section(a.name) {
                                ForEach(libs) { l in Text(l.name).tag("library:\(l.itemId)") }
                            }
                        }
                    }
                }
                LabeledContent("语言") {
                    Text("简体中文").foregroundStyle(.secondary)
                }
            } footer: {
                Text("更多界面语言会在之后的版本提供。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Appearance

struct AppearanceSettings: View {
    @AppStorage(SettingKey.posterDensity.rawValue) private var density = "regular"
    @AppStorage(SettingKey.showWatchedBadges.rawValue) private var watched = true
    var body: some View {
        Form {
            Section {
                Picker("海报大小", selection: $density) {
                    ForEach(PosterDensity.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Toggle("在海报上显示「已看」标记", isOn: $watched)
            }
            Section {
                LabeledContent("主题") { Text("跟随系统（浅色 / 深色）").foregroundStyle(.secondary) }
            } footer: {
                Text("在「系统设置 › 外观」中切换浅色或深色，Aroha 会立即跟随。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Playback

struct PlaybackSettings: View {
    @AppStorage(SettingKey.hardwareDecoding.rawValue) private var hwdec = true
    @AppStorage(SettingKey.resumeBehaviour.rawValue) private var resume = "ask"
    @AppStorage(SettingKey.autoSkipIntro.rawValue) private var skipIntro = false
    @AppStorage(SettingKey.autoSkipCredits.rawValue) private var skipCredits = false
    @AppStorage(SettingKey.autoPlayNext.rawValue) private var autoNext = true
    @AppStorage(SettingKey.seekShort.rawValue) private var seekShort = 10.0
    @AppStorage(SettingKey.seekLong.rawValue) private var seekLong = 60.0
    @AppStorage(SettingKey.audioDelay.rawValue) private var audioDelay = 0.0
    @AppStorage(SettingKey.defaultAudioLanguage.rawValue) private var audioLang = ""
    @AppStorage(SettingKey.defaultSubtitleLanguage.rawValue) private var subLang = ""
    @AppStorage(SettingKey.mpvConf.rawValue) private var mpvConf = ""
    @State private var editingConf = false

    static let languages: [(String, String)] = [
        ("", "跟随片源默认"), ("chi,zho,zh,chs,sc", "中文"), ("jpn,ja", "日语"), ("eng,en", "英语"),
        ("kor,ko", "韩语"), ("cht,tc,zh-hant", "繁体中文"),
    ]

    var body: some View {
        Form {
            Section("解码与续播") {
                Toggle("硬件解码（VideoToolbox）", isOn: $hwdec)
                Picker("有播放进度时", selection: $resume) {
                    Text("从上次位置继续").tag("ask")
                    Text("总是从头播放").tag("start")
                }
                Toggle("自动播放下一集", isOn: $autoNext)
            }
            Section("跳过") {
                Toggle("自动跳过片头", isOn: $skipIntro)
                Toggle("自动跳过片尾", isOn: $skipCredits)
            }
            Section("快进快退") {
                Stepper(value: $seekShort, in: 1...60, step: 1) { LabeledContent("短跳（← →）", value: "\(Int(seekShort)) 秒") }
                Stepper(value: $seekLong, in: 10...600, step: 10) { LabeledContent("长跳（↑ ↓ 或 Shift）", value: "\(Int(seekLong)) 秒") }
            }
            Section("音频与语言") {
                Stepper(value: $audioDelay, in: -5...5, step: 0.05) {
                    LabeledContent("音频延迟", value: String(format: "%+.2f 秒", audioDelay))
                }
                Picker("默认音轨语言", selection: $audioLang) {
                    ForEach(Self.languages, id: \.0) { Text($0.1).tag($0.0) }
                }
                Picker("默认字幕语言", selection: $subLang) {
                    ForEach(Self.languages, id: \.0) { Text($0.1).tag($0.0) }
                }
            }
            Section {
                DisclosureGroup("高级：自定义 mpv.conf", isExpanded: $editingConf) {
                    TextEditor(text: $mpvConf)
                        .font(.system(.callout, design: .monospaced))
                        .frame(minHeight: 140)
                        .scrollContentBackground(.hidden)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    Text("每行一个选项，如 `deband=yes`。下次开始播放时生效。").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Subtitles

struct SubtitleSettings: View {
    @AppStorage(SettingKey.subtitleScale.rawValue) private var scale = 1.0
    @AppStorage(SettingKey.subtitlePosition.rawValue) private var position = 100.0
    @AppStorage(SettingKey.subtitleFont.rawValue) private var font = ""
    @AppStorage(SettingKey.subtitleColor.rawValue) private var color = "#FFFFFF"
    @AppStorage(SettingKey.subtitleBorder.rawValue) private var border = 3.0

    private static let fonts: [String] = NSFontManager.shared.availableFontFamilies

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading) {
                    LabeledContent("字号", value: String(format: "%.0f%%", scale * 100))
                    Slider(value: $scale, in: 0.5...2.5, step: 0.05)
                }
                VStack(alignment: .leading) {
                    LabeledContent("垂直位置", value: "\(Int(position))")
                    Slider(value: $position, in: 50...100, step: 1)
                }
                Picker("字体", selection: $font) {
                    Text("默认").tag("")
                    ForEach(Self.fonts, id: \.self) { Text($0).tag($0) }
                }
                ColorPicker("文字颜色", selection: Binding(
                    get: { Color(hex: color) },
                    set: { color = Self.hex($0) }
                ), supportsOpacity: false)
                VStack(alignment: .leading) {
                    LabeledContent("描边粗细", value: String(format: "%.1f", border))
                    Slider(value: $border, in: 0...6, step: 0.5)
                }
            } footer: {
                HStack {
                    Text("用于没有自带样式的文本字幕（SRT 等）。").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("恢复默认") { scale = 1; position = 100; font = ""; color = "#FFFFFF"; border = 3 }
                }
            }
            Section("预览") {
                ZStack(alignment: .bottom) {
                    LinearGradient(colors: [Color(rgb: 0x2A3B4C), Color(rgb: 0x101418)], startPoint: .top, endPoint: .bottom)
                    Text("字幕预览 Subtitle preview")
                        .font(.custom(font.isEmpty ? "PingFang SC" : font, size: 18 * scale).weight(.semibold))
                        .foregroundStyle(Color(hex: color))
                        .shadow(color: .black, radius: border * 0.6)
                        .shadow(color: .black, radius: border * 0.3)
                        .padding(.bottom, 8 + (100 - position) * 1.2)
                }
                .frame(height: 140)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .formStyle(.grouped)
    }

    static func hex(_ c: Color) -> String {
        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return "#FFFFFF" }
        return String(format: "#%02X%02X%02X", Int(n.redComponent * 255), Int(n.greenComponent * 255), Int(n.blueComponent * 255))
    }
}

// MARK: - Screenshots

struct ScreenshotSettings: View {
    @AppStorage(SettingKey.screenshotIncludeSubtitles.rawValue) private var subs = true
    @AppStorage(SettingKey.screenshotFolder.rawValue) private var folder = ""

    var body: some View {
        Form {
            Section {
                Toggle("截图包含字幕", isOn: $subs)
                // Watermark: `SettingKey.screenshotWatermark` gets its switch here once the player draws one.
                LabeledContent("保存位置") {
                    HStack {
                        Text(folder.isEmpty ? "图片 / Aroha" : (folder as NSString).abbreviatingWithTildeInPath)
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Button("选择…") { choose() }
                        if !folder.isEmpty { Button("默认") { folder = "" } }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "选择"
        if p.runModal() == .OK, let url = p.url { folder = url.path }
    }
}

// MARK: - Storage

struct StorageSettings: View {
    @State private var dataSize: Int64?
    @State private var artworkSize: Int64?
    @State private var working = false

    var body: some View {
        Form {
            Section {
                LabeledContent("媒体资料缓存") {
                    HStack {
                        Text(dataSize.map(Format.bytes) ?? "计算中…").foregroundStyle(.secondary)
                        Button("清除") {
                            MediaCache.shared.clearAll()
                            AppState.shared.toast("已清除媒体资料缓存")
                            Task { await measure() }
                        }
                    }
                }
                LabeledContent("海报与背景图缓存") {
                    HStack {
                        Text(artworkSize.map(Format.bytes) ?? "计算中…").foregroundStyle(.secondary)
                        Button("清除") {
                            ArtworkPipeline.clear()
                            AppState.shared.toast("已清除图片缓存")
                            Task { await measure() }
                        }
                    }
                }
            } footer: {
                Text("缓存让页面瞬间打开；清除后会从服务器重新下载。").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("在访达中显示日志与数据文件夹") {
                    NSWorkspace.shared.activateFileViewerSelecting([ArohaPaths.appSupport])
                }
            }
        }
        .formStyle(.grouped)
        .task { await measure() }
    }

    private func measure() async {
        try? await Task.sleep(for: .milliseconds(200))
        dataSize = MediaCache.shared.sizeOnDisk
        artworkSize = await Task.detached(priority: .utility) { ArtworkPipeline.diskSize() }.value
    }
}

// MARK: - About

struct AboutSettings: View {
    private struct Component: Identifiable { var id: String { name }; let name: String; let licence: String; let note: String }
    private let components: [Component] = [
        .init(name: "libmpv", licence: "LGPL-2.1+", note: "播放内核"),
        .init(name: "FFmpeg", licence: "LGPL-2.1+", note: "解码与封装"),
        .init(name: "libass", licence: "ISC", note: "ASS/SSA 字幕渲染"),
        .init(name: "Nuke", licence: "MIT", note: "图片加载与缓存"),
        .init(name: "Anime4K", licence: "MIT", note: "动画画质增强着色器"),
        .init(name: "ArtCNN", licence: "MIT", note: "画质增强着色器"),
        .init(name: "NVIDIA Image Scaling (NVScaler)", licence: "MIT", note: "缩放着色器"),
        .init(name: "Go Noto 字体", licence: "SIL OFL 1.1", note: "字幕字体"),
    ]

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Aroha").font(.title.weight(.bold))
                        Text("版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0")")
                            .foregroundStyle(.secondary)
                        Text("以 GPL-3.0 许可发布的开源软件").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section("开源组件") {
                ForEach(components) { c in
                    LabeledContent {
                        Text(c.licence).foregroundStyle(.secondary)
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.name)
                            Text(c.note).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
