import Foundation
@preconcurrency import JavaScriptCore
import Observation
import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPlayer

// Pages of a script in places of the app's own: a button of the player with its panel, a shelf on the home page, a section
// on the page of a work. They are `ScriptPage`s like those in the sidebar, only the frame around them differs.

/// Whether a module's button in the player is lit.
@MainActor @Observable
final class ScriptButtonState {
    var isLit = false
}

extension ScriptPlugin {
    static let maxButtons = 3, maxShelves = 2, maxSections = 2

    func installPlaces(_ def: (String, Any) -> Void) {
        let button: @convention(block) (JSValue, JSValue, JSValue, JSValue) -> Void = { [weak self] id, title, symbol, fn in
            MainActor.assumeIsolated { self?.addButton(Self.text(id), Self.text(title), Self.text(symbol), fn, hasPanel: false) }
        }
        def("buttonAdd", button)

        let panel: @convention(block) (JSValue, JSValue, JSValue, JSValue) -> Void = { [weak self] id, title, symbol, event in
            MainActor.assumeIsolated { self?.addButton(Self.text(id), Self.text(title), Self.text(symbol), event, hasPanel: true) }
        }
        def("buttonPanel", panel)

        let light: @convention(block) (JSValue, JSValue) -> Void = { [weak self] id, isLit in
            MainActor.assumeIsolated { if let id = Self.text(id) { self?.buttonStates["button:" + id]?.isLit = isLit.toBool() } }
        }
        def("buttonLight", light)

        let home: @convention(block) (JSValue, JSValue, JSValue, JSValue) -> Void = { [weak self] id, title, layout, event in
            MainActor.assumeIsolated { self?.addShelf(Self.text(id), Self.text(title), isBlock: Self.text(layout) == "block", event) }
        }
        def("homeAdd", home)

        let detail: @convention(block) (JSValue, JSValue, JSValue, JSValue) -> Void = { [weak self] id, title, _, event in
            MainActor.assumeIsolated { self?.addSection(Self.text(id), Self.text(title), event) }
        }
        def("detailAdd", detail)
    }

    /// The prelude puts the place in front of the script's own id, so that ids need to be different only within one place.
    private func checked(_ id: String?, _ title: String?, _ place: String, capability: String, longest: Int, taken: [String], most: Int)
        -> (id: String, title: String, context: PluginContext)? {
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard manifest.requires?.contains(capability) == true else {
            refuse("\(capability): missing in requires")
            return nil
        }
        guard isStarting, let context, let id, id.hasPrefix(place), HostAccess.isPageId(String(id.dropFirst(place.count))), !taken.contains(id),
              taken.count < most, (1...longest).contains(title.count), title.unicodeScalars.count <= longest * 4 else {
            refuse("\(capability): needs its own id like \"week\" and a title of at most \(longest) characters, at most \(most), only while the script starts")
            return nil
        }
        return (id, title, context)
    }

    /// The system's symbol of that name, if it has one.
    static func known(_ symbol: String?) -> String? {
        symbol.flatMap { name in
            #if os(macOS)
            NSImage(systemSymbolName: name, accessibilityDescription: nil) == nil ? nil : name
            #else
            UIImage(systemName: name) == nil ? nil : name
            #endif
        }
    }
    private func symbol(_ name: String?) -> String { Self.known(name) ?? manifest.symbol }

    private func addButton(_ id: String?, _ title: String?, _ symbol: String?, _ fn: JSValue, hasPanel: Bool) {
        guard let (id, title, context) = checked(id, title, "button:", capability: "player.buttons", longest: 6,
                                                 taken: Array(buttonStates.keys), most: Self.maxButtons) else { return }
        let state = ScriptButtonState(), symbol = self.symbol(symbol), artwork = artwork
        buttonStates[id] = state
        let page = hasPanel ? makePage(id, fn, width: ScriptSubtitles.panelWidth) : nil
        if let page { embedded.append(page) }
        let name = "\(manifest.id).\(id.dropFirst("button:".count))"
        context.add(PlayerControl(id: name, title: title, symbol: symbol, order: 200) { [weak self] _ in
            ScriptPlayerButton(id: name, title: title, symbol: symbol, state: state, page: page, artwork: artwork) { self?.call(fn, []) }
        })
    }

