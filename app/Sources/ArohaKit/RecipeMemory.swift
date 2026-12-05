import Foundation

/// Per-show playback choices the user made by hand (recipe, interpolation on/off), keyed by show:
/// Emby series (or the item itself for movies) per server, or the folder for local files.
/// Shows the user never touched keep following `auto`.
public final class RecipeMemory: @unchecked Sendable {
    public struct Choice: Codable, Equatable, Sendable {
        public var recipe: String?; public var interp: Bool?
        public init(recipe: String? = nil, interp: Bool? = nil) { self.recipe = recipe; self.interp = interp }
    }

    public static let shared = RecipeMemory(file: ArohaPaths.support.appendingPathComponent("show-settings.json"))
    private let file: URL
    private var map: [String: Choice]
    private let lock = NSLock()

    public init(file: URL) {
        self.file = file
        map = (try? JSONDecoder().decode([String: Choice].self, from: Data(contentsOf: file))) ?? [:]
    }

    public static func key(server: String, seriesId: String?, itemId: String) -> String { "emby:\(server):\(seriesId ?? itemId)" }
    public static func key(file path: String) -> String { "dir:" + (path as NSString).deletingLastPathComponent }

    public func get(_ k: String) -> Choice? { lock.withLock { map[k] } }

    public func remember(_ k: String, recipe: String? = nil, interp: Bool? = nil) {
        lock.withLock {
            var c = map[k] ?? Choice()
            if let r = recipe { c.recipe = r == "auto" ? nil : r }
            if let i = interp { c.interp = i }
            map[k] = (c.recipe == nil && c.interp == nil) ? nil : c
            try? JSONEncoder().encode(map).write(to: file, options: .atomic)
        }
    }
}
