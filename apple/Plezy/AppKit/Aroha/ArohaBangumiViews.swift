#if os(macOS)
import AppKit
import ImageIO
import PlezyKit
import SwiftUI

// MARK: Services row

/// Bangumi's row on the Services page, under the trackers: its state; a click opens the connect sheet (a step-by-step
/// guide to the token) or, once connected, the account and 追番 sheet.
struct ArohaBangumiServiceRow: View {
    let app: AppModel
    @State private var bgm = ArohaBangumi.shared
    @State private var sheet = false

    var body: some View {
        ServiceRow(title: "Bangumi 番组计划", subtitle: subtitle, busy: bgm.checking, id: "services.row.bangumi") {
            if bgm.connected { ArohaShell.shared.page = .watching } else { sheet = true }
        } mark: { size in
            Text("bgm")
                .font(.system(size: size * 0.42, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Color(red: 0.94, green: 0.57, blue: 0.6), in: RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        }
        .sheet(isPresented: $sheet) {
            ArohaBangumiSheet(app: app, close: { sheet = false })
        }
        .task { if bgm.user == nil, bgm.token != nil { await bgm.refreshUser() } }
    }

    private var subtitle: String {
        if let u = bgm.user { return "已连接：\(bgm.nickname ?? u) · 看完自动标记，追番列表" }
        if let e = bgm.userError { return e }
        return "未连接 · 同步观看进度、显示评分"
    }
}

/// Connect (guide + token field) or, when connected, the account, its sync line and the 追番 list.
struct ArohaBangumiSheet: View {
    let app: AppModel
    let close: () -> Void
    @State private var bgm = ArohaBangumi.shared
    @State private var token = ""
    @State private var saving = false
    @State private var error: String?
    @State private var checked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("连接 Bangumi").font(.title2.weight(.semibold))
                Spacer()
                Button("完成", action: close).keyboardShortcut(.defaultAction)
            }
            .padding(20)
            Divider()
            if bgm.connected {
                Label("已连接", systemImage: "checkmark.circle.fill").foregroundStyle(Palette.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if bgm.checking || (!checked && bgm.token != nil) {
                ProgressView("正在连接 Bangumi…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                guide
            }
        }
        .frame(width: 600, height: 560)
        // Connected: nothing more to do here.
        .onChange(of: bgm.connected) { _, on in if on { close() } }
        .task {
            if bgm.user == nil, bgm.token != nil { await bgm.refreshUser() }
            checked = true
        }
    }

    private var guide: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("连接后：看完一集（播放到 90%）会自动在 Bangumi 标记「看过」；详情页显示 Bangumi 评分和你的进度；这里能看到你的「在看」列表，点一下直接打开媒体库里的那部剧。")
                    .foregroundStyle(.secondary)
                step(1, "打开 Bangumi 的令牌页面并登录", detail: "就是你平时用的 bgm.tv 账号。") {
                    Button("打开 next.bgm.tv/demo/access-token") {
                        NSWorkspace.shared.open(URL(string: "https://next.bgm.tv/demo/access-token")!)
                    }
                }
                step(2, "点「创建令牌」", detail: "名称随便写，例如 Aroha；有效期选最长（365 天）。") { EmptyView() }
                step(3, "复制生成的令牌", detail: "一串很长的字母和数字，只显示一次，复制下来。") { EmptyView() }
                step(4, "粘贴到这里，点「连接」", detail: "令牌只保存在本机（权限 600 的文件），不会上传到别处。") {
                    HStack {
                        SecureField("粘贴令牌", text: $token)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(connect)
                        Button("粘贴") { token = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? token }
                        Button(action: connect) {
                            if saving { ProgressView().controlSize(.small) } else { Text("连接") }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(token.trimmingCharacters(in: .whitespaces).isEmpty || saving)
                    }
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            .padding(20)
        }
    }

    private func step<Extra: View>(_ n: Int, _ title: String, detail: String, @ViewBuilder extra: () -> Extra) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)")
                .font(.headline)
                .frame(width: 26, height: 26)
                .background(Color.accentColor.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary)
                extra()
            }
        }
    }

    private func connect() {
        let t = token
        saving = true
        error = nil
        Task {
            error = await bgm.updateToken(t)
            saving = false
            if error == nil { token = "" }
        }
    }
}

// MARK: Detail page

struct ArohaDetailRouteKey: EnvironmentKey { nonisolated(unsafe) static let defaultValue: RouteMediaDetail? = nil }
extension EnvironmentValues {
    var arohaDetailRoute: RouteMediaDetail? {
        get { self[ArohaDetailRouteKey.self] }
        set { self[ArohaDetailRouteKey.self] = newValue }
    }
}

/// The Bangumi line on a show's detail page: score, rank and the user's progress for the selected season.
struct ArohaBangumiLine: View {
    let state: MediaDetailUiState
    let hero: DetailHeroUi
    @Environment(\.arohaDetailRoute) private var route
    @State private var info: ArohaBangumi.SeriesInfo?

    var body: some View {
        // Never empty (an empty view runs no task): a zero-height placeholder until the line has something.
        ZStack(alignment: .leading) {
            Color.clear.frame(width: 0, height: 0)
            if let info {
                Button {
                    NSWorkspace.shared.open(URL(string: "https://bgm.tv/subject/\(info.subject)")!)
                } label: {
                    HStack(spacing: 6) {
                        Text("bgm").font(.caption2.weight(.heavy)).padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Color(red: 0.94, green: 0.57, blue: 0.6), in: RoundedRectangle(cornerRadius: 3))
                            .foregroundStyle(.white)
                        if let s = info.score, s > 0 { Text(String(format: "%.1f", s)).fontWeight(.semibold) }
                        if let r = info.rank, r > 0 { Text("#\(r)").foregroundStyle(.secondary) }
                        if let w = info.watched {
                            Text("·").foregroundStyle(.secondary)
                            Text(info.eps > 0 ? "\(info.status ?? "进度") \(w)/\(info.eps)" : "\(info.status ?? "进度") \(w)")
                        } else if info.eps > 0 {
                            Text("· 共 \(info.eps) 话").foregroundStyle(.secondary)
                        }
                    }
                    .font(.subheadline)
                }
                .buttonStyle(.plain)
                .help("在 Bangumi 打开")
                .accessibilityIdentifier("detail.bangumi")
            }
        }
        .task(id: key) { await load() }
    }

    private var season: Int {
        guard state.seasons.indices.contains(Int(state.selectedSeason)) else { return 1 }
        let t = state.seasons[Int(state.selectedSeason)].title
        if let n = Int(t.filter(\.isASCII).filter(\.isNumber)) { return n }
        let cn: [Character: Int] = ["一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9, "十": 10]
        return t.compactMap { cn[$0] }.first ?? 1
    }

    private var seasonId: String? {
        state.seasons.indices.contains(Int(state.selectedSeason)) ? state.seasons[Int(state.selectedSeason)].id : nil
    }

    private var key: String { "\(route?.itemId ?? "")#\(seasonId ?? "-")" }

    private func load() async {
        guard let route else { info = nil; return }
        let year = hero.metadata.lazy.compactMap { Int($0.prefix(4)) }.first { $0 > 1900 && $0 < 2100 }
        guard let meta = await ArohaEmby.item(route.itemId) else { info = nil; return }
        // A show's page, or an episode's or season's (then its series is the one matched on Bangumi).
        let seriesId: String, name: String, bangumi: String?, original: String?
        switch meta.type {
        case "Series":
            seriesId = route.itemId; name = hero.title; bangumi = meta.bangumi; original = meta.original
        case "Season", "Episode":
            guard let sid = meta.seriesId else { info = nil; return }
            let series = await ArohaEmby.item(sid)
            seriesId = sid; name = meta.seriesName ?? hero.title; bangumi = series?.bangumi; original = series?.original
        default:
            info = nil; return
        }
        // The selected season tab's own index from Emby (tab titles are often names, "幼女战记Ⅱ"); its title as a fallback.
        var season = meta.season ?? 1
        if let seasonId {
            if let n = await ArohaEmby.item(seasonId)?.season { season = n } else { season = self.season }
        }
        let result = await ArohaBangumi.shared.info(seriesId: seriesId, series: name, original: original,
                                              season: season, year: year, bangumiId: bangumi)
        guard !Task.isCancelled else { return }
        info = result
    }
}
#endif