    private func addShelf(_ id: String?, _ title: String?, isBlock: Bool, _ event: JSValue) {
        guard let (id, title, context) = checked(id, title, "home:", capability: "home", longest: 20,
                                                 taken: embedded.map(\.id).filter { $0.hasPrefix("home:") }, most: Self.maxShelves) else { return }
        let page = makePage(id, event, margin: PageView.shelfMargin, keeps: keeps)
        embedded.append(page)
        let manifest = manifest, artwork = artwork, host = context.host
        context.add(HomeShelf(id: "\(manifest.id).\(id.dropFirst("home:".count))", title: title, order: 200) {
            AnyView(ScriptShelfView(page: page, title: title, isBlock: isBlock, manifest: manifest, artwork: artwork, host: host)
                .id(ObjectIdentifier(page)))
        })
    }

    private func addSection(_ id: String?, _ title: String?, _ event: JSValue) {
        guard let (id, title, context) = checked(id, title, "detail:", capability: "detail", longest: 20,
                                                 taken: embedded.map(\.id).filter { $0.hasPrefix("detail:") }, most: Self.maxSections) else { return }
        let page = makePage(id, event, margin: 0, keeps: keeps)
        embedded.append(page)
        let manifest = manifest, artwork = artwork, host = context.host
        context.add(DetailSection(id: "\(manifest.id).\(id.dropFirst("detail:".count))", order: 200) { item in
            guard [.movie, .series, .season, .episode].contains(item.kind) else { return nil }
            return AnyView(ScriptSectionView(page: page, title: title, item: item, manifest: manifest, artwork: artwork, host: host)
                .id(ObjectIdentifier(page)))
        })
    }

    /// These views come and go while the user scrolls. Whoever shows records has to be asked each time all the same.
    private var keeps: Duration { manifest.access?.isEmpty == false ? .zero : .seconds(600) }
}

/// What a section on the page of a work is told about it: nothing of the server, its address or its numbers.
enum ScriptWork {
    @MainActor static func json(_ item: MediaItem, season: MediaItem?, works: WorkStore = .shared) -> String {
        let season = item.kind == .series ? season : nil
        var work: [String: Any] = ["kind": item.kind.rawValue, "title": item.title, "providerIds": item.providerIds, "genres": item.genres]
        work["originalTitle"] = item.originalTitle
        work["seriesTitle"] = item.seriesTitle
        work["year"] = item.year
        work["episode"] = item.kind == .episode ? item.index : nil
        work["season"] = item.kind == .season ? item.index : season?.index ?? item.parentIndex
        work["seasonProviderIds"] = season?.providerIds
        if let match = works.match(season ?? item), match.season != 0 { work["subject"] = match.subject }
        // Always in the same order: a page knows by this text whether it is about another work.
        return (try? JSONSerialization.data(withJSONObject: work, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

// MARK: - Views

/// Tells a page how wide it is and when it can be seen. The width is only known after the first layout.
private struct ScriptPlace: ViewModifier {
    let page: ScriptPage
    let artwork: ScriptArtwork
    var work: String?

    @Environment(\.pageRefresh) private var refresh
    @State private var width: CGFloat = 0
    @State private var isVisible = false
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, minHeight: 1, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { new in
                width = new
                if isShown { page.resize(new) } else { open() }
            }
            .onAppear {
                isVisible = true
                open()
            }
            .onDisappear {
                isVisible = false
                guard isShown else { return }
                isShown = false
                page.disappear()
            }
            .onChange(of: work) { _, work in if isShown { page.turn(to: work) } }
            .onChange(of: refresh) { page.reload() }
            .environment(\.pageArtwork, artwork)
            .environment(\.pageAttempt, page.attempt)
    }

    private func open() {
        guard isVisible, !isShown, width > 0 else { return }
        isShown = true
        page.appear(width: width, work: work)
    }
}

private struct ScriptPlaceError: View {
    let page: ScriptPage

    var body: some View {
        if let error = page.error {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(error).font(.system(size: FontSize.control)).foregroundStyle(Theme.secondaryText).lineLimit(3)
                Button("重试") { page.reload() }
                    .buttonStyle(.plain).font(.system(size: FontSize.control, weight: .medium)).foregroundStyle(Theme.accent)
            }
        }
    }
}

struct ScriptShelfView: View {
    let page: ScriptPage
    let title: String
    let isBlock: Bool
    let manifest: PluginManifest
    let artwork: ScriptArtwork
    let host: PluginHost
    @Environment(\.dimens) private var dimens
    private var margin: CGFloat { PageView.shelfMargin }

    /// The script had nothing to show.
    private var isEmpty: Bool { page.error == nil && page.content?.parts.isEmpty == true }

    var body: some View {
        VStack(alignment: .leading, spacing: dimens.headingGap) {
            if !isEmpty {
                HStack(spacing: 8) {
                    Text(title).font(.title3.weight(.semibold)).foregroundStyle(Theme.onBackground).lineLimit(1)
                    if page.content == nil, page.error == nil { ProgressView().controlSize(.small) }
                }
                .padding(.horizontal, margin)
                ScriptPlaceError(page: page).padding(.horizontal, margin)
                if let shown = page.content { parts(shown) }
            }
        }
        .modifier(ScriptPlace(page: page, artwork: artwork))
        // No gap where there is nothing.
        .padding(.bottom, isEmpty ? -(dimens.sectionSpacing + 8) : 0)
        .background { if manifest.access?.isEmpty == false { ScriptRecordChanges(page: page, manifest: manifest, host: host) } }
    }

    @ViewBuilder private func parts(_ shown: ScriptPage.Content) -> some View {
        let items = PageItems(shown.parts) { page.send(shown.revision, $0, $1) }
        if isBlock {
            VStack(alignment: .leading, spacing: 10) { items }.padding(.horizontal, margin)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: dimens.gutter) { items }
                    .padding(.horizontal, margin)
                    .padding(.vertical, 4)
            }
        }
    }
}

