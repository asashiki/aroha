import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

private let bangumiPink = Color(red: 0.94, green: 0.57, blue: 0.6)

/// The "bgm" mark.
struct BangumiMark: View {
    var body: some View {
        Text("bgm").font(.caption2.weight(.heavy)).lineLimit(1).fixedSize().padding(.horizontal, 4).padding(.vertical, 1)
            .background(bangumiPink, in: RoundedRectangle(cornerRadius: 3))
            .foregroundStyle(.white)
    }
}

// MARK: Connect sheet

/// Connect (guide + token field) — v1 `ArohaBangumiSheet`.
struct BangumiSheet: View {
    let close: () -> Void
    @State private var bgm = BangumiStore.shared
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
                Label("已连接", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if bgm.checking || (!checked && bgm.token != nil) {
                ProgressView("正在连接 Bangumi…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                guide
            }
        }
        .frame(width: 600, height: 560)
        .onChange(of: bgm.connected) { _, on in if on { close() } }
        .task {
            bgm.loadFromDisk()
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
                    Button("打开 next.bgm.tv/demo/access-token") { CommunityNav.openWeb("https://next.bgm.tv/demo/access-token") }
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
                .background(Theme.accent.opacity(0.18), in: Circle())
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

// MARK: Opening a subject in the library

@MainActor
enum BangumiOpen {
    /// Opens the library series of a subject on its season (asked of the server at most ~4 s).
    static func open(_ s: BangumiSubject, play: Bool = false) async -> String? {
        let index = BangumiLibraryIndex.shared
        if index.entries.isEmpty { await index.refresh() }
        guard let hit = index.match(s) else { return "媒体库里没有「\(s.display)」" }
        let seasonId: String? = await withTaskGroup(of: String?.self) { g in
            g.addTask { await index.season(for: hit, subject: s)?.id }
            g.addTask { try? await Task.sleep(for: .seconds(4)); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
        if play { return await CommunityNav.playNext(serverId: hit.serverId, seriesId: hit.series, seasonId: seasonId) }
        CommunityNav.open(serverId: hit.serverId, itemId: hit.series, seasonId: seasonId)
        return nil
    }
}

// MARK: 追番 page

/// 追番: the 在看 list as a page (v1 `ArohaWatchingPage`), a poster grid linking to the library.
struct BangumiWatchingPage: View {
    @State private var bgm = BangumiStore.shared
    @State private var index = BangumiLibraryIndex.shared
    @State private var sheet = false
    @State private var opening: Int?
    @State private var message: String?

    private static let gridColumns = [GridItem(.adaptive(minimum: 148, maximum: 185), spacing: 18, alignment: .top)]

    var body: some View {
        Group {
            if bgm.user == nil && bgm.token == nil { connect } else { list }
        }
        .background(Theme.background)
        .navigationTitle("追番")
        .sheet(isPresented: $sheet) { BangumiSheet(close: { sheet = false }) }
        .task(id: bgm.user) {
            bgm.loadFromDisk()
            index.loadFromDisk()
            guard bgm.token != nil else { return }
            async let a: Void = bgm.loadWatching(silent: !bgm.watching.isEmpty)
            async let b: Void = index.refresh()
            _ = await (a, b)
        }
    }

    private var connect: some View {
        VStack(spacing: 16) {
            Image(systemName: "star.square.on.square")
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(Theme.tertiaryText)
            Text("连接 Bangumi，在这里看你的追番")
                .font(.title2.weight(.semibold))
            Text("看完一集自动在 Bangumi 标记，点一部番直接打开媒体库里的那部剧。")
                .font(.system(size: 13))
                .foregroundStyle(Theme.tertiaryText)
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
                    Text("追番").font(.title.weight(.bold))
                    if !bgm.watching.isEmpty {
                        Text("在看 \(bgm.watching.count) 部").font(.system(size: 13)).foregroundStyle(Theme.tertiaryText)
                    }
                    Spacer(minLength: 12)
                    if bgm.loadingWatching || index.loading {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(index.loading ? "正在整理媒体库…" : "正在同步…").font(.system(size: 12)).foregroundStyle(Theme.tertiaryText)
                        }
                    }
                    Button {
                        Task {
                            async let a: Void = bgm.loadWatching()
                            async let b: Void = index.refresh(force: true)
                            _ = await (a, b)
                        }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise").font(.system(size: 12.5, weight: .medium))
                    }
                    .disabled(bgm.loadingWatching || index.loading)
                    Menu {
                        Button("在 Bangumi 打开主页") { if let u = bgm.user { CommunityNav.openWeb("https://bgm.tv/user/\(u)") } }
                        Divider()
                        Button("断开", role: .destructive) { bgm.disconnect() }
                    } label: {
                        Label(bgm.nickname ?? bgm.user ?? "Bangumi", systemImage: "person.crop.circle").font(.system(size: 12.5, weight: .medium))
                    }
                    .menuStyle(.button)
                    .fixedSize()
                }

                if let e = bgm.watchingError {
                    Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
                } else if index.failed {
                    Label("媒体库暂时连不上，稍后点刷新再试", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
                }
                if !bgm.pending.isEmpty {
                    Label("\(bgm.pending.count) 集的观看记录等待同步到 Bangumi，会自动重试", systemImage: "clock.arrow.circlepath")
                        .font(.callout).foregroundStyle(Theme.tertiaryText)
                }
                if let message {
                    Text(message).font(.callout).foregroundStyle(.orange)
                }

                if bgm.watching.isEmpty, !bgm.loadingWatching {
                    Text("Bangumi 上还没有「在看」的动画")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.tertiaryText)
                        .padding(.vertical, 40)
                } else {
                    LazyVGrid(columns: Self.gridColumns, spacing: 22) {
                        ForEach(bgm.watching) { s in
                            let missing = !index.entries.isEmpty && index.match(s) == nil
                            BangumiWatchingCard(subject: s, missing: missing, opening: opening == s.id) { open(s, play: false) }
                                .contextMenu {
                                    Button("打开") { open(s, play: false) }.disabled(missing)
                                    Button("播放下一集") { open(s, play: true) }.disabled(missing)
                                    Button("在 Bangumi 打开") { CommunityNav.openWeb("https://bgm.tv/subject/\(s.id)") }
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

    private func open(_ s: BangumiSubject, play: Bool) {
        guard opening == nil else { return }
        opening = s.id
        message = nil
        Task {
            message = await BangumiOpen.open(s, play: play)
            opening = nil
        }
    }
}

struct BangumiWatchingCard: View {
    let subject: BangumiSubject
    let missing: Bool
    let opening: Bool
    var width: CGFloat? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                AsyncImage(url: subject.image.flatMap(URL.init(string:))) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else { Theme.surfaceHigh }
                }
                .frame(width: width, height: width.map { $0 * 1.5 })
                .aspectRatio(2 / 3, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.outline.opacity(0.6), lineWidth: 1))
                .overlay {
                    if opening {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.45))
                        ProgressView().controlSize(.small).tint(.white)
                    }
                }
                Text(subject.display).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(secondaryLine).font(.system(size: 11.5)).foregroundStyle(Theme.tertiaryText).lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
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

// MARK: Home shelf

/// Optional 追番 shelf on Home (v1 `ArohaHomeWatchingShelf`).
struct BangumiHomeShelf: View {
    @State private var bgm = BangumiStore.shared
    @State private var index = BangumiLibraryIndex.shared
    @State private var opening: Int?
    @Environment(\.dimens) private var dimens

    var body: some View {
        VStack(alignment: .leading, spacing: dimens.headingGap) {
            Text("追番").font(.title3.weight(.semibold))
                .padding(.horizontal, dimens.screenPadding)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: dimens.gutter) {
                    ForEach(bgm.watching) { s in
                        let missing = !index.entries.isEmpty && index.match(s) == nil
                        BangumiWatchingCard(subject: s, missing: missing, opening: opening == s.id, width: dimens.posterWidth) {
                            guard opening == nil else { return }
                            opening = s.id
                            Task { _ = await BangumiOpen.open(s); opening = nil }
                        }
                    }
                }
                .padding(.horizontal, dimens.screenPadding)
            }
        }
        .accessibilityIdentifier("hub.aroha.watching")
    }
}

// MARK: Detail page

/// Score, rank and progress chip next to the rating line (v1 `ArohaBangumiLine`, compact).
struct BangumiDetailBadge: View {
    let item: MediaItem
    @State private var state = BangumiDetailState.shared
    @State private var info: BangumiSeriesInfo?

    var body: some View {
        ZStack(alignment: .leading) {
            Color.clear.frame(width: 0, height: 0)
            if let info {
                Button {
                    CommunityNav.openWeb("https://bgm.tv/subject/\(info.subject)")
                } label: {
                    HStack(spacing: 6) {
                        BangumiMark()
                        if let s = info.score, s > 0 { Text(String(format: "%.1f", s)).fontWeight(.semibold) }
                        if let r = info.rank, r > 0 { Text("#\(r)").foregroundStyle(.secondary) }
                    }
                    .font(.subheadline)
                }
                .buttonStyle(.plain)
                .help("在 Bangumi 打开")
                .accessibilityIdentifier("detail.bangumi")
            }
        }
        .task(id: "\(item.id)#\(state.season[item.ref.itemId] ?? 0)") {
            guard let ref = await BangumiRefs.ref(for: item, season: state.season[item.ref.itemId]) else { info = nil; return }
            let result = await state.info(ref)
            guard !Task.isCancelled else { return }
            info = result
        }
    }
}

/// Progress line and the episode grid (click an episode to mark / unmark it 看过).
struct BangumiDetailSection: View {
    let item: MediaItem
    @State private var state = BangumiDetailState.shared
    @State private var bgm = BangumiStore.shared
    @State private var info: BangumiSeriesInfo?
    @State private var episodes: [BangumiEpisode] = []
    @State private var seasons: [Int] = []
    @State private var busy: Int?

    private var seasonKey: Int? { state.season[item.ref.itemId] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let info {
                HStack(spacing: 8) {
                    BangumiMark()
                    Text(info.title).font(.headline).lineLimit(1)
                    if seasons.count > 1 {
                        Picker("", selection: Binding(get: { seasonKey ?? seasons.first ?? 1 }, set: { state.season[item.ref.itemId] = $0 })) {
                            ForEach(seasons, id: \.self) { Text("第 \($0) 季").tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    Spacer()
                    Text(progressLine(info)).font(.subheadline).foregroundStyle(.secondary)
                }
                if !episodes.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 38, maximum: 44), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(episodes) { e in
                            Button {
                                toggle(e, subject: info.subject)
                            } label: {
                                Text("\(e.ep)")
                                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                    .frame(width: 38, height: 26)
                                    .background(e.watched ? bangumiPink : Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 5))
                                    .foregroundStyle(e.watched ? .white : Theme.secondaryText)
                                    .opacity(busy == e.id ? 0.5 : 1)
                            }
                            .buttonStyle(.plain)
                            .help(e.name.isEmpty ? "第 \(e.ep) 话" : "第 \(e.ep) 话 · \(e.name)")
                            .disabled(!bgm.connected || busy != nil)
                        }
                    }
                }
            }
        }
        .task(id: "\(item.id)#\(seasonKey ?? 0)#\(bgm.user ?? "")") { await load() }
    }

    private func progressLine(_ info: BangumiSeriesInfo) -> String {
        if let w = info.watched { return info.eps > 0 ? "\(info.status ?? "进度") \(w)/\(info.eps)" : "\(info.status ?? "进度") \(w)" }
        return info.eps > 0 ? "共 \(info.eps) 话" : ""
    }

    private func load() async {
        bgm.loadFromDisk()
        if item.kind == .series, seasons.isEmpty, let client = ServerManager.shared.client(item.ref.serverId),
           let list = try? await client.seasons(seriesId: item.ref.itemId) {
            seasons = list.compactMap(\.index).filter { $0 > 0 }
        }
        guard let ref = await BangumiRefs.ref(for: item, season: seasonKey) else { info = nil; return }
        let result = await state.info(ref)
        guard !Task.isCancelled else { return }
        info = result
        if let sid = result?.subject {
            episodes = await bgm.api.episodes(subject: sid, signedIn: bgm.connected) ?? []
        } else {
            episodes = []
        }
    }

    private func toggle(_ e: BangumiEpisode, subject: Int) {
        busy = e.id
        Task {
            if await bgm.toggleEpisode(subject: subject, episode: e), let i = episodes.firstIndex(of: e) {
                episodes[i].watched.toggle()
                if let ref = await BangumiRefs.ref(for: item, season: seasonKey) { info = await state.info(ref, refresh: true) }
            }
            busy = nil
        }
    }
}

// MARK: Config

/// The module's config (v1 Modules page card).
struct BangumiConfigView: View {
    @State private var bgm = BangumiStore.shared
    @State private var sheet = false
    private let settings = PluginSettings(pluginId: BangumiStore.pluginId)

    var body: some View {
        Form {
            Section {
                Toggle("在首页显示追番栏", isOn: Binding(get: { settings.bool("showOnHome", default: true) }, set: { settings.set("showOnHome", $0) }))
                Toggle("看完自动标记「看过」", isOn: Binding(get: { settings.bool("autoMark", default: true) }, set: { settings.set("autoMark", $0) }))
            } footer: {
                Text("令牌只保存在本机（0600 权限），播放至 90% 时自动在 Bangumi 标记「看过」。").foregroundStyle(.secondary)
            }
            Section("账号") {
                HStack {
                    if bgm.connected {
                        Text("已连接：\(bgm.nickname ?? bgm.user ?? "")").font(.system(size: 13, weight: .medium))
                        Spacer()
                        Button("打开主页") { if let u = bgm.user { CommunityNav.openWeb("https://bgm.tv/user/\(u)") } }
                        Button("断开", role: .destructive) { bgm.disconnect() }
                    } else {
                        Text(bgm.userError ?? "尚未连接 Bangumi 账号").foregroundStyle(.secondary)
                        Spacer()
                        Button("连接 Bangumi（查看引导）…") { sheet = true }.buttonStyle(.borderedProminent)
                    }
                }
                if let line = bgm.lastSync { Text(line).font(.callout).foregroundStyle(.secondary) }
                if !bgm.pending.isEmpty {
                    HStack {
                        Text("待同步 \(bgm.pending.count) 集").foregroundStyle(.secondary)
                        Spacer()
                        Button("立即重试") { Task { await bgm.flushPending() } }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $sheet) { BangumiSheet(close: { sheet = false }) }
        .task {
            bgm.loadFromDisk()
            if bgm.user == nil, bgm.token != nil { await bgm.refreshUser() }
        }
    }
}
