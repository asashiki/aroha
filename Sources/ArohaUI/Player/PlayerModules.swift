import SwiftUI
import ArohaCore
import ArohaPages
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// Where the module buttons of the player are: in the panel, floating over the film, or pinned to the control bar.
@MainActor @Observable
final class PlayerModules {
    static let shared = PlayerModules()
    /// More would reach the play button in the narrowest window.
    static let pinLimit = 3
    static let space = "aroha.player.chrome"

    struct Drag {
        let control: PlayerControl
        let fromBar: Bool
        var location: CGPoint
    }

    /// Modules that are off or removed stay in the list, so that they come back to their place.
    private var pins: [String] = []
    private(set) var floats = false
    /// Of the free space around the floating bar, from the top left.
    private(set) var position = UnitPoint.topTrailing
    var drag: Drag?
    @ObservationIgnored var barFrame = CGRect.zero

    private init() { reload() }

    func reload() {
        pins = LibraryStore.readStringList(.playerPinnedModules)
        floats = Settings.bool(.playerModulesFloat, default: false)
        let saved = LibraryStore.readStringList(.playerModulesPosition).compactMap(Double.init)
        position = saved.count == 2 ? UnitPoint(x: saved[0], y: saved[1]) : .topTrailing
    }

    static func shown(_ pins: [String], available: [String]) -> [String] {
        Array(pins.filter(available.contains).prefix(pinLimit))
    }

    private var movable: [PlayerControl] { PluginHost.shared.playerControls.filter { !$0.isFixed } }
    private var shownPins: [String] { Self.shown(pins, available: movable.map(\.id)) }

    var all: [PlayerControl] { movable }
    var pinned: [PlayerControl] { shownPins.compactMap { id in movable.first { $0.id == id } } }
    var loose: [PlayerControl] {
        let shown = shownPins
        return movable.filter { !shown.contains($0.id) }
    }
    var isFull: Bool { shownPins.count >= Self.pinLimit }
    /// With every module on the control bar there is nothing left to float.
    var showsFloatingBar: Bool { floats && !loose.isEmpty }

    func isPinned(_ id: String) -> Bool { shownPins.contains(id) }

    func pin(_ id: String) {
        guard !isFull, !pins.contains(id) else { return }
        pins.append(id)
        LibraryStore.writeStringList(.playerPinnedModules, pins)
    }

    func unpin(_ id: String) {
        pins.removeAll { $0 == id }
        LibraryStore.writeStringList(.playerPinnedModules, pins)
    }

    func setFloats(_ value: Bool) {
        floats = value
        UserDefaults.standard.set(value, forKey: SettingKey.playerModulesFloat.rawValue)
    }

    func move(to point: UnitPoint) {
        position = UnitPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
    }

    func savePosition() {
        LibraryStore.writeStringList(.playerModulesPosition, [position.x, position.y].map { String(Double($0)) })
    }

    func endDrag() {
        guard let drag else { return }
        self.drag = nil
        let isOverBar = barFrame.contains(drag.location)
        if drag.fromBar, !isOverBar { unpin(drag.control.id) }
        if !drag.fromBar, isOverBar { pin(drag.control.id) }
    }
}

// MARK: - One module

/// A module's own button. It can be dragged between the panel and the control bar.
private struct PlayerModuleButton: View {
    let control: PlayerControl
    let model: PlayerModel
    var style = PlayerControlStyle.icon
    var isOnBar = false

    var body: some View {
        let modules = PlayerModules.shared
        control.content(model)
            .environment(\.playerControlStyle, style)
            .simultaneousGesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .named(PlayerModules.space))
                    .onChanged { modules.drag = .init(control: control, fromBar: isOnBar, location: $0.location) }
                    .onEnded { _ in withAnimation(Motion.reorder) { modules.endDrag() } }
            )
            .contextMenu { PlayerModuleMenu(control: control) }
    }
}

private struct PlayerModuleMenu: View {
    let control: PlayerControl

    var body: some View {
        let modules = PlayerModules.shared
        if modules.isPinned(control.id) {
            Button("移出控制栏") { modules.unpin(control.id) }
        } else {
            Button("放到控制栏") { modules.pin(control.id) }.disabled(modules.isFull)
        }
    }
}

// MARK: - On the control bar

struct PlayerPinnedModules: View {
    let model: PlayerModel

    var body: some View {
        let modules = PlayerModules.shared
        let pinned = modules.pinned
        let showsSlot = modules.drag.map { !$0.fromBar } == true && !modules.isFull
        if !pinned.isEmpty || showsSlot {
            HStack(spacing: 6) {
                ForEach(pinned) { control in
                    PlayerModuleButton(control: control, model: model, isOnBar: true)
                        .opacity(modules.drag?.control.id == control.id ? 0.35 : 1)
                }
                if showsSlot {
                    RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                        .strokeBorder(Theme.Panel.ink.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .frame(width: 28, height: 28)
                }
                PlayerBarDivider()
            }
        }
    }
}

struct PlayerBarDivider: View {
    var body: some View {
        Rectangle().fill(Theme.Panel.ink.opacity(0.14)).frame(width: 1, height: 14).padding(.horizontal, 2)
    }
}

/// Opens the panel, or brings the floating bar back into it.
struct PlayerModulesButton: View {
    let chrome: PlayerChrome

