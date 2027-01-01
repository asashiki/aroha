import ArohaCore
import ArohaDanmaku
import ArohaDesign
import ArohaPages
import ArohaPluginSDK
import SwiftUI

extension PhoneModules {
    static let shared = PhoneModules(
        danmaku: .init(get: { DanmakuStore.shared.enabled }, set: {
            DanmakuStore.shared.enabled = $0
            PluginHost.shared.danmaku = $0 ? DanmakuStore.shared : nil
        }),
        scripts: .init(all: { PluginHost.shared.entries.map(\.id) }, isOn: { PluginHost.shared.isEnabled($0) }, set: { PluginHost.shared.setEnabled($0, $1) },
                       hasPage: { needs($0, ["pages"]) },
                       worksInPlayer: { needs($0, ["subtitles", "player.buttons", "menu", "overlay.text", "markers", "tracks"]) }))

    /// By the manifest, because a script that has yet to start hasn't added anything.
    private static func needs(_ id: String, _ any: Set<String>) -> Bool { !any.isDisjoint(with: PluginHost.shared.manifest(id)?.requires ?? []) }
}

extension DanmakuStore: @retroactive DanmakuText {}

/// The app's own icons are drawn, those of installed modules are the system's.
struct Mark: View {
    enum Kind { case own(Glyph.Kind), system(String) }
    let kind: Kind
    let size: Double
    init(_ kind: Kind, size: Double) { self.kind = kind; self.size = size }

    var body: some View {
        switch kind {
        case .own(let glyph): Glyph(glyph, size: size)
        case .system(let name): Image(systemName: name).resizable().scaledToFit().fontWeight(.medium).padding(size * 0.09).frame(width: size, height: size)
        }
    }
}

@MainActor extension PhoneModules.Module {
    var title: String {
        switch self {
        case .danmaku: "弹幕"
        case .watching: "追番"
        case .downloads: "下载"
        case .favorites: "收藏"
        case .script(let id): PluginHost.shared.manifest(id)?.name ?? "模块"
        }
    }

    var about: String {
        switch self {
        case .danmaku: "在画面上显示大家发的弹幕"
        case .watching: "在追的番，接下来看哪一集"
        case .downloads: "存到本机，没网也能看"
        case .favorites: "点过爱心的剧和电影"
        case .script(let id): PluginHost.shared.manifest(id)?.summary ?? ""
        }
    }

    var mark: Mark.Kind {
        switch self {
        case .danmaku: .own(.danmaku)
        case .watching: .own(.watching)
        case .downloads: .own(.downloads)
        case .favorites: .own(.favorites)
        case .script(let id): .system(PluginHost.shared.manifest(id)?.symbol ?? "puzzlepiece.extension")
        }
    }

    /// Whether there is more to it than being on or off. An installed one can also be removed.
    var hasOptions: Bool { self != .watching && self != .favorites }
}

@MainActor extension PhoneModules.Page {
    var title: String {
        switch self {
        case .home: "首页"
        case .libraries: "媒体库"
        case .settings: "设置"
        case .module(let module): module.title
        }
    }

    var mark: Mark.Kind {
        switch self {
        case .home: .own(.home)
        case .libraries: .own(.library)
        case .settings: .own(.settings)
        case .module(let module): module.mark
        }
    }
}

// MARK: - Rows

extension EnvironmentValues {
    /// Rows are lower in the panel over a film.
    @Entry var hasLowRows = false
}

/// Rows that belong together, with a line between them.
struct OptionBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Theme.Panel.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}

struct OptionLine: View {
    var body: some View { Theme.Panel.ink.opacity(0.09).frame(height: 0.5) }
}