#if os(macOS)
// MARK: - ArohaModules.swift

/// Aroha's own pages in the window's detail column (追番, 模块), over the route stack until a sidebar row or a
/// navigation picks something else.
@MainActor @Observable
final class ArohaShell {
    static let shared = ArohaShell()
    enum Page: Hashable { case watching, modules }
    var page: Page?
}

/// The modules: everything beyond browsing and playing the library, each switched on or off as a whole. Off, a module
/// leaves no button, row or page behind.
enum ArohaModule: String, CaseIterable, Identifiable {
    case quality, moreFilters, danmaku, danmakuSimplified, bangumi, preinterp, watchTogether, downloads

    var id: String { rawValue }

    var title: String {
        switch self {
        case .quality: "画质增强"
        case .moreFilters: "更多滤镜"
        case .danmaku: "弹弹play 弹幕"
        case .danmakuSimplified: "弹幕繁转简"
        case .bangumi: "Bangumi 追番"
        case .preinterp: "离线预补帧"
        case .watchTogether: "一起看"
        case .downloads: "离线下载"
        }
    }

    var summary: String {
        switch self {
        case .quality: "按片源和这台 Mac 的性能自动选超分与修复配方，可补帧到屏幕刷新率"
        case .moreFilters: "在画质面板的滤镜里加入油画、赛璐璐等风格化滤镜；更多风格还在研究中"
        case .danmaku: "自动匹配剧集并加载弹幕，支持避让字幕与手动搜索"
        case .danmakuSimplified: "把繁体弹幕即时转换成简体，开关立即生效，不用重新加载"
        case .bangumi: "看完自动在 Bangumi 标记，详情页显示评分和进度，追番列表直达媒体库"
        case .preinterp: "提前对选定动画单集用苹果系统补帧离线处理并缓存，播放时零卡顿低发热"
        case .watchTogether: "和朋友同步播放同一部片"
        case .downloads: "把剧集下载到本机离线看"
        }
    }

    var hasSettings: Bool { self != .danmakuSimplified }

    var symbol: String {
        switch self {
        case .quality: "sparkles.tv"
        case .moreFilters: "camera.filters"
        case .danmaku: "text.bubble"
        case .danmakuSimplified: "character.textbox.zh"
        case .bangumi: "star.square.on.square"
        case .preinterp: "film.stack"
        case .watchTogether: "person.2"
        case .downloads: "arrow.down.circle"
        }
    }

    var tint: Color {
        switch self {
        case .quality: Color(red: 0.30, green: 0.64, blue: 1.0)
        case .moreFilters: Color(red: 0.95, green: 0.62, blue: 0.30)
        case .danmaku: Color(red: 0.36, green: 0.80, blue: 0.86)
        case .danmakuSimplified: Color(red: 0.40, green: 0.74, blue: 0.80)
        case .bangumi: Color(red: 0.96, green: 0.52, blue: 0.62)
        case .preinterp: Color(red: 0.35, green: 0.72, blue: 0.96)
        case .watchTogether: Color(red: 0.62, green: 0.52, blue: 0.98)
        case .downloads: Color(red: 0.45, green: 0.78, blue: 0.52)
        }
    }

    private var key: String { "aroha.module.\(rawValue)" }
    private var defaultOn: Bool { self == .quality || self == .danmaku || self == .bangumi }

    @MainActor var isOn: Bool {
        get {
            _ = ArohaModuleState.shared.version
            return UserDefaults.standard.object(forKey: key) as? Bool ?? defaultOn
        }
        nonmutating set {
            UserDefaults.standard.set(newValue, forKey: key)
            ArohaModuleState.shared.version += 1
            if self == .danmakuSimplified { ArohaDanmaku.shared.refreshConversion() }
            if self == .moreFilters { ArohaPlayback.shared.choicesChanged() }
        }
    }
}

/// Bumped on every switch, so views reading `ArohaModule.isOn` redraw.
@MainActor @Observable
final class ArohaModuleState {
    static let shared = ArohaModuleState()
    var version = 0
}

// MARK: Page host

/// The detail column while one of Aroha's pages is up.
struct ArohaPageHost: View {
    let app: AppModel
    let page: ArohaShell.Page

    var body: some View {
        switch page {
        case .watching: ArohaWatchingPage(app: app)
        case .modules: ArohaModulesPage(app: app)
        }
    }
}

// MARK: Modules page

struct ArohaModulesPage: View {
    let app: AppModel
    @State private var modules = ArohaModuleState.shared
    @State private var tab = 0
    @State private var searchText = ""
    @State private var discoverCategory = "全部"
    @State private var bangumiSheet = false
    @State private var configuring: ArohaModule?
    @State private var inspectingDiscover: ArohaDiscoverModule?

    private static let gridColumns = [
        GridItem(.adaptive(minimum: 268, maximum: 380), spacing: 12, alignment: .top)
    ]

    private static let discoverCategories = ["全部", "字幕与弹幕", "AI 与学习", "终端与联动"]

