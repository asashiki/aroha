import Foundation
import Observation

/// What can be switched on in the phone's app, and which of it the bottom bar and the player's control bar hold.
@MainActor @Observable
public final class PhoneModules {
    public enum Module: String, CaseIterable, Sendable {
        case danmaku, watching, downloads, favorites

        /// The others work inside the player and have a button there.
        public var hasPage: Bool { self != .danmaku }
    }

    /// A page the bottom bar can hold. 模块 always stands at its end and is not one of them.
    public enum Page: Hashable, Sendable {
        case home, libraries, settings, module(Module)

        public var id: String {
            switch self {
            case .home: "home"
            case .libraries: "libraries"
            case .settings: "settings"
            case .module(let module): module.rawValue
            }
        }

        init?(id: String) {
            switch id {
            case "home": self = .home
            case "libraries": self = .libraries
            case "settings": self = .settings
            default:
                guard let module = Module(rawValue: id) else { return nil }
                self = .module(module)
            }
        }
    }

    public static let barRoom = 3, playerRoom = 3
    static let barKey = "shell.bar", playerKey = "player.slots"
    static func key(_ module: Module) -> String { "module.\(module.rawValue).on" }

    /// 弹幕 keeps its switch with its other settings.
    public struct Switch {
        let get: @MainActor () -> Bool, set: @MainActor (Bool) -> Void
        public init(get: @escaping @MainActor () -> Bool, set: @escaping @MainActor (Bool) -> Void) { self.get = get; self.set = set }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let danmaku: Switch
    private var on: Set<Module>
    private var barPages: [Page]
    /// What the player's control bar holds. A module that is off stays there, dimmed: a tap switches it on.
    public private(set) var inPlayer: [Module]

    public init(danmaku: Switch, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.danmaku = danmaku
        on = Set(Module.allCases.filter { $0 != .danmaku && defaults.bool(forKey: Self.key($0)) })
        barPages = defaults.stringArray(forKey: Self.barKey)?.compactMap(Page.init) ?? [.home, .libraries]
        inPlayer = Array((defaults.stringArray(forKey: Self.playerKey) ?? []).compactMap(Module.init).filter { !$0.hasPage }.prefix(Self.playerRoom))
    }

    // MARK: Switches

    public func isOn(_ module: Module) -> Bool { module == .danmaku ? danmaku.get() : on.contains(module) }

    public func set(_ module: Module, on isOn: Bool) {
        guard module != .danmaku else { return danmaku.set(isOn) }
        if isOn { on.insert(module) } else { on.remove(module) }
        defaults.set(isOn, forKey: Self.key(module))
    }

    // MARK: The bottom bar

    /// What stands before 模块. The page of a module that is off is left out, and is back when it is switched on.
    public var bar: [Page] { Array(barPages.filter(opens).prefix(Self.barRoom)) }

    /// Whether there is a page to go to.
    public func opens(_ page: Page) -> Bool {
        if case .module(let module) = page { module.hasPage && isOn(module) } else { true }
    }

    /// Puts a page into the bar, or moves it there. In a full bar it takes the place of the one at `index`, or of the last.
    /// A module that is off is switched on by it.
    public func put(_ page: Page, at index: Int? = nil) {
        if case .module(let module) = page, !module.hasPage { return }
        // Before the switch: a module that was in the bar earlier would come back and push another page out.
        var pages = bar.filter { $0 != page }
        if case .module(let module) = page, !isOn(module) { set(module, on: true) }
        let place = min(max(index ?? pages.count, 0), pages.count)
        if pages.count < Self.barRoom { pages.insert(page, at: place) } else { pages[min(place, pages.count - 1)] = page }
        keep(pages)
    }

    public func takeOut(_ page: Page) { keep(bar.filter { $0 != page }) }

    private func keep(_ pages: [Page]) {
        barPages = pages
        defaults.set(pages.map(\.id), forKey: Self.barKey)
    }

    // MARK: The player's control bar

    /// False when there is no room left: nothing there gives way by itself.
    @discardableResult public func putInPlayer(_ module: Module) -> Bool {
        if inPlayer.contains(module) { return true }
        guard !module.hasPage, inPlayer.count < Self.playerRoom else { return false }
        keepInPlayer(inPlayer + [module])
        return true
    }

    public func takeOutOfPlayer(_ module: Module) { keepInPlayer(inPlayer.filter { $0 != module }) }

    private func keepInPlayer(_ modules: [Module]) {
        inPlayer = modules
        defaults.set(modules.map(\.rawValue), forKey: Self.playerKey)
    }
}