    var body: some View {
        let modules = PlayerModules.shared
        if !modules.all.isEmpty {
            PlayerIconButton(symbol: "square.grid.2x2", tooltip: String(localized: "模块"), size: FontSize.heading,
                             active: chrome.showsModules || modules.showsFloatingBar, suppressTooltip: chrome.showsModules) {
                if modules.showsFloatingBar {
                    modules.setFloats(false)
                    chrome.showsModules = true
                } else {
                    chrome.showsModules.toggle()
                }
            }
        }
    }
}

// MARK: - Panel

/// Drawn in the player's window and not as a popover, because the modules open popovers of their own from it.
struct PlayerModulesPanel: View {
    let model: PlayerModel
    let chrome: PlayerChrome

    var body: some View {
        let modules = PlayerModules.shared
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text("模块").font(.system(size: FontSize.text, weight: .semibold))
                if !modules.loose.isEmpty {
                    PlayerSmallButton(symbol: "arrow.up.right", title: String(localized: "悬浮显示")) {
                        chrome.showsModules = false
                        modules.setFloats(true)
                    }
                }
                Spacer(minLength: 8)
                Text(modules.isFull ? "控制栏最多放 \(PlayerModules.pinLimit) 个" : "按住可拖到控制栏")
                    .font(.system(size: FontSize.footnote))
                    .foregroundStyle(Theme.Panel.ink.opacity(0.55))
            }
            .frame(height: 22)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(modules.all) { control in
                    if modules.isPinned(control.id) {
                        // Its live button is on the control bar. A second one would open the same popover twice.
                        PlayerControlLabel(control.title) {
                            Image(systemName: control.symbol).font(.system(size: FontSize.heading, weight: .medium)).frame(width: 28, height: 28)
                        }
                        .environment(\.playerControlStyle, .tile)
                        .opacity(0.38)
                        .contextMenu { PlayerModuleMenu(control: control) }
                    } else {
                        PlayerModuleButton(control: control, model: model, style: .tile)
                            .background(Theme.Panel.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                    }
                }
            }
        }
        .foregroundStyle(Theme.Panel.text)
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .frame(width: 316)
        .frostedPanel(cornerRadius: Radius.panel)
        .contentShape(RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
        .onTapGesture {}
        .onReceive(NotificationCenter.default.publisher(for: PlayerChrome.dismissIdlePopovers)) { _ in
            chrome.showsModules = false
        }
    }
}

private struct PlayerSmallButton: View {
    let symbol: String
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: FontSize.caption, weight: .semibold))
                .foregroundStyle(Theme.Panel.ink.opacity(hovering ? 1 : 0.72))
                .frame(width: 22, height: 22)
                .background(Theme.Panel.ink.opacity(hovering ? 0.12 : 0), in: RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

// MARK: - Floating bar

/// Hides with the controls. Stays clear of the control bar below and of the people of a room at the top right.
struct PlayerFloatingModules: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    @State private var size = CGSize.zero
    @State private var start: UnitPoint?

    var body: some View {
        let modules = PlayerModules.shared
        GeometryReader { geometry in
            // Below the title and a room's people, and not in the title bar, where a drag would move the window.
            let top: CGFloat = 52
            let free = CGSize(width: max(geometry.size.width - size.width - 40, 1),
                              height: max(geometry.size.height - size.height - top - 128, 1))
            HStack(spacing: 6) {
                HStack(spacing: 3) {
                    ForEach(0..<2, id: \.self) { _ in
                        VStack(spacing: 3) {
                            ForEach(0..<3, id: \.self) { _ in Circle().frame(width: 2.5, height: 2.5) }
                        }
                    }
                }
                    .foregroundStyle(Theme.Panel.ink.opacity(0.45))
                    .frame(width: 18, height: 28)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named(PlayerModules.space))
                            .onChanged { value in
                                let from = start ?? modules.position
                                start = from
                                modules.move(to: UnitPoint(x: from.x + value.translation.width / free.width,
                                                           y: from.y + value.translation.height / free.height))
                            }
                            .onEnded { _ in
                                start = nil
                                modules.savePosition()
                            }
                    )
                    .accessibilityElement()
                    .help("按住移动")
                    .accessibilityLabel("移动悬浮条")
                ForEach(modules.loose) { control in
                    PlayerModuleButton(control: control, model: model)
                }
                PlayerBarDivider()
                PlayerSmallButton(symbol: "arrow.down.left", title: String(localized: "收回面板")) {
                    modules.setFloats(false)
                    chrome.showsModules = true
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .fixedSize()
            .frostedPanel(cornerRadius: Radius.medium)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .offset(x: 20 + free.width * modules.position.x, y: top + free.height * modules.position.y)
        }
    }
}

/// What is being dragged, under the pointer.
struct PlayerModuleDragPreview: View {
    var body: some View {
        let modules = PlayerModules.shared
        if let drag = modules.drag {
            HStack(spacing: 6) {
                Image(systemName: drag.control.symbol).font(.system(size: FontSize.heading, weight: .medium))
                Text(!drag.fromBar && modules.isFull ? "最多放 \(PlayerModules.pinLimit) 个" : drag.control.title)
                    .font(.system(size: FontSize.body, weight: .medium))
            }
            .foregroundStyle(Theme.Panel.text)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .fixedSize()
            .frostedPanel(cornerRadius: Radius.small)
            .position(x: drag.location.x, y: drag.location.y - 26)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
