import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// Restrained "bgm" typographic mark in warm-gold accent (no garish pink block).
struct BangumiMark: View {
    var body: some View {
        Text("bgm")
            .font(.system(size: FontSize.footnote, weight: .bold))
            .foregroundStyle(Theme.accent)
            .lineLimit(1)
            .fixedSize()
    }
}

// MARK: Connect sheet

/// Connect (guide + token field).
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
            Rectangle().fill(Theme.divider).frame(height: 1)
            if bgm.connected {
                Label("已连接", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if bgm.checking || (!checked && bgm.token != nil) {
                ProgressView("正在连接 Bangumi…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                guide
            }
        }
        .frame(width: 580, height: 520)
        .background(Theme.background)
        .tint(Theme.accent)
        .onChange(of: bgm.connected) { _, on in if on { close() } }
        .task {
            await bgm.loadFromDiskAsync()
            if bgm.user == nil, bgm.token != nil { await bgm.refreshUser() }
            checked = true
        }
    }

    private var guide: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                step(1, "打开 Bangumi 令牌页面并登录", detail: "使用你的 bgm.tv 账号。") {
                    Button("打开 next.bgm.tv/demo/access-token") { CommunityNav.openWeb("https://next.bgm.tv/demo/access-token") }
                }
                step(2, "创建令牌", detail: "名称可填 Aroha，有效期建议选 365 天。") { EmptyView() }
                step(3, "复制生成的令牌", detail: "令牌只显示一次。") { EmptyView() }
                step(4, "粘贴令牌并连接", detail: "仅保存在本机 0600 权限文件中。") {
                    HStack {
                        SecureField("粘贴令牌", text: $token)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(connect)
                        Button("粘贴") { token = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? token }
                        let canConnect = !token.trimmingCharacters(in: .whitespaces).isEmpty && !saving
                        Button(action: connect) {
                            Group {
                                if saving { ProgressView().controlSize(.small).tint(Theme.onAccent) } else { Text("连接") }
                            }
                            .font(.system(size: FontSize.control, weight: .semibold))
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 14)
                            .frame(height: 26)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .opacity(canConnect ? 1 : 0.45)
                        .disabled(!canConnect)
                    }
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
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
                .background(Theme.accent.opacity(0.16), in: Circle())
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(Theme.tertiaryText)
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
    /// Opens the library series of a subject on its season: in the copy the user picked, else in the first that is certain.
    /// A season not settled within ~4 s (unsure, blocked by an older link, or the server slow or failing) is never guessed:
    /// the series opens, even for `play`, and the user picks.
    static func open(_ s: BangumiSubject, hit explicitHit: BangumiLibraryIndex.Hit? = nil, play: Bool = false) async -> String? {
        let index = BangumiLibraryIndex.shared
        if index.entries.isEmpty { await index.refresh() }
        let hits = index.matches(s)
        guard let first = explicitHit ?? BangumiLibraryIndex.certain(hits).first ?? hits.first else { return "媒体库里没有「\(s.display)」" }
        let copy: (hit: BangumiLibraryIndex.Hit, season: String)? = await withTaskGroup(of: (BangumiLibraryIndex.Hit, String)?.self) { g in
            g.addTask {
                guard let hit = explicitHit else { return await BangumiStore.shared.copy(of: s) }
                return await index.season(for: hit, subject: s).map { (hit, $0.id) }
            }
            g.addTask { try? await Task.sleep(for: .seconds(4)); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
        let hit = copy?.hit ?? first
        if play, let season = copy?.season { return await CommunityNav.playNext(serverId: hit.serverId, seriesId: hit.series, seasonId: season) }
        CommunityNav.open(serverId: hit.serverId, itemId: hit.series, seasonId: copy?.season)
        return nil
    }

    static func serverName(_ serverId: String) -> String {
        ServerManager.shared.accounts.first { $0.id == serverId }?.effectiveName ?? serverId
    }
}

// MARK: 追番 page

/// 追番: the 在看 list as a page, a poster grid linking to all matching servers.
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
        .background(PageBackground())
        .tint(Theme.accent)
        .navigationTitle("追番")
        .sheet(isPresented: $sheet) { BangumiSheet(close: { sheet = false }) }
        .task(id: bgm.user) {
            await bgm.loadFromDiskAsync()
            await index.loadFromDiskAsync()
            guard bgm.token != nil else { return }
            async let a: Void = bgm.loadWatching()
            async let b: Void = index.refresh()
            _ = await (a, b)
        }
        .task(id: ServerManager.shared.accounts.map(\.id)) {
            guard bgm.token != nil else { return }
            await index.refresh()
        }
    }

    private var connect: some View {
        VStack(spacing: 16) {
            Image(systemName: "star.square.on.square")
                .font(.system(size: FontSize.empty, weight: .medium))
                .foregroundStyle(Theme.tertiaryText)
            Text("连接 Bangumi")
                .font(.title2.weight(.semibold))
            Text("看完自动同步进度，追番列表直达媒体库。")
                .font(.system(size: FontSize.text))
                .foregroundStyle(Theme.tertiaryText)
            Button {
                sheet = true
            } label: {
                Text("连接 Bangumi…")
                    .font(.system(size: FontSize.row, weight: .semibold))
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 18)
                    .frame(height: 34)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
            }
            .buttonStyle(.plain)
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
                        Text("在看 \(bgm.watching.count) 部").font(.system(size: FontSize.text)).foregroundStyle(Theme.tertiaryText)
                    }
                    Spacer(minLength: 12)
                    if bgm.loadingWatching || index.loading {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(index.loading ? "正在整理媒体库…" : "正在同步…").font(.system(size: FontSize.body)).foregroundStyle(Theme.tertiaryText)
                        }
                    }
                    Button {
                        Task {
                            await bgm.flushPending()
                            async let a: Void = bgm.loadWatching(force: true)
                            async let b: Void = index.refresh(force: true)
                            _ = await (a, b)
                        }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise").font(.system(size: FontSize.control, weight: .medium))
                    }
                    .disabled(bgm.loadingWatching || index.loading)
                    Menu {
                        Button("在 Bangumi 打开主页") { if let u = bgm.user { CommunityNav.openWeb("https://bgm.tv/user/\(u)") } }
                        Divider()
                        Button("断开", role: .destructive) { bgm.disconnect() }
                    } label: {
                        Label(bgm.nickname ?? bgm.user ?? "Bangumi", systemImage: "person.crop.circle").font(.system(size: FontSize.control, weight: .medium))
                    }
                    .menuStyle(.button)
                    .fixedSize()
                }

                if bgm.hasWatching, let e = bgm.watchingError {
                    Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning).font(.callout)
                } else if index.failed {
                    Label("媒体库暂时连不上，稍后点刷新再试", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning).font(.callout)
                }
                if bgm.pendingCount > 0 {
                    Label("\(bgm.pendingCount) 集的观看记录等待同步到 Bangumi", systemImage: "clock.arrow.circlepath")
                        .font(.callout).foregroundStyle(Theme.tertiaryText)
                }
                if let message {
                    Text(message).font(.callout).foregroundStyle(Theme.warning)
                }

                if !bgm.hasWatching, let e = bgm.watchingError {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning).font(.callout)
                        Button("重试") { Task { await bgm.loadWatching(force: true) } }
                    }
                    .padding(.vertical, 40)
                } else if bgm.hasWatching, bgm.watching.isEmpty, !bgm.loadingWatching {
                    Text("Bangumi 上还没有「在看」的动画")
                        .font(.system(size: FontSize.text))
                        .foregroundStyle(Theme.tertiaryText)
                        .padding(.vertical, 40)
                } else {
                    LazyVGrid(columns: Self.gridColumns, spacing: 22) {
                        ForEach(bgm.watching) { s in
                            let hits = index.matches(s)
                            let missing = !index.entries.isEmpty && hits.isEmpty
                            BangumiWatchingCard(
                                subject: s,
                                hits: hits,
                                missing: missing,
                                opening: opening == s.id,
                                onOpen: { hit in open(s, hit: hit, play: false) }
                            )
                            .contextMenu {
                                if hits.count > 1 {
                                    Menu("打开") {
                                        ForEach(hits, id: \.self) { hit in
                                            Button(BangumiOpen.serverName(hit.serverId)) { open(s, hit: hit, play: false) }
                                        }
                                    }
                                    Menu("播放下一集") {
                                        ForEach(hits, id: \.self) { hit in
                                            Button(BangumiOpen.serverName(hit.serverId)) { open(s, hit: hit, play: true) }
                                        }
                                    }
                                } else {
                                    Button("打开") { open(s, hit: nil, play: false) }.disabled(missing)
                                    Button("播放下一集") { open(s, hit: nil, play: true) }.disabled(missing)
                                }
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

    private func open(_ s: BangumiSubject, hit: BangumiLibraryIndex.Hit?, play: Bool) {
        guard opening == nil else { return }
        opening = s.id
        message = nil
        Task {
            message = await BangumiOpen.open(s, hit: hit, play: play)
            opening = nil
        }
    }
}

struct BangumiWatchingCard: View {
    let subject: BangumiSubject
    let hits: [BangumiLibraryIndex.Hit]
    let missing: Bool
    let opening: Bool
    var width: CGFloat? = nil
    /// nil: no server was picked.
    let onOpen: (BangumiLibraryIndex.Hit?) -> Void
    @State private var serverPickerOpen = false

    var body: some View {
        let posterSize = width.map { CGSize(width: $0, height: $0 * 1.5) } ?? CGSize(width: 185, height: 278)
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Button { onOpen(nil) } label: {
                    ArtworkImage(subject.image.flatMap(URL.init(string:)), size: posterSize, symbol: "star.square.on.square")
                        .frame(width: width, height: width.map { $0 * 1.5 })
                        .aspectRatio(2 / 3, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Radius.small, style: .continuous).strokeBorder(Theme.outline.opacity(0.6), lineWidth: 1))
                        .overlay {
                            if opening {
                                RoundedRectangle(cornerRadius: Radius.small, style: .continuous).fill(Theme.Artwork.shade.opacity(0.45))
                                ProgressView().controlSize(.small).tint(Theme.Artwork.ink)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(missing)

                if hits.count > 1 {
                    Button {
                        serverPickerOpen.toggle()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "server.rack").font(.system(size: FontSize.mini, weight: .semibold))
                            Text("\(hits.count)").font(.system(size: FontSize.tag, weight: .bold).monospacedDigit())
                        }
                        .foregroundStyle(Theme.onPrimary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Theme.primary, in: RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous))
                        .shadow(color: Theme.Artwork.shade.opacity(0.28), radius: 4, y: 1)
                        .contentShape(RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(6)
                    .help("在多个媒体服务器中找到，点击切换")
                    .popover(isPresented: $serverPickerOpen, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("选择媒体服务器")
                                .font(.system(size: FontSize.caption, weight: .medium))
                                .foregroundStyle(Theme.Panel.ink.opacity(0.55))
                                .padding(.horizontal, 8)
                                .padding(.bottom, 2)
                            ForEach(hits, id: \.self) { hit in
                                Button {
                                    serverPickerOpen = false
                                    onOpen(hit)
                                } label: {
                                    HStack(spacing: 7) {
                                        Image(systemName: "server.rack")
                                            .font(.system(size: FontSize.footnote))
                                            .foregroundStyle(Theme.Panel.ink.opacity(0.75))
                                        Text(BangumiOpen.serverName(hit.serverId))
                                            .font(.system(size: FontSize.control, weight: .medium))
                                            .foregroundStyle(Theme.Panel.ink)
                                        Spacer(minLength: 8)
                                    }
                                    .padding(.horizontal, 8)
                                    .frame(height: 28)
                                    .background(Theme.Panel.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(10)
                        .frame(minWidth: 168)
                        .frostedPanel(cornerRadius: Radius.card)
                    }
                }
            }

            Button { onOpen(nil) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(subject.display)
                        .font(.system(size: FontSize.text, weight: .medium))
                        .foregroundStyle(Theme.onBackground)
                        .lineLimit(1)
                    Text(secondaryLine)
                        .font(.system(size: FontSize.footnote))
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(missing)
        }
        .frame(width: width, alignment: .leading)
        .opacity(missing ? 0.45 : 1)
        .accessibilityIdentifier("bangumi.watching.\(subject.id)")
    }

    private var secondaryLine: String {
        let progress = subject.eps > 0 ? "第 \(subject.watched) / \(subject.eps) 话" : "看到第 \(subject.watched) 话"
        return missing ? "\(progress) · 未入库" : progress
    }
}

// MARK: Home shelf

/// Optional 追番 shelf on Home.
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
                        let hits = index.matches(s)
                        let missing = !index.entries.isEmpty && hits.isEmpty
                        BangumiWatchingCard(subject: s, hits: hits, missing: missing, opening: opening == s.id, width: dimens.posterWidth) { hit in
                            guard opening == nil else { return }
                            opening = s.id
                            Task { _ = await BangumiOpen.open(s, hit: hit); opening = nil }
                        }
                    }
                }
                .padding(.horizontal, dimens.screenPadding)
                .padding(.vertical, 4)
            }
        }
        .accessibilityIdentifier("hub.aroha.watching")
        .task(id: ServerManager.shared.accounts.map(\.id)) {
            await index.refresh()
        }
    }
}

