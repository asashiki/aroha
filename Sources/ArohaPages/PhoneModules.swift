import Foundation
import Observation

/// What can be switched on in the phone's app, and which of it the bottom bar and the player's control bar hold.
@MainActor @Observable
public final class PhoneModules {
    public enum Module: Hashable, Sendable {
        case danmaku, together, watching, downloads, favorites
        /// One that was installed, by the id in its manifest.
        case script(String)

        /// Those that are part of the app.
        public static let own: [Module] = [.danmaku, .together, .watching, .downloads, .favorites]

        var id: String {
            switch self {
            case .danmaku: "danmaku"
            case .together: "together"
            case .watching: "watching"
            case .downloads: "downloads"
            case .favorites: "favorites"
            case .script(let id): "script:" + id
            }
        }

        init?(id: String) {
            if let own = Self.own.first(where: { $0.id == id }) { self = own } else if id.hasPrefix("script:") { self = .script(String(id.dropFirst(7))) } else { return nil }
        }
    }

    /// A page the bottom bar can hold. 模块 always stands at its end and is not one of them.
    public enum Page: Hashable, Sendable {
        case home, libraries, settings, module(Module)

        public var id: String {
            switch self {
            case .home: "home"
            case .libraries: "libraries"
            case .settings: "settings"
            case .module(let module): module.id
            }
        }

        init?(id: String) {
            switch id {
            case "home": self = .home
            case "libraries": self = .libraries
            case "settings": self = .settings
            default:
                guard let module = Module(id: id) else { return nil }
                self = .module(module)
            }
        }
    }

    /// What a window has room for. Its size alone decides: an iPad app beside another is laid out like a phone's, and a phone
    /// that unfolds like an iPad's.
    public struct Window: Equatable, Sendable {
        /// The bar stands at the left, and the modules come out beside it.
        public let isWide: Bool
        public let barRoom: Int, playerRoom: Int

        public init(width: Double, height: Double) {
            let least = min(width, height)
            isWide = width >= 640 && height >= 480
            // At the left it has to end above the search button. At the foot each page needs the width of its name.
            barRoom = isWide ? min(max(Int((height - 182) / 62) - 1, 3), 7) : min(max(Int((least - 104) / 72) - 1, 3), 5)
            playerRoom = least >= 480 ? 6 : 3
        }
    }

    public var window = Window(width: 0, height: 0)
    static let barKey = "shell.bar", playerKey = "player.slots"
    static func key(_ module: Module) -> String { "module.\(module.id).on" }

    /// 弹幕, 一起看 and 追番 keep theirs elsewhere.
    public struct Switch {
        let get: @MainActor () -> Bool, set: @MainActor (Bool) -> Void
        public init(get: @escaping @MainActor () -> Bool, set: @escaping @MainActor (Bool) -> Void) { self.get = get; self.set = set }
    }

    /// What was installed, and what each of it is made for. The switches are kept where the modules are.
    public struct Scripts {
        public var all: @MainActor () -> [String]
        public var isOn: @MainActor (String) -> Bool
        public var set: @MainActor (String, Bool) -> Void
        public var hasPage: @MainActor (String) -> Bool
        public var worksInPlayer: @MainActor (String) -> Bool
        /// It does its work when asked to, so that being on alone changes nothing.
        public var isTool: @MainActor (String) -> Bool