struct OptionTitle: View {
    let title: String
    var note: String?
    @Environment(\.hasLowRows) private var isLow

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: isLow ? 15 : 16)).foregroundStyle(Theme.Panel.text)
            if let note { Text(note).font(.system(size: isLow ? 12 : 13)).foregroundStyle(Theme.tertiaryText).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct OptionToggle: View {
    let title: String
    var note: String?
    @Binding var isOn: Bool
    @Environment(\.hasLowRows) private var isLow

    var body: some View {
        Toggle(isOn: $isOn) { OptionTitle(title: title, note: note) }
            .toggleStyle(SwitchStyle())
            .padding(.horizontal, isLow ? 12 : 14).padding(.vertical, isLow ? 5 : 8).frame(minHeight: isLow ? 46 : 52)
    }
}

struct OptionPick<Choice: Hashable>: View {
    let title: String
    var note: String?
    let choices: [(value: Choice, name: String)]
    @Binding var chosen: Choice
    @Environment(\.hasLowRows) private var isLow

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            OptionTitle(title: title, note: note)
            HStack(spacing: 0) {
                ForEach(choices, id: \.value) { choice in
                    let isOn = choice.value == chosen
                    Button { withAnimation(Motion.selection) { chosen = choice.value } } label: {
                        Text(choice.name).font(.system(size: isLow ? 13 : 14, weight: .medium)).lineLimit(1)
                            .foregroundStyle(Theme.Panel.text.opacity(isOn ? 1 : 0.76))
                            .frame(maxWidth: .infinity).frame(height: 34)
                            .background(Theme.Panel.ink.opacity(isOn ? 0.18 : 0), in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(3).background(Theme.Panel.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .padding(.horizontal, isLow ? 10 : 14).padding(.top, 11).padding(.bottom, 13)
    }
}

struct OptionButton: View {
    let title: String
    var note: String?
    var value: String?
    var isChosen = false
    var leads = false
    let action: () -> Void
    @Environment(\.hasLowRows) private var isLow

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                OptionTitle(title: title, note: note)
                if let value { Text(value).font(.system(size: 15)).foregroundStyle(Theme.tertiaryText) }
                if isChosen { Glyph(.check, size: 18).foregroundStyle(Theme.Panel.text) }
                if leads { Chevron() }
            }
            .padding(.horizontal, isLow ? 12 : 14).padding(.vertical, isLow ? 5 : 8).frame(minHeight: isLow ? 46 : 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// Leads further.
struct Chevron: View {
    var body: some View { Glyph(.back, size: 14).scaleEffect(x: -1).foregroundStyle(Theme.tertiaryText) }
}

/// The system's switch has a white knob, which can't be seen on the white accent of the default skin.
struct SwitchStyle: ToggleStyle {
    /// Without its label, which stands beside it already.
    var isBare = false

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            if !isBare { configuration.label }
            Knob(configuration: configuration)
        }
        .contentShape(Rectangle())
        .onTapGesture { flip(configuration) }
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
        .sensoryFeedback(.selection, trigger: configuration.isOn)
    }

    private func flip(_ configuration: Configuration) { withAnimation(Motion.selection) { configuration.isOn.toggle() } }

    private struct Knob: View {
        let configuration: Configuration
        @Environment(\.hasLowRows) private var isLow

        var body: some View {
            let height = isLow ? 26.0 : 31, isOn = configuration.isOn
            Capsule().fill(isOn ? Theme.accent : Theme.Panel.ink.opacity(0.18))
                .frame(width: isLow ? 42 : 51, height: height)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(isOn ? Theme.onAccent : Color.white).padding(2).frame(width: height, height: height)
                }
        }
    }
}

// MARK: - A module's options

/// The same among the modules and in the player.
struct ModuleOptions: View {
    let module: PhoneModules.Module
    /// Leads to the search for danmaku, where a film plays.
    var search: (() -> Void)?
    @AppStorage(DownloadsStore.cellularKey) private var usesCellular = false
    private var danmaku: DanmakuStore { .shared }

    var body: some View {
        let isOn = PhoneModules.shared.isOn(module)
        VStack(alignment: .leading, spacing: 12) {
            Text(module.about).font(.system(size: 14)).foregroundStyle(Theme.secondaryText).padding(.horizontal, 6)
            OptionBox { OptionToggle(title: "开启", isOn: Binding(get: { isOn }, set: { Shell.shared.set(module, on: $0) })) }
            own.opacity(isOn ? 1 : 0.35).disabled(!isOn).animation(Motion.appear, value: isOn)
            if case .script(let id) = module, search == nil { ScriptRemoval(id: id) }
        }
    }

    @ViewBuilder private var own: some View {
        switch module {
        case .danmaku:
            @Bindable var danmaku = danmaku
            if danmaku.status != .idle {
                OptionBox {
                    OptionButton(title: "重新加载", note: danmaku.statusLine) { danmaku.reload() }.disabled(danmaku.status == .loading)
                    if let search {
                        OptionLine()
                        OptionButton(title: "搜索弹幕", note: "没匹配上或不对，自己选", leads: true, action: search)
                    }
                }
            }
            OptionBox {
                OptionPick(title: "显示区域", choices: [(0.25, "1/4 屏"), (0.5, "半屏"), (0.75, "3/4 屏"), (1, "全屏")], chosen: $danmaku.area)
                OptionLine()
                OptionPick(title: "不透明度", choices: [(0.5, "50%"), (0.7, "70%"), (0.85, "85%"), (1, "100%")], chosen: $danmaku.opacity)
                OptionLine()
                OptionToggle(title: "避让字幕", isOn: $danmaku.avoidSubtitles)
                OptionLine()
                OptionToggle(title: "繁体转简体", isOn: $danmaku.simplifiedChinese)
                OptionLine()
                OptionToggle(title: "隐藏顶部弹幕", isOn: $danmaku.hideTop)
                OptionLine()
                OptionToggle(title: "隐藏底部弹幕", isOn: $danmaku.hideBottom)
                OptionLine()
                OptionToggle(title: "隐藏彩色弹幕", isOn: $danmaku.hideColored)
            }
        case .downloads:
            OptionBox {
                OptionToggle(title: "使用蜂窝网络", note: "关掉后，只在 Wi-Fi 下载",
                             isOn: Binding(get: { usesCellular }, set: { usesCellular = $0; DownloadsStore.shared.allow(cellular: $0) }))
            }
        case .script(let id): ScriptOptions(id: id, isInPlayer: search != nil)
        case .watching, .favorites: EmptyView()
        }
    }
}

/// Finds the danmaku by hand: first the work, then the episode.
struct DanmakuSearch: View {
    let done: () -> Void
    @Bindable private var danmaku = DanmakuStore.shared
    @State private var opened: Int?

    init(done: @escaping () -> Void) { self.done = done }

    var body: some View {
        HStack(spacing: 8) {
            Glyph(.search, size: 18).foregroundStyle(Theme.tertiaryText)
            TextField("片名", text: $danmaku.searchText).font(.system(size: 15)).foregroundStyle(Theme.Panel.text)
                .submitLabel(.search).autocorrectionDisabled().onSubmit(find)
            if danmaku.searching { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 12).frame(height: 42)
        .background(Theme.Panel.ink.opacity(0.09), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .task { if danmaku.results.isEmpty, !danmaku.searching { find() } }
        if let error = danmaku.searchError { Text(error).font(.system(size: 13)).foregroundStyle(Theme.warning).padding(.horizontal, 4) }
        ForEach(danmaku.results) { work in
            OptionBox {
                OptionButton(title: Self.name(work), value: "\(work.episodes.count) 集", leads: opened != work.id) {
                    withAnimation(Motion.appear) { opened = opened == work.id ? nil : work.id }
                }
                if opened == work.id {
                    LazyVStack(spacing: 0) {
                        ForEach(work.episodes) { episode in
                            OptionLine()
                            OptionButton(title: episode.title) {
                                danmaku.choose(anime: work, episode: episode)
                                done()
                            }
                        }
                    }
                }
            }
        }
    }

    private func find() {
        opened = nil
        danmaku.runSearch()
    }

    private static func name(_ work: DanmakuRelay.Anime) -> String {
        work.title.replacingOccurrences(of: "from dandan", with: "").trimmingCharacters(in: .whitespaces)
    }
}

extension DownloadsStore {
    /// What is being downloaded starts again under the new rule.
    fileprivate func allow(cellular: Bool) {
        let stopped = suspendAll()
        allowsCellular = cellular
        Task {
            await stopped.value
            startQueued()
        }
    }
}

// MARK: - Editing a page

/// Rows that can be dragged into another order and switched off.
struct SortBox: View {
    struct Row: Identifiable, Equatable { let id: String, title: String, isOn: Bool }

    let rows: [Row]
    let arrange: ([String]) -> Void
    let set: (String, Bool) -> Void
    @State private var held: (id: String, start: Double, moved: Double)?
    private static let height = 56.0

    var body: some View {
        let from = held.flatMap { held in rows.firstIndex { $0.id == held.id } }, to = from.map(target)
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                let isHeld = index == from
                HStack(spacing: 0) {
                    Toggle(isOn: Binding(get: { row.isOn }, set: { set(row.id, $0) })) {
                        Text(row.title).font(.system(size: 16)).foregroundStyle(Theme.Panel.text).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(SwitchStyle())
                    Glyph(.grip, size: 22).foregroundStyle(Theme.tertiaryText).frame(width: 48, height: Self.height)
                        .overlay { TouchArea(delay: 0, hold: { grip(row.id, $0, $1.y) }) }
                        .accessibilityElement().accessibilityLabel("排序 \(row.title)").accessibilityAddTraits(.isButton)
                        .accessibilityAdjustableAction { step(index, $0 == .increment ? 1 : -1) }
                }
                .padding(.leading, 14).frame(height: Self.height)
                .background { if isHeld { RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(Theme.surfaceHigh).shadow(color: Theme.shadow.opacity(0.45), radius: 14, y: 10) } }
                .overlay(alignment: .top) { if index > 0, !isHeld { OptionLine() } }
                .offset(y: isHeld ? moved(index) : shift(index, from, to))
                .animation(isHeld ? nil : Motion.reorder, value: to)
                .zIndex(isHeld ? 1 : 0)
            }
        }
        .background(Theme.Panel.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .sensoryFeedback(.selection, trigger: to)
    }

    private func moved(_ index: Int) -> Double {
        min(max(held?.moved ?? 0, -Double(index) * Self.height), Double(rows.count - 1 - index) * Self.height)
    }

    private func target(_ index: Int) -> Int { index + Int((moved(index) / Self.height).rounded()) }

    /// The others make room.
    private func shift(_ index: Int, _ from: Int?, _ to: Int?) -> Double {
        guard let from, let to else { return 0 }
        if index > from, index <= to { return -Self.height }
        return index < from && index >= to ? Self.height : 0
    }

    private func grip(_ id: String, _ phase: TouchArea.Phase, _ y: Double) {
        switch phase {
        case .began: held = (id, y, 0)
        case .moved: held?.moved = y - (held?.start ?? y)
        case .ended, .cancelled:
            guard let index = rows.firstIndex(where: { $0.id == id }) else { return held = nil }
            var ids = rows.map(\.id)
            if phase == .ended { ids.insert(ids.remove(at: index), at: target(index)) }
            withAnimation(Motion.reorder) {
                held = nil
                if ids != rows.map(\.id) { arrange(ids) }
            }
        }
    }

    private func step(_ index: Int, _ by: Int) {
        guard rows.indices.contains(index + by) else { return }
        var ids = rows.map(\.id)
        ids.swapAt(index, index + by)
        arrange(ids)
    }
}

/// The shelves and libraries of the home page.
struct HomeOptions: View {
    @Bindable private var shell = Shell.shared
    private var home: PhoneHome { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            OptionBox { OptionToggle(title: "推荐流", isOn: $shell.showsFeed) }
            OptionHeading("栏目")
            SortBox(rows: home.order.filter(\.isOffered).map { .init(id: $0.rawValue, title: $0.title, isOn: !home.isHidden($0)) },
                    arrange: { home.arrange($0.compactMap(PhoneHome.Shelf.init)) },
                    set: { id, isOn in if let shelf = PhoneHome.Shelf(rawValue: id) { home.set(shelf, hidden: !isOn) } })
            let added = PluginHost.shared.homeShelves
            if !added.isEmpty {
                OptionHeading("模块的栏目")
                OptionBox {
                    ForEach(added) { shelf in
                        if shelf.id != added.first?.id { OptionLine() }
                        OptionToggle(title: shelf.title ?? PhoneModules.Module.script(shelf.pluginId).title,
                                     isOn: Binding(get: { !home.isHidden(shelf.phoneKey) }, set: { home.set(shelf.phoneKey, hidden: !$0) }))
                    }
                }
            }
            if !ServerManager.shared.accounts.isEmpty {
                OptionHeading("显示哪些媒体库")
                LibraryOptions()
            }
        }
    }
}

extension HomeShelf {
    /// Named as on the Mac.
    var phoneKey: String { "plugin:" + id }
}

extension PhoneHome.Shelf {
    var title: String {
        switch self {
        case .resume: "继续观看"
        case .next: "追番"
        case .libraries: "媒体库"
        case .latest: "最近加入"
        }
    }

    /// 追番 is a module.
    @MainActor var isOffered: Bool { self != .next || PhoneModules.shared.isOn(.watching) }
}

/// Which libraries are shown, here and on the home page, and in which order.
struct LibraryOptions: View {
    private var store: LibraryStore { .shared }

    var body: some View {
        let accounts = ServerManager.shared.accounts
        VStack(alignment: .leading, spacing: 0) {
            ForEach(accounts) { account in
                let all = store.orderedLibraries(of: account.id, includeHidden: true), films = all.filter(\.holdsFilms)
                if accounts.count > 1 { OptionHeading(account.effectiveName) }
                SortBox(rows: films.map { .init(id: $0.id, title: $0.name, isOn: !store.isHidden($0)) },
                        arrange: { store.applyServerOrder($0 + all.filter { !$0.holdsFilms }.map(\.id), for: account.id) },
                        set: { id, isOn in if let library = films.first(where: { $0.id == id }) { store.setHidden(library, !isOn) } })
            }
        }
        .task { await store.load() }
    }
}

struct OptionHeading: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.tertiaryText)
            .padding(.horizontal, 6).padding(.top, 18).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
    }
}