// MARK: Detail page badge + popover

/// Sleek, restrained score + sync progress pill (`bgm 8.4 · 5/12`) on the Detail Hero.
/// Clicking opens a popover to inspect sync progress, manually mark episodes, or open Bangumi in browser.
struct BangumiDetailBadge: View {
    let item: MediaItem
    @Environment(\.detailSeason) private var season
    @State private var bgm = BangumiStore.shared
    @State private var info: BangumiSeriesInfo?
    @State private var ref: BangumiSeriesRef?
    @State private var popoverOpen = false
    @State private var resolved = false

    var body: some View {
        ZStack(alignment: .leading) {
            Color.clear.frame(width: 0, height: 0)
            if let ref, resolved, info != nil || item.kind != .movie {
                Button {
                    popoverOpen.toggle()
                } label: {
                    HStack(spacing: 6) {
                        BangumiMark()
                        if let s = info?.score, s > 0 {
                            Text(String(format: "%.1f", s))
                                .font(.system(size: FontSize.body, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Theme.onBackground)
                        }
                        if info == nil {
                            Text("匹配").font(.system(size: FontSize.footnote, weight: .medium))
                        }
                        if let status = info?.status {
                            Text(status).font(.system(size: FontSize.footnote, weight: .medium))
                                .foregroundStyle(Theme.secondaryText)
                        }
                        if let info, let watched = info.watched {
                            Text("·")
                                .foregroundStyle(Theme.tertiaryText)
                            Text(info.eps > 0 ? "\(watched)/\(info.eps)" : "\(watched)")
                                .font(.system(size: FontSize.footnote, weight: .medium).monospacedDigit())
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Theme.surfaceHigh.opacity(0.85), in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.outline, lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("查看 Bangumi 评分与追番进度")
                .accessibilityIdentifier("detail.bangumi")
                .popover(isPresented: $popoverOpen, arrowEdge: .bottom) {
                    BangumiDetailPopover(item: item, ref: ref, info: info)
                        .frostedPanel(cornerRadius: Radius.panel)
                }
            }
        }
        .task(id: "\(item.id)#\(season?.id ?? "")#\(bgm.user ?? "")#\(bgm.detailRevision)") {
            await bgm.loadFromDiskAsync()
            guard let target = await BangumiRefs.ref(for: item, selectedSeason: season), !Task.isCancelled else { return }
            let result = await bgm.info(target)
            guard !Task.isCancelled else { return }
            ref = target
            info = result
            resolved = true
            if let subject = result?.subject { await bgm.noteWatched(target, subject: subject) }
        }
    }
}

/// Unified obsidian frosted popover for inspecting Bangumi sync progress and manually marking episodes.
private struct BangumiDetailPopover: View {
    let item: MediaItem
    let ref: BangumiSeriesRef
    let info: BangumiSeriesInfo?
    @State private var bgm = BangumiStore.shared
    @State private var episodes: [BangumiEpisode] = []
    @State private var loadingEpisodes = false
    @State private var busy: Int?
    @State private var correcting = false
    @State private var subjectInput = ""
    @State private var candidate: BangumiSeriesInfo?
    @State private var checking = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let info {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            BangumiMark()
                            Text(info.title)
                                .font(.system(size: FontSize.row, weight: .semibold))
                                .foregroundStyle(Theme.Panel.ink)
                                .lineLimit(2)
                        }
                        HStack(spacing: 8) {
                            if let s = info.score, s > 0 {
                                Text(String(format: "评分 %.1f", s))
                                    .font(.system(size: FontSize.body, weight: .medium).monospacedDigit())
                                    .foregroundStyle(Theme.Panel.label)
                            }
                            if let r = info.rank, r > 0 {
                                Text("排名 #\(r)")
                                    .font(.system(size: FontSize.body).monospacedDigit())
                                    .foregroundStyle(Theme.Panel.ink.opacity(0.58))
                            }
                            let prog = progressLine(info)
                            if !prog.isEmpty {
                                Text(prog)
                                    .font(.system(size: FontSize.body))
                                    .foregroundStyle(Theme.Panel.ink.opacity(0.58))
                            }
                        }
                    }
                    Spacer(minLength: 8)
                    Button {
                        CommunityNav.openWeb("https://bgm.tv/subject/\(info.subject)")
                    } label: {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: FontSize.body, weight: .medium))
                            .foregroundStyle(Theme.Panel.ink.opacity(0.75))
                            .frame(width: 26, height: 26)
                            .background(Theme.Panel.fill, in: RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("在 Bangumi 打开")
                }

                if item.kind != .movie {
                    Rectangle().fill(Theme.Panel.divider).frame(height: 1)
                    if loadingEpisodes {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在加载剧集进度…").font(.system(size: FontSize.body)).foregroundStyle(Theme.Panel.ink.opacity(0.6))
                        }
                        .padding(.vertical, 8)
                    } else if !episodes.isEmpty {
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 36, maximum: 42), spacing: 6)], alignment: .leading, spacing: 6) {
                                ForEach(episodes) { e in
                                    Button {
                                        toggle(e, subject: info.subject)
                                    } label: {
                                        Text("\(e.ep)")
                                            .font(.system(size: FontSize.footnote, weight: .semibold).monospacedDigit())
                                            .frame(width: 36, height: 26)
                                            .background(e.watched ? Theme.accent : Theme.Panel.fill,
                                                        in: RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous))
                                            .foregroundStyle(e.watched ? Theme.onAccent : Theme.Panel.ink.opacity(0.75))
                                            .opacity(busy == e.id ? 0.5 : 1)
                                    }
                                    .buttonStyle(.plain)
                                    .help(e.name.isEmpty ? "第 \(e.ep) 话" : "第 \(e.ep) 话 · \(e.name)")
                                    .disabled(!bgm.connected || busy != nil)
                                }
                            }
                        }
                        .frame(maxHeight: 180)
                    }
                }

            }

            if item.kind != .movie {
                if correcting || info == nil {
                    Text("匹配第 \(ref.season) 季").font(.system(size: FontSize.body, weight: .medium))
                    HStack {
                        TextField("Bangumi 条目 ID 或链接", text: $subjectInput)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: subjectInput) { candidate = nil; error = nil }
                            .onSubmit(checkSubject)
                        Button(checking ? "查询中" : "查找", action: checkSubject)
                            .disabled(checking || subjectInput.isEmpty)
                    }
                    if let candidate {
                        Text("\(candidate.title) · \(candidate.eps) 话")
                        Button("确认匹配本季") {
                            correcting = false
                            self.candidate = nil
                            Task { await bgm.correct(ref, to: candidate) }
                        }
                    }
                }
                let corrected = WorkStore.shared.hasCorrection(ref.place)
                if info != nil || corrected {
                    HStack(spacing: 14) {
                        if info != nil {
                            if !correcting { Button("校正第 \(ref.season) 季匹配…") { correcting = true } }
                            Button("不是这部") { Task { await bgm.split(ref) } }
                        }
                        if corrected { Button("撤销校正") { Task { await bgm.undoCorrection(ref) } } }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: FontSize.body))
                    .foregroundStyle(Theme.secondaryText)
                }
            }
            if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(16)
        .frame(width: 336)
        .foregroundStyle(Theme.Panel.ink)
        .tint(Theme.accent)
        .task(id: "\(info?.subject ?? 0)#\(bgm.user ?? "")#\(bgm.detailRevision)") {
            guard let sid = info?.subject, item.kind != .movie else { episodes = []; return }
            loadingEpisodes = true
            let list = await bgm.episodes(subject: sid)
            guard !Task.isCancelled else { return }
            episodes = list
            loadingEpisodes = false
        }
    }

    private func checkSubject() {
        guard !checking else { return }
        let input = subjectInput
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id = Int(text) ?? URL(string: text).flatMap({ Int($0.lastPathComponent) }), id > 0 else {
            error = "请输入有效的 Bangumi 条目 ID"; return
        }
        checking = true
        Task {
            let match = await bgm.api.info(subject: id, user: bgm.user)
            checking = false
            guard input == subjectInput else { return }
            candidate = match
            error = match == nil ? "无法读取条目，请检查编号或网络" : nil
        }
    }

    private func progressLine(_ info: BangumiSeriesInfo) -> String {
        if let w = info.watched { return info.eps > 0 ? "\(info.status ?? "进度") \(w)/\(info.eps)" : "\(info.status ?? "进度") \(w)" }
        return info.eps > 0 ? "共 \(info.eps) 话" : ""
    }

    private func toggle(_ e: BangumiEpisode, subject: Int) {
        busy = e.id
        Task {
            if !(await bgm.toggleEpisode(subject: subject, episode: e, ref: ref)) {
                error = "未能更新观看记录，请稍后重试"
            }
            busy = nil
        }
    }
}

