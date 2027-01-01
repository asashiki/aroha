import ArohaCore
import Foundation
import Observation

/// Which shelves the phone's home page has, and in which order.
@MainActor @Observable
public final class PhoneHome {
    /// The first two are named as on the Mac.
    public enum Shelf: String, CaseIterable, Sendable {
        case resume = "continueWatching", next = "nextUp", libraries, latest
    }

    public static let shared = PhoneHome()

    @ObservationIgnored private let defaults: UserDefaults
    public private(set) var order: [Shelf]
    /// With whatever else is hidden under the same key.
    private var hidden: Set<String>

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = (defaults.stringArray(forKey: SettingKey.homeSectionOrder.rawValue) ?? []).compactMap(Shelf.init)
        order = saved + Shelf.allCases.filter { !saved.contains($0) }
        hidden = HomeModel.decodeHidden(defaults.string(forKey: SettingKey.homeHiddenSections.rawValue) ?? "")
    }

    public func isHidden(_ shelf: Shelf) -> Bool { isHidden(shelf.rawValue) }
    public func set(_ shelf: Shelf, hidden isHidden: Bool) { set(shelf.rawValue, hidden: isHidden) }

    /// By the name under which it is kept, for the shelves of modules.
    public func isHidden(_ id: String) -> Bool { hidden.contains(id) }

    public func set(_ id: String, hidden isHidden: Bool) {
        if isHidden { hidden.insert(id) } else { hidden.remove(id) }
        defaults.set(HomeModel.encodeHidden(hidden), forKey: SettingKey.homeHiddenSections.rawValue)
    }

    /// `shelves` may leave out some that aren't offered at the moment. They follow the others.
    public func arrange(_ shelves: [Shelf]) {
        order = shelves + order.filter { !shelves.contains($0) }
        defaults.set(order.map(\.rawValue), forKey: SettingKey.homeSectionOrder.rawValue)
    }

    /// What was added last to any of the libraries, newest first and each only once.
    public nonisolated static func latest(_ libraries: [[MediaItem]]) -> [MediaItem] {
        var seen = Set<String>()
        return libraries.flatMap { $0 }.sorted { ($0.dateAdded ?? .distantPast) > ($1.dateAdded ?? .distantPast) }
            .filter { seen.insert($0.id).inserted }
    }
}
