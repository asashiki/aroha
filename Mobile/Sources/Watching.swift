import ArohaBangumi
import ArohaCore
import ArohaDesign
import ArohaPages
import ArohaPluginSDK
import SwiftUI

/// 追番: what Bangumi lists as being watched, and the next episodes the servers suggest.
final class WatchingModule: BuiltinPlugin {
    static let manifest = PluginManifest(
        id: BangumiStore.pluginId, name: "追番", summary: "连接 Bangumi，看完自动同步", symbol: "star.square.on.square",
        tint: "#F5859E", enabledByDefault: false, category: "追番")

    init() {}

    func activate(_ context: PluginContext) async { BangumiStore.shared.run(in: context) }
}

struct WatchingPage: View {
    private var home: HomeModel { .shared }
    private var bangumi: BangumiStore { .shared }
    private var index: BangumiLibraryIndex { .shared }

    var body: some View {
        let next = home.merged(.nextUp), hasServer = !ServerManager.shared.accounts.isEmpty
        Page(title: "追番", needsServer: false, tool: .init(glyph: .more, label: "选项") { Shell.shared.open(.module(.watching)) }) {
            if bangumi.connected {
                if !next.isEmpty {
                    ShelfTitle(title: "接下来看")
                    Shelf { ForEach(next) { PosterTile(item: $0, width: PosterTile.onShelf, note: $0.nextNote) } }.padding(.bottom, 14)
                }
                list
            } else {
                account
                if !next.isEmpty {
                    ShelfTitle(title: "接下来看")
                    PosterGrid(items: next, note: \.nextNote)
                } else if hasServer, home.anyLoading || !home.everLoaded {
                    LoadingStateView().frame(height: 200)
                }
            }
            if !hasServer { NoServer() }
        }
        .refreshable {
            async let shelves: Void = home.load(force: true)
            async let subjects: Void = refresh()
            _ = await (shelves, subjects)
        }
        .task { await home.load(force: false, silent: home.everLoaded) }
        .task(id: bangumi.user) {
            await bangumi.loadFromDiskAsync()
            await index.loadFromDiskAsync()
            guard bangumi.token != nil else { return }
            async let subjects: Void = bangumi.loadWatching()
            async let copies: Void = index.refresh()
            _ = await (subjects, copies)
        }
    }

    private func refresh() async {
        guard bangumi.token != nil else { return }
        await bangumi.flushPending()
        async let subjects: Void = bangumi.loadWatching(force: true)
        async let copies: Void = index.refresh(force: true)
        _ = await (subjects, copies)
    }

    @ViewBuilder private var account: some View {
        if bangumi.checking {
            LoadingStateView().frame(height: 120)
        } else {
            OptionBox {
                OptionButton(title: "连接 Bangumi", note: bangumi.userError ?? "在看的番列在这里，看完自动同步进度", leads: true) {
                    Shell.shared.open(.module(.watching))
                }
            }
            .frame(maxWidth: Shell.shared.isWide ? 520 : .infinity)
            .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 14)
        }
    }

    @ViewBuilder private var list: some View {
        ShelfTitle(title: bangumi.watching.isEmpty ? "在看" : "在看 \(bangumi.watching.count) 部")
        if let problem = bangumi.watchingError {
            ErrorBanner(problem) { Task { await bangumi.loadWatching(force: true) } }.padding(.horizontal, 20).padding(.bottom, 12)
        } else if index.failed {
            ErrorBanner("媒体库暂时连不上") { Task { await index.refresh(force: true) } }.padding(.horizontal, 20).padding(.bottom, 12)
        }
        if !bangumi.watching.isEmpty {
            LazyVGrid(columns: PosterGrid.columns, spacing: 18) {
                ForEach(bangumi.watching) { SubjectTile(subject: $0) }
            }
            .padding(.horizontal, 20).padding(.top, 6)
        } else if bangumi.loadingWatching {
            LoadingStateView().frame(height: 200)
        } else if bangumi.hasWatching {
            EmptyStateView(symbol: "star.square.on.square", title: "Bangumi 上还没有「在看」的动画").frame(height: 240)
        }
    }
}