        public init(all: @escaping @MainActor () -> [String], isOn: @escaping @MainActor (String) -> Bool, set: @escaping @MainActor (String, Bool) -> Void,
                    hasPage: @escaping @MainActor (String) -> Bool, worksInPlayer: @escaping @MainActor (String) -> Bool,
                    isTool: @escaping @MainActor (String) -> Bool) {
            self.all = all; self.isOn = isOn; self.set = set; self.hasPage = hasPage; self.worksInPlayer = worksInPlayer; self.isTool = isTool
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let danmaku: Switch
    @ObservationIgnored private let together: Switch
    @ObservationIgnored private let watching: Switch
    @ObservationIgnored private let scripts: Scripts
    private var on: Set<Module>
    private var barPages: [Page]
    private var playerModules: [Module]

    public init(danmaku: Switch, together: Switch, watching: Switch, scripts: Scripts, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.danmaku = danmaku
        self.together = together
        self.watching = watching
        self.scripts = scripts
        on = Set([.downloads, .favorites].filter { defaults.bool(forKey: Self.key($0)) })
        barPages = defaults.stringArray(forKey: Self.barKey)?.compactMap(Page.init) ?? [.home, .libraries]
        playerModules = (defaults.stringArray(forKey: Self.playerKey) ?? []).compactMap(Module.init)
    }

    public var all: [Module] { Module.own + scripts.all().map(Module.script) }

    public func hasPage(_ module: Module) -> Bool {
        switch module {
        case .danmaku, .together: false
        case .watching, .downloads, .favorites: true
        case .script(let id): scripts.hasPage(id)
        }
    }

    public func worksInPlayer(_ module: Module) -> Bool {
        switch module {
        case .danmaku, .together: true
        case .watching, .downloads, .favorites: false
        case .script(let id): scripts.worksInPlayer(id)
        }
    }

    /// Whether a tap in the player's control bar shows its options, where its work is begun, instead of switching it.
    public func isTool(_ module: Module) -> Bool {
        switch module {
        case .together: true
        case .script(let id): scripts.isTool(id)
        default: false
        }
    }

    // MARK: Switches

    public func isOn(_ module: Module) -> Bool {
        switch module {
        case .danmaku: danmaku.get()
        case .together: together.get()
        case .watching: watching.get()
        case .script(let id): scripts.isOn(id)
        default: on.contains(module)
        }
    }

    public func set(_ module: Module, on isOn: Bool) {
        switch module {
        case .danmaku: danmaku.set(isOn)
        case .together: together.set(isOn)
        case .watching: watching.set(isOn)
        case .script(let id): scripts.set(id, isOn)
        default:
            if isOn { on.insert(module) } else { on.remove(module) }
            defaults.set(isOn, forKey: Self.key(module))
        }
    }

    // MARK: The bottom bar

    /// What stands before 模块. The page of a module that is off or gone is left out, and is back when that is.
    public var bar: [Page] { Array(openPages.prefix(window.barRoom)) }
    /// Also those that only a larger window has room for.
    private var openPages: [Page] { barPages.filter(opens) }

    /// Whether there is a page to go to.
    public func opens(_ page: Page) -> Bool {
        if case .module(let module) = page { hasPage(module) && isOn(module) } else { true }
    }

    /// Puts a page into the bar, or moves it there. In a full bar it takes the place of the one at `index`, or of the last.
    /// A module that is off is switched on by it.
    public func put(_ page: Page, at index: Int? = nil) {
        if case .module(let module) = page, !hasPage(module) { return }
        // Before the switch: a module that was in the bar earlier would come back and push another page out.
        var pages = bar.filter { $0 != page }
        let more = openPages.dropFirst(window.barRoom).filter { $0 != page }
        if case .module(let module) = page, !isOn(module) { set(module, on: true) }
        let place = min(max(index ?? pages.count, 0), pages.count)
        if pages.count < window.barRoom { pages.insert(page, at: place) } else { pages[min(place, pages.count - 1)] = page }
        keep(pages + more)
    }

    public func takeOut(_ page: Page) { keep(openPages.filter { $0 != page }) }

    private func keep(_ pages: [Page]) {
        barPages = pages
        defaults.set(pages.map(\.id), forKey: Self.barKey)
    }

    // MARK: The player's control bar

    /// What the player's control bar holds. A module that is off stays there, dimmed: a tap switches it on.
    public var inPlayer: [Module] { Array(playerModules.filter(worksInPlayer).prefix(window.playerRoom)) }

    /// False when there is no room left: nothing there gives way by itself.
    @discardableResult public func putInPlayer(_ module: Module) -> Bool {
        if inPlayer.contains(module) { return true }
        guard worksInPlayer(module), inPlayer.count < window.playerRoom else { return false }
        keepInPlayer(inPlayer + [module])
        return true
    }

    public func takeOutOfPlayer(_ module: Module) { keepInPlayer(playerModules.filter { worksInPlayer($0) && $0 != module }) }

    private func keepInPlayer(_ modules: [Module]) {
        playerModules = modules
        defaults.set(modules.map(\.id), forKey: Self.playerKey)
    }
}
