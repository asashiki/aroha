import SwiftUI
import EmbyKit

/// Offscreen rendering (ImageRenderer) cannot draw ScrollView/Menu; this flag swaps them for plain stacks.
private struct OffscreenKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var offscreen: Bool { get { self[OffscreenKey.self] } set { self[OffscreenKey.self] = newValue } } }

struct Scroll<C: View>: View {
    var axis: Axis.Set = .vertical
    @ViewBuilder var content: C
    @Environment(\.offscreen) var off
    var body: some View {
        if off { if axis == .horizontal { HStack(alignment: .top, spacing: 0) { content }.fixedSize().frame(width: 1440 - 2 * Theme.pagePad, alignment: .leading).clipped() } else { VStack(spacing: 0) { content }.frame(maxHeight: .infinity, alignment: .top) } }
        else { ScrollView(axis, showsIndicators: false) { content } }
    }
}

struct CachedImage: View {
    let ref: ImageRef?
    @EnvironmentObject var lib: LibraryModel
    @Local private var img: NSImage?

    init(ref: ImageRef?) {
        self.ref = ref
        // First frame straight from the disk cache: no placeholder flash on a cold (or offline) start.
        _img = Local(wrappedValue: ref.flatMap { ImageCache.shared.cached($0) }.flatMap { NSImage(data: $0) })
    }

    var body: some View {
        ZStack {
            Theme.card
            if let i = img { Image(nsImage: i).resizable().scaledToFill().transition(.opacity) }
        }
        .clipped()
        .task(id: ref?.cacheKey) {
            if img != nil { return }
            let i = await lib.image(ref)
            withAnimation(.easeOut(duration: 0.25)) { img = i }
        }
    }
}

/// Ambient Aura: the hovered show's key art, blurred and desaturated, glowing behind the library.
struct AuraBackground: View {
    @EnvironmentObject var lib: LibraryModel
    var body: some View {
        ZStack {
            Theme.obsidian
            if let h = lib.hovered ?? lib.detail?.series {
                // overlay on a flexible clear view: the image must never drive the window's layout size
                Color.clear.overlay(
                    CachedImage(ref: h.backdrop(780) ?? h.poster(360))
                        .saturation(0.72).blur(radius: 90).opacity(0.42).scaleEffect(1.25)
                ).clipped().id(h.Id).transition(.opacity)
            }
            LinearGradient(colors: [Theme.obsidian.opacity(0.15), Theme.obsidian.opacity(0.85)], startPoint: .top, endPoint: .bottom)
        }
        .animation(.easeInOut(duration: 0.6), value: lib.hovered?.Id)
        .ignoresSafeArea()
    }
}

struct LibraryRoot: View {
    @EnvironmentObject var lib: LibraryModel
    var openFile: () -> Void

    var body: some View {
        ZStack {
            AuraBackground()
            if lib.server == nil {
                Welcome(openFile: openFile)
            } else if let d = lib.detail {
                DetailView(d: d)
            } else if let p = lib.library {
                LibraryGrid(page: p)
            } else {
                HomeView(openFile: openFile)
            }
        }
        .foregroundStyle(Theme.text)
        .frame(minWidth: 960, minHeight: 620)
        .sheet(isPresented: $lib.showLogin) { LoginSheet().environmentObject(lib) }
    }
}