    var body: some View {
        let _ = modules.version
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerBar

                if tab == 0 {
                    installedGrid(query: query)
                } else {
                    discoverContent(query: query)
                }
            }
            .frame(maxWidth: 1120, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(Palette.background)
        .navigationTitle("模块")
        .sheet(isPresented: $bangumiSheet) {
            ArohaBangumiSheet(app: app, close: { bangumiSheet = false })
        }
        .sheet(item: $configuring) { mod in
            ArohaModuleConfigSheet(
                app: app,
                module: mod,
                openBangumiConnect: {
                    configuring = nil
                    bangumiSheet = true
                },
                close: { configuring = nil }
            )
        }
        .sheet(item: $inspectingDiscover) { item in
            ArohaDiscoverDetailSheet(item: item) { inspectingDiscover = nil }
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 14) {
            Text("模块")
                .font(.title.weight(.bold))
                .foregroundStyle(Palette.onBackground)

            ArohaSegments(
                items: ["已安装 · \(ArohaModule.allCases.count)", "发现"],
                selection: $tab
            )

            Spacer(minLength: 12)

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.onSurfaceVariant)
                TextField("搜索模块…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .accessibilityIdentifier("modules.search.field")
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.onSurfaceVariant)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(width: 210, height: 30)
            .background(Palette.surfaceContainer, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.outline, lineWidth: 1))
        }
    }

    @ViewBuilder
    private func installedGrid(query: String) -> some View {
        let items = ArohaModule.allCases.filter { m in
            guard !query.isEmpty else { return true }
            return "\(m.title) \(m.summary) 内置".lowercased().contains(query)
        }
        if items.isEmpty {
            emptySearchState
        } else {
            LazyVGrid(columns: Self.gridColumns, spacing: 12) {
                ForEach(items) { m in
                    ArohaModuleCard(
                        module: m,
                        isOn: Binding(get: { m.isOn }, set: { m.isOn = $0 }),
                        onConfigure: { configuring = m }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func discoverContent(query: String) -> some View {
        let items = ArohaDiscoverModule.all.filter { item in
            if discoverCategory != "全部" && item.category != discoverCategory { return false }
            guard !query.isEmpty else { return true }
            return "\(item.name) \(item.category) \(item.summary)".lowercased().contains(query)
        }

        HStack(spacing: 6) {
            ForEach(Self.discoverCategories, id: \.self) { cat in
                let selected = discoverCategory == cat
                Button { discoverCategory = cat } label: {
                    Text(cat)
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Palette.onBackground : Palette.onSurfaceVariant)
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background(
                            selected ? Palette.onBackground.opacity(0.08) : Palette.surfaceContainer,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().strokeBorder(selected ? Palette.onBackground.opacity(0.22) : Palette.outline, lineWidth: 1)
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }

        if items.isEmpty {
            emptySearchState
        } else {
            LazyVGrid(columns: Self.gridColumns, spacing: 12) {
                ForEach(items) { item in
                    ArohaDiscoverCard(item: item) {
                        inspectingDiscover = item
                    }
                }
            }
        }
    }

    private var emptySearchState: some View {
        VStack(spacing: 8) {
            Text("没有找到匹配「\(searchText)」的模块")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.onSurfaceVariant)
            ArohaPill("清除搜索") { searchText = "" }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .background(Palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.outline, lineWidth: 1))
    }
}

private struct ArohaModuleCard: View {
    let module: ArohaModule
    @Binding var isOn: Bool
    let onConfigure: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: module.symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(isOn ? Palette.onBackground : Palette.onSurfaceVariant)
                    .frame(width: 36, height: 36)
                    .background(Palette.onBackground.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(module.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Palette.onBackground)
                        .lineLimit(1)
                    Text("内置")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.onSurfaceVariant)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Toggle("", isOn: $isOn)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .accessibilityIdentifier("modules.\(module.rawValue).toggle")
            }

            Text(module.summary)
                .font(.system(size: 12))
                .lineSpacing(2)
                .foregroundStyle(Palette.onSurfaceVariant)
                .lineLimit(2, reservesSpace: true)

            HStack {
                Text(isOn ? "已启用" : "已关闭")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isOn ? Palette.onBackground : Palette.onSurfaceVariant)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Palette.onBackground.opacity(isOn ? 0.07 : 0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Spacer()
                ArohaPill("配置", action: onConfigure)
            }
        }
        .padding(14)
        .background(Palette.surfaceContainer, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(hovering ? Palette.onBackground.opacity(0.22) : Palette.outline, lineWidth: 1)
        )
        .animation(.easeOut(duration: 0.14), value: hovering)
        .onHover { hovering = $0 }
    }
}

private struct ArohaDiscoverModule: Identifiable, Hashable {
    let id: String
    let name: String
    let category: String
    let summary: String
    let detailNote: String
    let symbol: String

    static let all: [ArohaDiscoverModule] = [
        ArohaDiscoverModule(
            id: "one-match-hub",
            name: "番剧唯一身份中枢",
            category: "AI 与学习",
            summary: "轻量小模型与规则索引一次对齐 Emby、Bangumi、弹幕与字幕，整季缓存免重复匹配。",
            detailNote: "本地确定性规则优先，复杂长副标题季仅在首次打开时由低延迟小模型兜底一次并整季落盘缓存，后续 Bangumi 打卡、弹弹play 弹幕与 Kitsunekko 日语字幕共享同一张身份卡。",
            symbol: "link.circle"
        ),
        ArohaDiscoverModule(
            id: "subtitle-hunter",
            name: "字幕猎手 & Kitsunekko",
            category: "字幕与弹幕",
            summary: "自动搜中文字幕并抓取 kitsunekko.net 日语原声轨，合成双语直接注入字幕菜单。",
            detailNote: "不在播放控制栏堆砌多余按钮；抓取并合成好的双语轨直接挂载到原生字幕菜单中，可随时调节主副字号与位置。",
            symbol: "captions.bubble"
        ),
        ArohaDiscoverModule(
            id: "nico-danmaku",
            name: "NicoNico 弹幕与翻译",
            category: "字幕与弹幕",
            summary: "接入自研 nico-danmaku-api 拉取日本本土弹幕，可选小模型实时翻译高频梗。",
            detailNote: "直接复用「番剧唯一身份中枢」的日文/罗马音标题向服务端拉取 NicoNico 弹幕，与弹弹play 弹幕共享避让字幕与过滤规则。",
            symbol: "bubble.left.and.text.bubble.right"
        ),
        ArohaDiscoverModule(
            id: "jp-study-asr",
            name: "生肉日语学习 & ASR",
            category: "AI 与学习",
            summary: "「刚才那句」5 秒回放语法精讲，以及接入 ASR 为无字幕生肉自动听写对齐字幕。",
            detailNote: "仅在暂停或触发快捷键时浮出当前句原文、假名注音与词义解释，不打断正常追番视听流。",
            symbol: "character.book.closed.ja"
        ),
        ArohaDiscoverModule(
            id: "hakimi-companion",
            name: "哈基米陪看",
            category: "AI 与学习",
            summary: "连接哈基米在角落轻气泡陪看吐槽，严格锁死当前时间戳防剧透，不抢 GPU。",
            detailNote: "仅向陪伴 Agent 传入当前时间点之前的台词与弹幕摘要，严禁提前读取后续剧情，并可协助诊断掉帧或画质档位。",
            symbol: "pawprint"
        ),
        ArohaDiscoverModule(
            id: "cli-mcp",
            name: "CLI 与 MCP 控制面",
            category: "终端与联动",
            summary: "提供 aroha play / top / doctor 终端诊断仪，以及标准 MCP 接口供外部 Agent 调参。",
            detailNote: "通过本地 IPC 暴露帧耗时、热状态、当前配方切换与 A/B 截帧对比，方便终端玩家与自动化脚本精准调度。",
            symbol: "terminal"
        ),
        ArohaDiscoverModule(
            id: "terminal-inline",
            name: "终端内嵌画面",
            category: "终端与联动",
            summary: "在终端运行 aroha --inline，以原生 Metal 无边框悬浮层贴在终端窗口内播放。",
            detailNote: "复用同一套 mpv 与 VideoToolbox 渲染管线，让终端工作流无需切出窗口即可画中画式内嵌播番。",
            symbol: "macwindow.on.rectangle"
        ),
        ArohaDiscoverModule(
            id: "ani-rss",
            name: "ANI-RSS 联动",
            category: "终端与联动",
            summary: "对接外部 ANI-RSS 自动追番订阅，新集入库后秒级刷新 Emby 缓存与追番进度。",
            detailNote: "订阅更新后自动预热本地媒体库索引与 Bangumi 映射关系，打开首页追番栏即可零等待续播。",
            symbol: "dot.radiowaves.up.forward"
        ),
    ]
}

private struct ArohaDiscoverCard: View {
    let item: ArohaDiscoverModule
    let onInspect: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: item.symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .frame(width: 36, height: 36)
                    .background(Palette.onBackground.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Palette.onBackground)
                        .lineLimit(1)
                    Text("Aroha · \(item.category)")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.onSurfaceVariant)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)
            }

            Text(item.summary)
                .font(.system(size: 12))
                .lineSpacing(2)
                .foregroundStyle(Palette.onSurfaceVariant)
                .lineLimit(2, reservesSpace: true)

            HStack {
                Text("规划中")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Palette.onBackground.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Spacer()
                ArohaPill("详情", action: onInspect)
            }
        }
        .padding(14)
        .background(Palette.surfaceContainer, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(hovering ? Palette.onBackground.opacity(0.22) : Palette.outline, lineWidth: 1)
        )
        .animation(.easeOut(duration: 0.14), value: hovering)
        .onHover { hovering = $0 }
    }
}