// MARK: Config

/// Module config view: clean grouped cards (no nested Form(.grouped)).
struct BangumiConfigView: View {
    @State private var bgm = BangumiStore.shared
    @State private var sheet = false
    private let settings = PluginSettings(pluginId: BangumiStore.pluginId)

    var body: some View {
        let _ = PluginHost.shared.settingsVersion
        VStack(alignment: .leading, spacing: 14) {
            ArohaListBox {
                toggleRow("在首页显示追番栏", isOn: Binding(get: { settings.bool("showOnHome", default: true) }, set: { settings.set("showOnHome", $0) }))
                ArohaHairline()
                toggleRow("看完自动标记「看过」", isOn: Binding(get: { settings.bool("autoMark", default: true) }, set: { settings.set("autoMark", $0) }))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("账号")
                    .font(.system(size: FontSize.body, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.leading, 4)
                ArohaListBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            if bgm.connected {
                                Text("已连接：\(bgm.nickname ?? bgm.user ?? "")")
                                    .font(.system(size: FontSize.text, weight: .medium))
                                    .foregroundStyle(Theme.onBackground)
                                Spacer()
                                Button("打开主页") { if let u = bgm.user { CommunityNav.openWeb("https://bgm.tv/user/\(u)") } }
                                    .controlSize(.small)
                                Button("断开", role: .destructive) { bgm.disconnect() }
                                    .controlSize(.small)
                            } else {
                                Text(bgm.userError ?? "尚未连接 Bangumi 账号")
                                    .font(.system(size: FontSize.control))
                                    .foregroundStyle(Theme.tertiaryText)
                                Spacer()
                                Button {
                                    sheet = true
                                } label: {
                                    Text("连接 Bangumi…")
                                        .font(.system(size: FontSize.body, weight: .semibold))
                                        .foregroundStyle(Theme.onAccent)
                                        .padding(.horizontal, 11)
                                        .frame(height: 26)
                                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        if let line = bgm.lastSync {
                            Text(line).font(.system(size: FontSize.body)).foregroundStyle(Theme.tertiaryText)
                        }
                        if bgm.pendingCount > 0 {
                            ArohaHairline()
                            HStack {
                                Text("待同步 \(bgm.pendingCount) 集").font(.system(size: FontSize.body)).foregroundStyle(Theme.tertiaryText)
                                Spacer()
                                Button("立即重试") { Task { await bgm.flushPending() } }.controlSize(.small)
                            }
                        }
                    }
                    .padding(14)
                }
            }
        }
        .sheet(isPresented: $sheet) { BangumiSheet(close: { sheet = false }) }
        .task {
            await bgm.loadFromDiskAsync()
            if bgm.user == nil, bgm.token != nil { await bgm.refreshUser() }
        }
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title).font(.system(size: FontSize.text, weight: .medium)).foregroundStyle(Theme.onBackground)
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .tint(Theme.accent)
                .controlSize(.small)
                .labelsHidden()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