struct Welcome: View {
    @EnvironmentObject var lib: LibraryModel
    var openFile: () -> Void
    var body: some View {
        VStack(spacing: 18) {
            Text("Aroha").font(.system(size: 40, weight: .light)).tracking(6)
            Text("深夜独立放映室").foregroundStyle(Theme.dim)
            HStack(spacing: 12) {
                Button("连接 Emby 服务器") { lib.showLogin = true }.buttonStyle(AmberButton())
                Button("打开本地文件…", action: openFile).buttonStyle(GhostButton())
            }.padding(.top, 10)
            Text("也可以把视频文件拖进窗口").font(.caption).foregroundStyle(Theme.dim)
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var lib: LibraryModel
    @Environment(\.offscreen) var off
    var openFile: () -> Void

    var body: some View {
        Scroll {
            VStack(alignment: .leading, spacing: Theme.sectionGap) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if lib.servers.count > 1 && !off {
                        Menu {
                            ForEach(lib.servers, id: \.id) { sv in
                                Button { lib.select(sv) } label: {
                                    if sv.id == lib.server?.id { Label(sv.name, systemImage: "checkmark") } else { Text(sv.name) }
                                }
                            }
                        } label: { Text(lib.server?.name ?? "").font(.system(size: 22, weight: .semibold)) }
                            .menuStyle(.borderlessButton).fixedSize()
                    } else {
                        Text(lib.server?.name ?? "").font(.system(size: 22, weight: .semibold))
                    }
                    Text(lib.server?.userName ?? "").foregroundStyle(Theme.dim)
                    if lib.offline { Label("离线 · 显示本地快照", systemImage: "wifi.slash").font(.caption).foregroundStyle(Theme.warn) }
                    else if lib.refreshing { ProgressView().controlSize(.small) }
                    Spacer()
                    SearchField()
                    Button("打开文件…", action: openFile).buttonStyle(GhostButton())
                    if !off { Menu {
                        Button("刷新") { lib.refresh() }
                        Button("登录其他服务器…") { lib.showLogin = true }
                        Divider()
                        Button("退出登录") { lib.logout() }
                    } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).frame(width: 28) }
                }
                if let hits = lib.searchHits {
                    SearchResults(hits: hits)
                } else {
                if let v = lib.home.views, !v.isEmpty {
                    Section(title: "媒体库") {
                        ForEach(v) { it in LibraryCard(item: it) }
                    }
                }
                if !lib.home.resume.isEmpty {
                    Section(title: "继续观看") {
                        ForEach(lib.home.resume) { it in ResumeCard(item: it) }
                    }
                }
                if !lib.home.latest.isEmpty {
                    Section(title: "最近添加") {
                        ForEach(lib.home.latest) { it in PosterCard(item: it) }
                    }
                }
                if lib.home.resume.isEmpty && lib.home.latest.isEmpty {
                    Text(lib.refreshing ? "正在同步…" : (lib.lastError ?? "这里还没有内容")).foregroundStyle(Theme.dim).padding(.top, 60)
                }
                }
            }
            .padding(.horizontal, Theme.pagePad).padding(.top, 44).padding(.bottom, 40)
        }
    }
}

struct Section<C: View>: View {
    let title: String
    @ViewBuilder var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text.opacity(0.9))
            Scroll(axis: .horizontal) {
                HStack(alignment: .top, spacing: Theme.cardGap) { content }.padding(.vertical, 10)
            }
        }
    }
}

struct SearchField: View {
    @EnvironmentObject var lib: LibraryModel
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: lib.searching ? "hourglass" : "magnifyingglass").foregroundStyle(Theme.dim).font(.system(size: 12))
            TextField(lib.servers.count > 1 ? "搜索全部服务器" : "搜索", text: $lib.searchText)
                .textFieldStyle(.plain).frame(width: 180)
                .onChange(of: lib.searchText) { _, v in lib.search(v) }
                .onExitCommand { lib.clearSearch() }
            if !lib.searchText.isEmpty {
                Button { lib.clearSearch() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.dim) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairline))
    }
}

struct SearchResults: View {
    let hits: [LibraryModel.SearchHit]
    @EnvironmentObject var lib: LibraryModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(hits.isEmpty ? (lib.searching ? "正在搜索…" : "没有找到") : "搜索结果 \(hits.count)")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text.opacity(0.9))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 170), spacing: Theme.cardGap, alignment: .top)],
                      alignment: .leading, spacing: 26) {
                ForEach(hits) { h in
                    VStack(alignment: .leading, spacing: 2) {
                        PosterCard(item: h.item, action: { lib.openHit(h) })
                        if lib.servers.count > 1 {
                            Text(h.server.name).font(.system(size: 10.5)).foregroundStyle(Theme.amber.opacity(0.8))
                        }
                    }
                }
            }
        }
    }
}