private struct ArohaDiscoverDetailSheet: View {
    let item: ArohaDiscoverModule
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: item.symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Palette.onBackground)
                    .frame(width: 36, height: 36)
                    .background(Palette.onBackground.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.title3.weight(.semibold))
                    Text("Aroha · \(item.category) · 规划中")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.onSurfaceVariant)
                }
                Spacer()
                Button("完成", action: close).keyboardShortcut(.defaultAction)
            }
            .padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("能力简介")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(item.summary)
                            .font(.system(size: 12.5))
                            .lineSpacing(3)
                            .foregroundStyle(Palette.onBackground)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Palette.surfaceContainer, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.outline, lineWidth: 1))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("接入设计")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(item.detailNote)
                            .font(.system(size: 12.5))
                            .lineSpacing(3)
                            .foregroundStyle(Palette.onSurfaceVariant)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Palette.surfaceContainer, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.outline, lineWidth: 1))
                }
                .padding(20)
            }
        }
        .frame(width: 460, height: 340)
        .background(Palette.background)
    }
}

private struct ArohaModuleConfigSheet: View {
    let app: AppModel
    let module: ArohaModule
    let openBangumiConnect: () -> Void
    let close: () -> Void

    @State private var modules = ArohaModuleState.shared
    @State private var player = ArohaPlayerState.shared
    @State private var dm = ArohaDanmaku.shared
    @State private var bgm = ArohaBangumi.shared
    @State private var pre = ArohaPreInterp.shared
    @AppStorage("aroha.home.showWatching") private var showWatchingOnHome = true
    @AppStorage("aroha.dm.hideTop") private var dmHideTop = false
    @AppStorage("aroha.dm.hideBottom") private var dmHideBottom = false
    @AppStorage("aroha.dm.hideColored") private var dmHideColored = false
    @State private var hubSettings: SettingsStoreModel<any SettingsPageStore, SettingsPageUiState>?

    init(app: AppModel, module: ArohaModule, openBangumiConnect: @escaping () -> Void, close: @escaping () -> Void) {
        self.app = app
        self.module = module
        self.openBangumiConnect = openBangumiConnect
        self.close = close
        let needsHub = module == .watchTogether || module == .downloads
        _hubSettings = State(initialValue: needsHub ? SettingsStoreModel.owned(
            create: { app.session.settings.page(id: .hub, arg: nil) },
            flow: { $0.state },
            release: { $0.release() }
        ) : nil)
    }

