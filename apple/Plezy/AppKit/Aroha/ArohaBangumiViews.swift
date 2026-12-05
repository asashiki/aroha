#if os(macOS)
import AppKit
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
            sheet = true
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
                Text(bgm.connected ? "Bangumi 追番" : "连接 Bangumi").font(.title2.weight(.semibold))
                Spacer()
                Button("完成", action: close).keyboardShortcut(.defaultAction)
            }
            .padding(20)
            Divider()
            if bgm.connected {
                ArohaWatchingList(app: app, close: close)
            } else if bgm.checking || (!checked && bgm.token != nil) {
                ProgressView("正在连接 Bangumi…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                guide
            }
        }
        .frame(width: 640, height: 560)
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

/// 在看: covers in a grid; a click finds the series in the Emby library and opens its detail page.
struct ArohaWatchingList: View {
    let app: AppModel
    let close: () -> Void
    @State private var bgm = ArohaBangumi.shared
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("\(bgm.nickname ?? bgm.user ?? "") · 在看 \(bgm.watching.count) 部").foregroundStyle(.secondary)
                if bgm.loadingWatching { ProgressView().controlSize(.small) }
                Spacer()
                Button("刷新") { Task { await bgm.loadWatching() } }
                Button("断开") { bgm.disconnect() }
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            if let line = message ?? bgm.lastSync {
                Text(line).font(.callout).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.bottom, 6)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 16)], spacing: 18) {
                    ForEach(bgm.watching) { s in
                        Button { open(s) } label: { cover(s) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("bangumi.watching.\(s.id)")
                    }
                }
                .padding(20)
                if bgm.watching.isEmpty && !bgm.loadingWatching {
                    Text("Bangumi 上没有「在看」的动画").foregroundStyle(.secondary).padding(40)
                }
            }
        }
        .task { if bgm.watching.isEmpty { await bgm.loadWatching() } }
    }

    private func cover(_ s: ArohaBangumi.Subject) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Color.secondary.opacity(0.15)
                if let img = s.image, let url = URL(string: img) {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                }
                if bgm.opening == s.id {
                    Color.black.opacity(0.4)
                    ProgressView().controlSize(.small).tint(.white)
                }
            }
            .aspectRatio(2 / 3, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(s.display).font(.callout.weight(.medium)).lineLimit(2)
            Text(s.eps > 0 ? "看到 \(s.watched) / \(s.eps)" : "看到 \(s.watched)").font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private func open(_ s: ArohaBangumi.Subject) {
        guard bgm.opening == nil else { return }
        bgm.opening = s.id
        message = nil
        Task {
            defer { bgm.opening = nil }
            guard let hit = await bgm.embySeries(for: s), let server = ArohaEmby.server()?.0.id else {
                message = "媒体库里没找到「\(s.display)」"
                return
            }
            close()
            app.navigator.navigate(route: RouteMediaDetail(serverId: server, itemId: hit.series, initialSeasonId: hit.seasonId, initialEpisodeId: nil, offline: false))
        }
    }
}

/// The sidebar's 追番 row (under Settings): the Bangumi sheet, with the 在看 list once connected, the guide before.
struct ArohaWatchingSidebarRow: View {
    let app: AppModel
    @State private var sheet = false

    var body: some View {
        Button { sheet = true } label: {
            Label("追番", systemImage: "play.square.stack")
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("nav.aroha.watching")
        .sheet(isPresented: $sheet) {
            ArohaBangumiSheet(app: app, close: { sheet = false })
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