struct LibraryCard: View {
    let item: EmbyItem
    @EnvironmentObject var lib: LibraryModel
    @Local private var hover = false
    var body: some View {
        Button { lib.openLibrary(item) } label: {
            ZStack(alignment: .bottomLeading) {
                CachedImage(ref: item.poster(480))
                    .frame(width: 220, height: 124)
            }
            .frame(width: 220, height: 124)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(hover ? Theme.amber.opacity(0.6) : Theme.hairline))
        }
        .buttonStyle(.plain)
        .help(item.Name ?? "")
        .scaleEffect(hover ? 1.03 : 1).animation(.easeOut(duration: 0.2), value: hover)
        .onHover { hover = $0 }
    }
}

struct LibraryGrid: View {
    let page: LibraryPage
    @EnvironmentObject var lib: LibraryModel
    var body: some View {
        Scroll {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Button { lib.goBack() } label: { Label("首页", systemImage: "chevron.left") }.buttonStyle(GhostButton())
                    Text(page.view.Name ?? "").font(.system(size: 22, weight: .semibold))
                    Text(page.items.isEmpty ? "" : "\(page.total ?? page.items.count) 部").foregroundStyle(Theme.dim)
                    Spacer()
                }
                if page.items.isEmpty {
                    Text("正在加载…").foregroundStyle(Theme.dim).padding(.top, 40)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 170), spacing: Theme.cardGap, alignment: .top)],
                              alignment: .leading, spacing: 26) {
                        ForEach(Array(page.items.enumerated()), id: \.element.Id) { i, it in
                            PosterCard(item: it).onAppear { if i >= page.items.count - 12 { lib.loadMore() } }
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.pagePad).padding(.top, 44).padding(.bottom, 40)
        }
    }
}

struct ResumeCard: View {
    let item: EmbyItem
    @EnvironmentObject var lib: LibraryModel
    @Local private var hover = false
    var body: some View {
        Button { lib.onPlay?(item) } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomLeading) {
                    CachedImage(ref: item.still()).frame(width: 300, height: 169)
                    GeometryReader { g in
                        Rectangle().fill(Theme.amber).frame(width: g.size.width * item.progress, height: 3)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
                .frame(width: 300, height: 169)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(hover ? Theme.amber.opacity(0.6) : Theme.hairline))
                Text(item.displayTitle).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(item.subtitle).font(.system(size: 11.5)).foregroundStyle(Theme.dim).lineLimit(1)
            }.frame(width: 300, alignment: .leading)
        }
        .buttonStyle(.plain)
        .scaleEffect(hover ? 1.02 : 1).animation(.easeOut(duration: 0.2), value: hover)
        .onHover { h in hover = h; lib.hovered = h ? item : (lib.hovered?.Id == item.Id ? nil : lib.hovered) }
    }
}

struct PosterCard: View {
    let item: EmbyItem
    var action: (() -> Void)? = nil
    @EnvironmentObject var lib: LibraryModel
    @Local private var hover = false
    var body: some View {
        Button { if let action { action() } else { lib.open(item) } } label: {
            VStack(alignment: .leading, spacing: 8) {
                CachedImage(ref: item.poster()).frame(width: 160, height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    // BD case: thin spine highlight + hairline frame
                    .overlay(alignment: .leading) { Rectangle().fill(Color.white.opacity(0.10)).frame(width: 3) }
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(hover ? Theme.amber.opacity(0.6) : Theme.hairline))
                    .shadow(color: .black.opacity(0.5), radius: hover ? 18 : 8, y: hover ? 10 : 4)
                Text(item.isEpisode ? (item.SeriesName ?? item.Name ?? "") : (item.Name ?? "")).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                Text(item.ProductionYear.map(String.init) ?? "").font(.system(size: 11)).foregroundStyle(Theme.dim)
            }.frame(width: 160, alignment: .leading)
        }
        .buttonStyle(.plain)
        .scaleEffect(hover ? 1.035 : 1).offset(y: hover ? -8 : 0).animation(.easeOut(duration: 0.22), value: hover)
        .onHover { h in hover = h; lib.hovered = h ? item : (lib.hovered?.Id == item.Id ? nil : lib.hovered) }
    }
}