    var body: some View {
        let _ = modules.version
        let onBinding = Binding(get: { module.isOn }, set: { module.isOn = $0 })
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: module.symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Palette.onBackground)
                    .frame(width: 34, height: 34)
                    .background(Palette.onBackground.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(module.title).font(.title3.weight(.semibold))
                    Text(module.isOn ? "已开启" : "已关闭")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.onSurfaceVariant)
                }
                Spacer()
                Button("完成", action: close).keyboardShortcut(.defaultAction)
            }
            .padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("启用\(module.title)").font(.system(size: 13.5, weight: .semibold))
                            Text("关闭后不占界面、不耗性能")
                                .font(.system(size: 12)).foregroundStyle(Palette.onSurfaceVariant)
                        }
                        Spacer()
                        Toggle("", isOn: onBinding).toggleStyle(.switch).labelsHidden()
                    }
                    .padding(14)
                    .background(Palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.outline, lineWidth: 1))

                    detailSection
                }
                .padding(20)
            }
        }
        .frame(width: 480, height: 460)
        .background(Palette.background)
        .modifier(DownloadLocationOverlay(model: module == .downloads ? app.session.downloadLocation : nil))
        .modifier(OptionalSettingsEventsModifier(app: app, model: hubSettings))
        .task { await hubSettings?.state.observe() }
        .onDisappear {
            hubSettings?.release()
            hubSettings = nil
        }
    }

    @ViewBuilder
    private var detailSection: some View {
        switch module {
        case .quality:
            configCard(title: "画面增强与补帧", note: "1080p 片源自动匹配修复配方并开启 2× 48fps 低功耗补帧；4K / HDR 原片自动原画直通。") {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("默认画面配方").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.onSurfaceVariant)
                        Picker("", selection: $player.tier) {
                            Text("自动（推荐）").tag("auto")
                            ForEach(ArohaRecipes.all.filter { $0.id != "restore-vl" }, id: \.id) { r in
                                Text(r.label).tag(r.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("VideoToolbox 补帧").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.onSurfaceVariant)
                        Picker("", selection: Binding(
                            get: { !player.interpolation ? 0 : player.interpToDisplay ? 2 : 1 },
                            set: { player.interpolation = $0 != 0; player.interpToDisplay = $0 == 2 }
                        )) {
                            Text("关闭 24fps").tag(0)
                            Text("双倍 48fps").tag(1)
                            Text("跟随屏幕").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    Toggle("播放时默认显示性能信息", isOn: $player.debugHud)
                        .font(.system(size: 12.5))
                }
            }
        case .danmaku:
            configCard(title: "弹弹play 弹幕", note: "自动匹配当前剧集并加载弹幕，底部自动留出字幕空间。") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("打开视频时默认显示弹幕", isOn: $dm.enabled)
                        .font(.system(size: 12.5))
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("默认过滤").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.onSurfaceVariant)
                        Toggle("隐藏顶部弹幕", isOn: $dmHideTop)
                            .font(.system(size: 12.5))
                        Toggle("隐藏底部弹幕", isOn: $dmHideBottom)
                            .font(.system(size: 12.5))
                        Toggle("隐藏彩色弹幕", isOn: $dmHideColored)
                            .font(.system(size: 12.5))
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("弹幕不透明度").font(.system(size: 12)).foregroundStyle(Palette.onSurfaceVariant)
                            Spacer()
                            Text("\(Int((dm.opacity * 100).rounded()))%").font(.system(size: 12).monospacedDigit())
                        }
                        Slider(value: $dm.opacity, in: 0.2...1.0, step: 0.05)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("显示区域").font(.system(size: 12)).foregroundStyle(Palette.onSurfaceVariant)
                        Picker("", selection: $dm.area) {
                            Text("顶部 1/4").tag(0.25)
                            Text("半屏 1/2").tag(0.5)
                            Text("3/4 屏").tag(0.75)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                }
            }
        case .bangumi:
            configCard(title: "Bangumi 追番同步", note: "令牌只保存在本机（0600 权限），播放至 90% 时自动在 Bangumi 标记「看过」。") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("在首页显示追番栏", isOn: $showWatchingOnHome)
                        .font(.system(size: 12.5))
                    Divider()
                    HStack {
                        if bgm.connected {
                            Text("已连接：\(bgm.nickname ?? bgm.user ?? "")")
                                .font(.system(size: 13, weight: .medium))
                            Spacer()
                            ArohaPill("打开主页") {
                                if let u = bgm.user, let url = URL(string: "https://bgm.tv/user/\(u)") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            Button("断开", role: .destructive) { bgm.disconnect() }
                        } else {
                            Text("尚未连接 Bangumi 账号")
                                .font(.system(size: 12.5))
                                .foregroundStyle(Palette.onSurfaceVariant)
                            Spacer()
                            Button("连接 Bangumi（查看引导）…", action: openBangumiConnect)
                                .buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
        case .preinterp:
            configCard(title: "离线预补帧缓存", note: "开启后在剧集卡片上可一键离线生成 VideoToolbox 补帧副本；播放时直接读取本地成品，不占用实时 GPU。") {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("目标帧率").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.onSurfaceVariant)
                        Picker("", selection: $pre.targetFps) {
                            Text("48 fps").tag(48)
                            Text("60 fps").tag(60)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("最大缓存上限").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.onSurfaceVariant)
                        Picker("", selection: $pre.maxCacheGB) {
                            Text("10 GB").tag(10.0)
                            Text("15 GB").tag(15.0)
                            Text("30 GB").tag(30.0)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    Divider()
                    HStack {
                        let used = ByteCountFormatter.string(fromByteCount: pre.totalBytes, countStyle: .file)
                        Text("已缓存：\(used) · \(pre.entries.count) 集")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Palette.onSurfaceVariant)
                        Spacer()
                        Button("清空缓存", role: .destructive) { pre.clearAll() }
                            .controlSize(.small)
                            .disabled(pre.entries.isEmpty && pre.totalBytes == 0)
                    }
                    if !pre.entries.isEmpty {
                        ArohaListBox {
                            ForEach(Array(pre.entries.enumerated()), id: \.element.id) { idx, entry in
                                if idx > 0 { ArohaHairline() }
                                preinterpRow(entry)
                            }
                        }
                    }
                }
            }
        case .watchTogether:
            configCard(title: "一起看中继服务器", note: "同步房间通过中继服务器协调进度与暂停状态；留空则使用公共默认中继。") {
                if let hubSettings,
                   let relayRow = hubSettings.state.state.groups.flatMap(\.rows).first(where: { $0.id == "watch_together_relay" }) {
                    ArohaListBox {
                        SettingRowView(app: app, row: relayRow, store: hubSettings.store)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        case .moreFilters:
            configCard(title: "风格化滤镜", note: "开启后，播放时画质面板的「滤镜」里会多出风格化选项：油画（笔触化，较吃 GPU）、赛璐璐（色阶分层加描边）。更多风格（素描、水彩、像素、CRT 等）还在检索评估，之后会陆续加入。") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(ArohaFilters.all.filter(\.style), id: \.id) { f in
                        HStack(spacing: 8) {
                            Text(f.label).font(.system(size: 12, weight: .medium))
                            Text(f.note).font(.system(size: 11.5)).foregroundStyle(Palette.onSurfaceVariant)
                        }
                    }
                }
            }
        case .danmakuSimplified:
            configCard(title: "弹幕繁转简", note: "开启后，已加载和之后加载的繁体弹幕都会转换成简体；关闭即恢复原文。") { EmptyView() }
        case .downloads:
            configCard(title: "离线下载设置", note: "管理离线缓存目录与自动清理规则；关闭模块后不再占用侧栏或首页。") {
                VStack(alignment: .leading, spacing: 10) {
                    if let locationModel = app.session.downloadLocation {
                        ArohaListBox {
                            DownloadLocationRow(model: locationModel, id: "modules.downloads.location")
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                        }
                    }
                    if let hubSettings {
                        let dlRows = hubSettings.state.state.groups.flatMap(\.rows).filter {
                            $0.id == "download_on_wifi_only" || $0.id == "auto_remove_watched_downloads"
                        }
                        if !dlRows.isEmpty {
                            ArohaListBox {
                                ForEach(Array(dlRows.enumerated()), id: \.element.id) { idx, row in
                                    if idx > 0 { ArohaHairline() }
                                    SettingRowView(app: app, row: row, store: hubSettings.store)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func preinterpRow(_ entry: ArohaPreInterp.CachedEntry) -> some View {
        let jobState = pre.state(for: entry.id)
        let sizeText = ByteCountFormatter.string(fromByteCount: entry.byteSize, countStyle: .file)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                    Text("\(entry.episodeLabel) · \(entry.targetFps) fps · \(sizeText)")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.onSurfaceVariant)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                switch jobState {
                case .queued, .working:
                    Button("取消") { pre.cancel(key: entry.id) }
                        .controlSize(.mini)
                case .ready, .idle, .failed:
                    Button("删除", role: .destructive) { pre.remove(key: entry.id) }
                        .controlSize(.mini)
                }
            }
            if case .working(let progress, let stage) = jobState {
                HStack(spacing: 8) {
                    ProgressView(value: progress)
                        .controlSize(.small)
                    Text("\(stage) \(Int((progress * 100).rounded()))%")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Palette.onSurfaceVariant)
                }
            } else if case .queued = jobState {
                Text("排队等待处理…")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.onSurfaceVariant)
            } else if case .failed(let message) = jobState {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.error)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func configCard<Extra: View>(title: String, note: String, @ViewBuilder extra: () -> Extra) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 13.5, weight: .semibold))
            Text(note).font(.system(size: 12)).lineSpacing(2.5).foregroundStyle(Palette.onSurfaceVariant)
            extra()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Palette.surfaceContainer, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.outline, lineWidth: 1))
    }
}