/// A show from the Bangumi list. It opens the copy in the library.
private struct SubjectTile: View {
    let subject: BangumiSubject
    @State private var isOpening = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        let index = BangumiLibraryIndex.shared, hits = index.matches(subject), isMissing = !index.entries.isEmpty && hits.isEmpty
        Button { open() } label: {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.aspectRatio(2 / 3, contentMode: .fit)
                    .overlay { ArtworkImage(subject.image.flatMap(URL.init), size: CGSize(width: 118, height: 177), title: subject.display) }
                    .overlay { if isOpening { Theme.Artwork.shade.opacity(0.4).overlay { ProgressView().tint(Theme.Artwork.ink) } } }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                Text(subject.display).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.onBackground).lineLimit(1).padding(.top, 9)
                Text(isMissing ? "未入库" : progress).font(.system(size: 12)).foregroundStyle(Theme.tertiaryText).lineLimit(1).padding(.top, 2)
            }
            .opacity(isMissing ? 0.5 : 1)
        }
        .buttonStyle(PressStyle())
        .contextMenu {
            if hits.count > 1 {
                ForEach(hits, id: \.self) { hit in Button("在「\(BangumiOpen.serverName(hit.serverId))」打开", systemImage: "info.circle") { open(hit) } }
            }
            if !hits.isEmpty { Button("播放下一集", systemImage: "play.fill") { open(play: true) } }
            Button("在 Bangumi 打开", systemImage: "safari") { openURL(URL(string: "https://bgm.tv/subject/\(subject.id)")!) }
        }
    }

    private var progress: String { subject.eps > 0 ? "看到 \(subject.watched) / \(subject.eps)" : "看到第 \(subject.watched) 集" }

    private func open(_ hit: BangumiLibraryIndex.Hit? = nil, play: Bool = false) {
        guard !isOpening else { return }
        isOpening = true
        Task {
            if let problem = await BangumiOpen.open(subject, hit: hit, play: play) { Shell.shared.message = problem }
            isOpening = false
        }
    }
}

/// The account, and how it is connected.
struct BangumiOptions: View {
    private var bangumi: BangumiStore { .shared }
    private let settings = PluginSettings(pluginId: BangumiStore.pluginId)
    @State private var token = ""
    @State private var isConnecting = false
    @State private var problem: String?
    @State private var isLeaving = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if bangumi.connected { account } else { guide }
        }
        .task {
            await bangumi.loadFromDiskAsync()
            if !bangumi.connected, bangumi.token != nil { await bangumi.refreshUser() }
        }
    }

    @ViewBuilder private var account: some View {
        OptionBox {
            OptionButton(title: bangumi.nickname ?? bangumi.user ?? "Bangumi", note: bangumi.userError ?? bangumi.lastSync ?? "已连接", leads: true) {
                if let user = bangumi.user, let page = URL(string: "https://bgm.tv/user/\(user)") { openURL(page) }
            }
            OptionLine()
            OptionToggle(title: "看完自动标记「看过」",
                         isOn: Binding(get: { settings.bool("autoMark", default: true) }, set: { settings.set("autoMark", $0) }))
            if bangumi.pendingCount > 0 {
                OptionLine()
                OptionButton(title: "立即同步", note: "\(bangumi.pendingCount) 集等待同步") { Task { await bangumi.flushPending() } }
            }
        }
        OptionBox { OptionButton(title: "断开连接") { isLeaving = true } }
            .confirmationDialog("断开 Bangumi？", isPresented: $isLeaving, titleVisibility: .visible) {
                Button("断开", role: .destructive) { bangumi.disconnect() }
            }
    }

    @ViewBuilder private var guide: some View {
        OptionBox {
            OptionButton(title: "打开 Bangumi 令牌页面", note: "登录后新建令牌，有效期建议选 365 天，再复制回来", leads: true) {
                openURL(URL(string: "https://next.bgm.tv/demo/access-token")!)
            }
            OptionLine()
            SecretField("令牌", text: $token, prompt: Text("粘贴令牌").foregroundStyle(Theme.tertiaryText))
                .font(.system(size: 15)).foregroundStyle(Theme.Panel.text).submitLabel(.go).onSubmit(connect)
                .padding(.horizontal, 12).frame(height: 42)
                .background(Theme.Panel.ink.opacity(0.09), in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                .padding(.horizontal, 14).padding(.vertical, 11)
        }
        if let problem = problem ?? bangumi.userError {
            Text(problem).font(.system(size: 14)).foregroundStyle(Theme.warning).padding(.horizontal, 6)
        }
        let isReady = !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isConnecting
        Button(action: connect) {
            Text("连接").font(.system(size: 16, weight: .semibold)).opacity(isConnecting ? 0 : 1)
                .overlay { if isConnecting { ProgressView().controlSize(.small).tint(Theme.onAccent) } }
                .foregroundStyle(Theme.onAccent).frame(maxWidth: .infinity).frame(height: 48)
                .background(Theme.accent, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.97)).opacity(isReady || isConnecting ? 1 : 0.45).disabled(!isReady)
    }

    private func connect() {
        guard !isConnecting, !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        (isConnecting, problem) = (true, nil)
        Task {
            problem = await bangumi.updateToken(token)
            isConnecting = false
            if problem == nil { token = "" }
        }
    }
}