struct ScriptSectionView: View {
    let page: ScriptPage
    let title: String
    let item: MediaItem
    let manifest: PluginManifest
    let artwork: ScriptArtwork
    let host: PluginHost
    @Environment(\.detailSeason) private var season

    var body: some View {
        let work = ScriptWork.json(item, season: season)
        // While one page of a work slides over another, only one of them is what the script draws for.
        let shown = page.work == work ? page.content : nil
        VStack(alignment: .leading, spacing: 10) {
            if shown?.parts.isEmpty == false || (page.work == work && page.error != nil) {
                Text(title).font(.title3.weight(.semibold)).foregroundStyle(Theme.onBackground).lineLimit(1)
                ScriptPlaceError(page: page)
                if let shown { PageItems(shown.parts) { page.send(shown.revision, $0, $1) } }
            }
        }
        .modifier(ScriptPlace(page: page, artwork: artwork, work: work))
        .background { if manifest.access?.isEmpty == false { ScriptRecordChanges(page: page, manifest: manifest, host: host) } }
    }
}

struct ScriptPlayerButton: View {
    let id: String
    let title: String
    let symbol: String
    let state: ScriptButtonState
    /// nil: a click runs `action`.
    let page: ScriptPage?
    let artwork: ScriptArtwork
    let action: () -> Void

    @State private var isOpen = false
    @State private var isHovering = false

    var body: some View {
        let isLit = isOpen || state.isLit, shape = RoundedRectangle(cornerRadius: Radius.button, style: .continuous)
        Button { if page == nil { action() } else { isOpen.toggle() } } label: {
            PlayerControlLabel(title) {
                Image(systemName: symbol).font(.system(size: FontSize.heading, weight: .medium))
                    .foregroundStyle(isLit ? Theme.accent : Theme.Panel.ink.opacity(isHovering ? 1 : 0.88))
                    .frame(width: 28, height: 28)
                    .background(isLit ? Theme.accentSoft : isHovering ? Theme.Panel.ink.opacity(0.10) : .clear, in: shape)
                    .contentShape(shape)
            }
        }
        .buttonStyle(.plain)
        // The colours of the skin, as they are on something dark.
        .environment(\.colorScheme, .dark)
        .onHover { isHovering = $0 }
        .help(title)
        .accessibilityLabel(title)
        .popover(isPresented: $isOpen, arrowEdge: .top) {
            if let page { ScriptPanelView(page: page, artwork: artwork).padding(14).frostedPanel(cornerRadius: Radius.panel).presentationCompactAdaptation(.popover) }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("aroha.player.dismissIdlePopovers"))) { _ in isOpen = false }
        .onChange(of: isOpen) { _, isOpen in PlayerModel.shared.holdControls(id, isOpen) }
        .onDisappear { PlayerModel.shared.holdControls(id, false) }
    }
}