private struct OptionalSettingsEventsModifier: ViewModifier {
    let app: AppModel
    let model: SettingsStoreModel<any SettingsPageStore, SettingsPageUiState>?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let model {
            content.modifier(SettingsEvents(app: app, events: model.store.events, store: model.store))
        } else {
            content
        }
    }
}

/// Magpie-style pieces: the segmented pill, the bordered list box, its hairlines, the outlined pill button.
struct ArohaSegments: View {
    let items: [String]
    @Binding var selection: Int
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, title in
                Button { withAnimation(.snappy(duration: 0.22)) { selection = i } } label: {
                    Text(title)
                        .font(.system(size: 12.5, weight: selection == i ? .semibold : .medium))
                        .foregroundStyle(selection == i ? Palette.onBackground : Palette.onSurfaceVariant)
                        .padding(.horizontal, 13)
                        .frame(height: 26)
                        .background {
                            if selection == i {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Palette.surfaceContainer)
                                    .shadow(color: .black.opacity(0.09), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "seg", in: ns)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Palette.onBackground.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct ArohaListBox<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(Palette.surfaceContainer)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.outline, lineWidth: 1))
    }
}

struct ArohaHairline: View {
    var body: some View { Rectangle().fill(Palette.outline.opacity(0.7)).frame(height: 1) }
}