struct DetailView: View {
    let d: SeriesDetail
    @EnvironmentObject var lib: LibraryModel
    @Local private var season: String?

    var seasonId: String? { season ?? lib.nextUp(d)?.SeasonId ?? d.seasons.first?.Id }

    var body: some View {
        GeometryReader { g in content(width: g.size.width) }
            .ignoresSafeArea(edges: .top)
            .onAppear { lib.hovered = nil }
    }

    func content(width: CGFloat) -> some View {
        Scroll {
            VStack(alignment: .leading, spacing: 22) {
                ZStack(alignment: .bottomLeading) {
                    // Hero: the show's backdrop fading into the room's obsidian.
                    Color.clear.frame(height: 420).frame(maxWidth: .infinity)
                        .overlay(CachedImage(ref: d.series.backdrop(1600) ?? d.series.poster(720)))
                        .clipped()
                        .overlay(LinearGradient(colors: [Theme.obsidian.opacity(0.25), Theme.obsidian.opacity(0.55), Theme.obsidian],
                                                startPoint: .top, endPoint: .bottom))
                        .overlay(LinearGradient(colors: [Theme.obsidian.opacity(0.85), .clear], startPoint: .leading, endPoint: .trailing))
                    HStack(alignment: .bottom, spacing: 28) {
                        CachedImage(ref: d.series.poster()).frame(width: 180, height: 270).clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairlineStrong))
                            .shadow(color: .black.opacity(0.6), radius: 24, y: 12)
                        VStack(alignment: .leading, spacing: 12) {
                            Text(d.series.Name ?? "").font(.system(size: 40, weight: .bold)).lineLimit(2)
                            Text([d.series.ProductionYear.map(String.init), "\(d.episodes.values.reduce(0) { $0 + $1.count }) 集"].compactMap { $0 }.joined(separator: " · "))
                                .font(Theme.mono(12)).foregroundStyle(Theme.dim)
                            Text(d.series.Overview ?? "").font(.system(size: 13)).foregroundStyle(Theme.text.opacity(0.82)).lineSpacing(4).lineLimit(4)
                                .frame(maxWidth: 720, alignment: .leading)
                            if let n = lib.nextUp(d) {
                                Button { lib.onPlay?(n) } label: {
                                    Label((n.resumeSeconds > 0 ? "继续播放" : "播放") + " 第 \(n.IndexNumber ?? 1) 话", systemImage: "play.fill")
                                }.buttonStyle(AmberButton()).padding(.top, 4)
                            }
                        }
                    }
                    .padding(.horizontal, Theme.pagePad).padding(.bottom, 8)
                }
                .overlay(alignment: .topLeading) {
                    Button { lib.goBack() } label: { Label(lib.library?.view.Name ?? "首页", systemImage: "chevron.left") }.buttonStyle(GhostButton())
                        .padding(.leading, Theme.pagePad).padding(.top, 40)
                }
                VStack(alignment: .leading, spacing: 14) {
                    if d.seasons.count > 1 {
                        HStack(spacing: 8) {
                            ForEach(d.seasons) { s in
                                Button(s.Name ?? "季") { season = s.Id }.buttonStyle(ChipButton(on: s.Id == seasonId))
                            }
                        }
                    }
                    VStack(spacing: 2) {
                        ForEach((d.episodes[seasonId ?? "_"] ?? d.episodes.values.first ?? [])) { e in EpisodeRow(e: e) }
                    }
                }
                .padding(.horizontal, Theme.pagePad - 10)
            }
            .padding(.bottom, 32)
            .frame(width: width, alignment: .leading)
        }
    }
}

/// Episode names that only repeat the number or are a release file name carry no information — hide them.
func cleanEpisodeName(_ name: String?, _ index: Int?) -> String? {
    guard let n = name?.trimmingCharacters(in: .whitespaces), !n.isEmpty else { return nil }
    let lower = n.lowercased()
    let junk = ["1080p", "720p", "2160p", "web-dl", "webrip", "bdrip", "x264", "x265", "h.264", "h.265", "hevc", "aac", ".mkv", ".mp4"]
    if junk.contains(where: { lower.contains($0) }) { return nil }
    if lower.range(of: #"s\d{1,2}e\d{1,3}"#, options: .regularExpression) != nil { return nil }
    if let i = index, [ "第 \(i) 集", "第\(i)集", "第 \(i) 话", "第\(i)话", "episode \(i)", "ep\(i)", "\(i)"].contains(lower) { return nil }
    return n
}

struct EpisodeRow: View {
    let e: EmbyItem
    @EnvironmentObject var lib: LibraryModel
    @Local private var hover = false
    var body: some View {
        Button { lib.onPlay?(e) } label: {
            HStack(spacing: 16) {
                ZStack(alignment: .bottomLeading) {
                    CachedImage(ref: e.still(320)).frame(width: 160, height: 90)
                    if e.progress > 0 && !(e.UserData?.Played ?? false) {
                        Rectangle().fill(Theme.amber).frame(width: 160 * e.progress, height: 2.5)
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 4) {
                    Text("第 \(e.IndexNumber ?? 0) 话").font(Theme.mono(11.5)).foregroundStyle(Theme.amber.opacity(0.85))
                    if let name = cleanEpisodeName(e.Name, e.IndexNumber) {
                        Text(name).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                    }
                    Text(e.Overview ?? "").font(.system(size: 11.5)).foregroundStyle(Theme.dim).lineLimit(2)
                }
                Spacer()
                if let r = e.RunTimeTicks { Text("\(Int(Double(r) / 600_000_000)) 分").font(Theme.mono(11.5)).foregroundStyle(Theme.dim) }
                if e.UserData?.Played ?? false { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.amber.opacity(0.7)) }
            }
            .padding(10)
            .background(hover ? Color.white.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct LoginSheet: View {
    @EnvironmentObject var lib: LibraryModel
    @Local private var url = ""
    @Local private var user = ""
    @Local private var pw = ""
    @Local private var busy = false
    @Local private var err: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("连接 Emby 服务器").font(.system(size: 17, weight: .semibold))
            TextField("服务器地址（https://emby.example.com）", text: $url).textFieldStyle(.roundedBorder)
            TextField("用户名", text: $user).textFieldStyle(.roundedBorder)
            SecureField("密码", text: $pw).textFieldStyle(.roundedBorder)
            Text("令牌只保存在本机，只有你的账户能读取。").font(.caption).foregroundStyle(.secondary)
            if let e = err { Text(e).font(.caption).foregroundStyle(Theme.bad) }
            HStack {
                Spacer()
                Button("取消") { lib.showLogin = false }
                Button(busy ? "连接中…" : "登录") {
                    busy = true; err = nil
                    Task { err = await lib.login(url: url, user: user, password: pw); busy = false }
                }.keyboardShortcut(.defaultAction).disabled(busy || url.isEmpty || user.isEmpty)
            }
        }
        .padding(22).frame(width: 420)
    }
}

struct AmberButton: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .semibold)).padding(.horizontal, 18).padding(.vertical, 9)
            .background(Theme.amber.opacity(c.isPressed ? 0.75 : 1), in: RoundedRectangle(cornerRadius: 10)).foregroundStyle(Theme.amberInk)
    }
}
struct GhostButton: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 12.5)).padding(.horizontal, 12).padding(.vertical, 6)
            .background(Color.white.opacity(c.isPressed ? 0.12 : 0.06), in: Capsule())
            .overlay(Capsule().stroke(Theme.hairline)).foregroundStyle(Theme.text)
    }
}
struct ChipButton: ButtonStyle {
    let on: Bool
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 12, weight: on ? .semibold : .regular)).padding(.horizontal, 12).padding(.vertical, 5)
            .background(on ? Theme.amber.opacity(0.2) : Color.white.opacity(0.05), in: Capsule())
            .overlay(Capsule().stroke(on ? Theme.amber.opacity(0.6) : Theme.hairline))
            .foregroundStyle(on ? Theme.amber : Theme.text)
    }
}