struct ArohaPill: View {
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12).frame(height: 26)
                .overlay(Capsule().strokeBorder(Palette.outline, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: Sidebar pieces

/// A sidebar row for one of Aroha's pages, drawn selected while it is up.
struct ArohaSidebarPageRow: View {
    let title: String
    let symbol: String
    let page: ArohaShell.Page
    @State private var shell = ArohaShell.shared

    var body: some View {
        let selected = shell.page == page
        Button { shell.page = page } label: {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listItemTint(Palette.onBackground)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(selected ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor) : .clear)
                .padding(.horizontal, 10)
        )
        .accessibilityIdentifier(page == .watching ? "nav.aroha.watching" : "nav.aroha.modules")
    }
}

/// The sidebar's head: the mark and the name.
struct ArohaSidebarBrand: View {
    var body: some View {
        HStack(spacing: 9) {
            Image("logo.plezy")
                .resizable()
                .frame(width: 26, height: 26)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text("Aroha").font(.system(size: 17, weight: .bold, design: .rounded))
            Spacer()
        }
        .padding(.leading, 18)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .accessibilityHidden(true)
        // The library index for 追番, built ahead so the page opens with every card already matched.
        .task {
            guard ArohaModule.bangumi.isOn, ArohaBangumi.shared.token != nil else { return }
            async let a: Void = ArohaEmbyIndex.shared.refresh()
            async let b: Void = ArohaBangumi.shared.loadWatching()
            _ = await (a, b)
        }
    }
}

/// A library's sidebar symbol from its name where the name says what it holds (番, 电影, 纪录 …), else its kind's.
enum ArohaLibrarySymbol {
    static func of(_ title: String, fallback: String) -> String {
        if title.contains("番") || title.contains("漫") || title.contains("动画") { return title.contains("电影") ? "film.stack" : "sparkles.tv" }
        if title.contains("纪录") { return "globe.asia.australia" }
        if title.contains("综艺") { return "music.mic" }
        if title.contains("短剧") { return "iphone" }
        if title.contains("电影") { return "film" }
        if title.contains("剧") { return "tv" }
        return fallback
    }
}
#endif


#if os(macOS)
// MARK: - ArohaWatching.swift

/// The anime series of the Emby library, fetched in one go per library (the anime libraries by name — 番, 漫, 动画 — else
/// every TV library) and kept on disk, so a Bangumi title finds its series here instead of in a search per title against
/// a server that can take seconds to answer.
@MainActor @Observable
final class ArohaEmbyIndex {
    static let shared = ArohaEmbyIndex()

    struct Entry: Codable, Hashable { let id: String; let name: String; let original: String?; let year: Int? }
    private struct Stored: Codable { let date: Date; let entries: [Entry] }

    private(set) var entries: [Entry] = []
    private(set) var loading = false
    private(set) var failed = false
    private var keys: [String: String] = [:]

    private var url: URL { ArohaFiles.dir.appendingPathComponent("emby_anime_index.json") }

    private init() {
        if let s = try? JSONDecoder().decode(Stored.self, from: Data(contentsOf: url)) { use(s.entries) }
    }

    private var age: TimeInterval {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date).map { -$0.timeIntervalSinceNow } ?? .infinity
    }

    /// A fresh index when the stored one is older than half a day (or `force`).
    func refresh(force: Bool = false) async {
        guard !loading, force || entries.isEmpty || age > 12 * 3600, let (s, token) = ArohaEmby.server() else { return }
        loading = true
        failed = false
        defer { loading = false }
        func get(_ path: String) async -> [[String: Any]]? {
            guard let u = URL(string: s.url + path) else { return nil }
            var r = URLRequest(url: u)
            r.setValue(token, forHTTPHeaderField: "X-Emby-Token")
            for _ in 0..<3 {
                r.timeoutInterval = 30
                if let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
                   let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { return j["Items"] as? [[String: Any]] }
            }
            return nil
        }
        guard let views = await get("/emby/Users/\(s.userId)/Views") else { failed = true; return }
        let anime = views.filter { v in ["番", "漫", "动画", "Anime", "anime"].contains { (v["Name"] as? String ?? "").contains($0) } }
        let pick = anime.isEmpty ? views.filter { ($0["CollectionType"] as? String) == "tvshows" } : anime
        var out: [Entry] = []
        for v in pick {
            guard let id = v["Id"] as? String,
                  let items = await get("/emby/Users/\(s.userId)/Items?ParentId=\(id)&Recursive=true&IncludeItemTypes=Series&Fields=OriginalTitle,ProductionYear&EnableImages=false&EnableUserData=false")
            else { continue }
            out += items.compactMap { i in
                guard let id = i["Id"] as? String, let name = i["Name"] as? String else { return nil }
                return Entry(id: id, name: name, original: i["OriginalTitle"] as? String, year: i["ProductionYear"] as? Int)
            }
        }
        guard !out.isEmpty else { failed = true; return }
        use(out)
        try? JSONEncoder().encode(Stored(date: Date(), entries: out)).write(to: url, options: .atomic)
    }

    private func use(_ list: [Entry]) {
        entries = list
        var k: [String: String] = [:]
        for e in list {
            for n in [e.name, e.original].compactMap({ $0 }) where !n.isEmpty {
                for key in [Self.norm(n), Self.seasonless(n).key] where !key.isEmpty {
                    if k[key] == nil { k[key] = e.id }
                }
            }
        }
        keys = k
    }

    /// A name with its season mark taken out wherever it sits (「无职转生 第三季 ～…～」, "無職転生Ⅲ ～…～"), normalised,
    /// and the season the mark said.
    static func seasonless(_ s: String) -> (key: String, season: Int?) {
        let cn = ["一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9, "十": 10]
        let roman = ["Ⅱ": 2, "Ⅲ": 3, "Ⅳ": 4, "Ⅴ": 5, "Ⅵ": 6]
        var t = s
        var season: Int?
        let patterns: [(String, (String) -> Int?)] = [
            (#"第([一二三四五六七八九十]|\d+)(季|期|部)"#, { Int($0) ?? cn[$0] }),
            (#"(?i)season\s*(\d+)"#, { Int($0) }),
            (#"(?i)(\d+)(?:st|nd|rd|th)\s*season"#, { Int($0) }),
            (#"(Ⅱ|Ⅲ|Ⅳ|Ⅴ|Ⅵ)"#, { roman[$0] }),
        ]
        for (p, f) in patterns {
            guard let re = try? NSRegularExpression(pattern: p),
                  let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
                  let r = Range(m.range(at: 1), in: t), let whole = Range(m.range, in: t) else { continue }
            season = season ?? f(String(t[r]))
            t.removeSubrange(whole)
        }
        return (norm(t), season)
    }

    /// Letters and digits only, lower-cased, full-width folded: 「幼女战记！」and "幼女战记" are one name.
    static func norm(_ s: String) -> String {
        let folded = s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s
        return String(folded.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// The series a Bangumi subject is, and its season: the saved match, else its Chinese or Japanese name (with any
    /// season mark taken off) against the series' names and original titles.
    func match(_ s: ArohaBangumi.Subject) -> (series: String, season: Int)? {
        if let key = ArohaBangumi.shared.loadMap().first(where: { $0.value == s.id })?.key {
            let parts = key.split(separator: "#")
            return (String(parts[0]), parts.count > 1 ? Int(parts[1]) ?? 1 : 1)
        }
        for title in [s.nameCN, s.name] where !title.isEmpty {
            let (base, season) = ArohaBangumi.splitSeason(title)
            for name in [title, base] {
                if let id = keys[Self.norm(name)] {
                    var m = ArohaBangumi.shared.loadMap()
                    m["\(id)#\(season)"] = m["\(id)#\(season)"] ?? s.id
                    ArohaBangumi.shared.saveMap(m)
                    return (id, season)
                }
            }
        }
        for title in [s.nameCN, s.name] where !title.isEmpty {
            let (key, season) = Self.seasonless(title)
            if !key.isEmpty, let id = keys[key] {
                let n = season ?? 1
                var m = ArohaBangumi.shared.loadMap()
                m["\(id)#\(n)"] = m["\(id)#\(n)"] ?? s.id
                ArohaBangumi.shared.saveMap(m)
                return (id, n)
            }
        }
        // A later season under its own long title (无职转生Ⅲ ～…～, 某某 第三季 副标题): the longest series name it starts
        // with; the season then by air date when opened (season 0 = not known yet).
        var best: (key: String, id: String)?
        for title in [s.nameCN, s.name] where !title.isEmpty {
            let n = Self.norm(title)
            for (key, id) in keys where key.count >= 3 && key.count < n.count && n.hasPrefix(key) {
                if key.count > (best?.key.count ?? 0) { best = (key, id) }
            }
        }
        if let best {
            let season = ArohaBangumi.splitSeason(s.nameCN.isEmpty ? s.name : s.nameCN).1
            return (best.id, season > 1 ? season : 0)
        }
        return nil
    }
}

/// 追番: the 在看 list as a page of the window, matching Plezy's clean 2:3 poster grid.
struct ArohaWatchingPage: View {
    let app: AppModel
    @State private var bgm = ArohaBangumi.shared
    @State private var index = ArohaEmbyIndex.shared
    @State private var sheet = false
    @State private var opening: Int?

    private static let gridColumns = [
        GridItem(.adaptive(minimum: 148, maximum: 185), spacing: 18, alignment: .top)
    ]

    var body: some View {
        Group {
            if bgm.user == nil && bgm.token == nil {
                connect
            } else {
                list
            }
        }
        .background(Palette.background)
        .navigationTitle("追番")
        .sheet(isPresented: $sheet) { ArohaBangumiSheet(app: app, close: { sheet = false }) }
        .task(id: bgm.user) {
            guard bgm.token != nil else { return }
            async let a: Void = bgm.loadWatching()
            async let b: Void = index.refresh()
            _ = await (a, b)
        }
    }

    private var connect: some View {
        VStack(spacing: 16) {
            Image(systemName: "star.square.on.square")
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(Palette.onSurfaceVariant)
            Text("连接 Bangumi，在这里看你的追番")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Palette.onBackground)
            Text("看完一集自动在 Bangumi 标记，点一部番直接打开媒体库里的那部剧。")
                .font(.system(size: 13))
                .foregroundStyle(Palette.onSurfaceVariant)
            Button("连接 Bangumi…") { sheet = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("追番")
                        .font(.title.weight(.bold))
                        .foregroundStyle(Palette.onBackground)
                    if !bgm.watching.isEmpty {
                        Text("在看 \(bgm.watching.count) 部")
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.onSurfaceVariant)
                    }
                    Spacer(minLength: 12)
                    if bgm.loadingWatching || index.loading {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(index.loading ? "正在整理媒体库…" : "正在同步…")
                                .font(.system(size: 12))
                                .foregroundStyle(Palette.onSurfaceVariant)
                        }
                    }
                    Button {
                        Task {
                            async let a: Void = bgm.loadWatching()
                            async let b: Void = index.refresh(force: true)
                            _ = await (a, b)
                        }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .disabled(bgm.loadingWatching || index.loading)

                    Menu {
                        Button("在 Bangumi 打开主页") {
                            if let u = bgm.user, let url = URL(string: "https://bgm.tv/user/\(u)") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        Divider()
                        Button("断开", role: .destructive) { bgm.disconnect() }
                    } label: {
                        Label(bgm.nickname ?? bgm.user ?? "Bangumi", systemImage: "person.crop.circle")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .menuStyle(.button)
                    .fixedSize()
                }

                if let e = bgm.watchingError {
                    Label(e, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                } else if index.failed {
                    Label("媒体库暂时连不上，稍后点刷新再试", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }

                if bgm.watching.isEmpty, !bgm.loadingWatching {
                    Text("Bangumi 上还没有「在看」的动画")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.onSurfaceVariant)
                        .padding(.vertical, 40)
                } else {
                    LazyVGrid(columns: Self.gridColumns, spacing: 22) {
                        ForEach(bgm.watching) { s in
                            let hit = index.entries.isEmpty ? nil : index.match(s)
                            let missing = !index.entries.isEmpty && hit == nil
                            ArohaWatchingCard(
                                subject: s,
                                missing: missing,
                                opening: opening == s.id
                            ) {
                                open(s, hit)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 26)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func open(_ s: ArohaBangumi.Subject, _ hit: (series: String, season: Int)?) {
        guard opening == nil, let hit, let server = ArohaEmby.server()?.0.id else { return }
        opening = s.id
        Task {
            // The season to open on: asked of the server once, briefly; past that the series opens on its own pick.
            let date = s.date
            let seasonId = hit.season != 1 ? await withTaskGroup(of: String?.self) { g in
                g.addTask {
                    if hit.season > 1 { return await ArohaEmby.seasonId(series: hit.series, season: hit.season) }
                    guard let date, let found = await ArohaEmby.season(series: hit.series, airDate: date) else { return nil }
                    await MainActor.run {
                        var m = ArohaBangumi.shared.loadMap()
                        m["\(hit.series)#\(found.number)"] = s.id
                        ArohaBangumi.shared.saveMap(m)
                    }
                    return found.id
                }
                g.addTask { try? await Task.sleep(for: .seconds(4)); return nil }
                let first = await g.next() ?? nil
                g.cancelAll()
                return first
            } : nil
            opening = nil
            guard ArohaShell.shared.page == .watching else { return }
            ArohaShell.shared.page = nil
            app.navigator.navigate(route: RouteMediaDetail(serverId: server, itemId: hit.series, initialSeasonId: seasonId, initialEpisodeId: nil, offline: false))
        }
    }
}

private struct ArohaWatchingCard: View {
    let subject: ArohaBangumi.Subject
    let missing: Bool
    let opening: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                ArohaRemoteImage(url: subject.image.flatMap(URL.init(string:)))
                    .aspectRatio(2 / 3, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.outline.opacity(0.6), lineWidth: 1))
                    .overlay {
                        if opening {
                            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.45))
                            ProgressView().controlSize(.small).tint(.white)
                        }
                    }

                Text(subject.display)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.onBackground)
                    .lineLimit(1)

                Text(secondaryLine)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .lineLimit(1)
            }
            .opacity(missing ? 0.45 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(missing)
        .accessibilityIdentifier("bangumi.watching.\(subject.id)")
    }

    private var secondaryLine: String {
        let progress = subject.eps > 0 ? "第 \(subject.watched) / \(subject.eps) 话" : "看到第 \(subject.watched) 话"
        return missing ? "\(progress) · 未入库" : progress
    }
}

/// A cover from the web, kept in bounded memory + disk caches and downsampled off the main thread.
struct ArohaRemoteImage: View {
    let url: URL?
    @State private var image: NSImage?

    init(url: URL?) {
        self.url = url
        _image = State(initialValue: url.flatMap { Self.cached($0) })
    }

    var body: some View {
        ZStack {
            Palette.surfaceContainerHigh
            if let image { Image(nsImage: image).resizable().scaledToFill() }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            if let hit = Self.cached(url) {
                image = hit
            } else {
                image = await Self.load(url)
            }
        }
    }

    private static let memCache: NSCache<NSURL, NSImage> = {
        let c = NSCache<NSURL, NSImage>()
        c.countLimit = 220
        c.totalCostLimit = 64 << 20
        return c
    }()

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 16 << 20, diskCapacity: 256 << 20,
                              directory: ArohaFiles.dir.appendingPathComponent("covers"))
        c.requestCachePolicy = .returnCacheDataElseLoad
        c.timeoutIntervalForRequest = 15
        return URLSession(configuration: c)
    }()

    private static func cached(_ url: URL) -> NSImage? {
        memCache.object(forKey: url as NSURL)
    }

    private nonisolated static func downsampleCG(_ data: Data, maxPixelSize: CGFloat = 360) -> CGImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
    }

    static func load(_ url: URL?) async -> NSImage? {
        guard let url else { return nil }
        if let hit = cached(url) { return hit }
        for attempt in 0..<3 {
            var r = URLRequest(url: url)
            r.setValue(ArohaBangumi.ua, forHTTPHeaderField: "User-Agent")
            if let (d, resp) = try? await session.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 {
                let cg = await Task.detached(priority: .userInitiated) {
                    Self.downsampleCG(d)
                }.value
                let decoded = cg.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) } ?? NSImage(data: d)
                if let decoded {
                    let cost = Int(decoded.size.width * decoded.size.height * 4)
                    memCache.setObject(decoded, forKey: url as NSURL, cost: max(1, cost))
                    return decoded
                }
            }
            try? await Task.sleep(for: .seconds(attempt + 1))
        }
        return nil
    }
}
#endif


#if os(macOS)
/// The sidebar's search field (Infuse's place for it): typing opens Search with the text, results as it goes.
struct ArohaSidebarSearch: View {
    let app: AppModel
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.onSurfaceVariant)
            TextField("搜索", text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                .onChange(of: text) { _, value in push(value, submit: false) }
                .onSubmit { push(text, submit: true) }
                .accessibilityIdentifier("nav.search.field")
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.onSurfaceVariant) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(Palette.onBackground.opacity(focused ? 0.09 : 0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
        // ⌘F lands here.
        .onReceive(NotificationCenter.default.publisher(for: .arohaFocusSearch)) { _ in focused = true }
    }

    private func push(_ value: String, submit: Bool) {
        let q = value.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        ArohaShell.shared.page = nil
        app.session.shell.select(destination: .search)
        // The search screen's store exists once its screen does: set the text after it is up.
        Task { @MainActor in
            for _ in 0..<10 {
                if let store = app.session.search(route: RouteSearch.shared) {
                    store.setQuery(value: q)
                    if submit { store.submit() }
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}

extension Notification.Name {
    static let arohaFocusSearch = Notification.Name("aroha.focusSearch")
}
#endif

#if os(macOS)
/// One sidebar row: the whole width clicks; hover lightens it, a press darkens it, the selected row is sky-tinted with
/// its symbol and name in the accent.
struct ArohaNavRow: View {
    let title: String
    let symbol: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Palette.primary : Palette.onSurfaceVariant)
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Palette.primary : Palette.onBackground)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(ArohaNavRowStyle(selected: selected, hovering: hovering))
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ArohaNavRowStyle: ButtonStyle {
    let selected: Bool
    let hovering: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(fill(pressed: configuration.isPressed))
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.12), value: hovering)
            .animation(.easeOut(duration: 0.15), value: selected)
    }

    private func fill(pressed: Bool) -> Color {
        if selected { return Palette.primary.opacity(pressed ? 0.22 : 0.14) }
        if pressed { return Palette.onBackground.opacity(0.10) }
        return hovering ? Palette.onBackground.opacity(0.05) : .clear
    }
}
#endif
