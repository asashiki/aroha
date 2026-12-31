import Foundation
import ArohaCore

/// Tells once whether this Mac had Aroha before, for modules that were on by default in earlier versions and no longer
/// are. Whoever never touched their switches keeps them on.
public enum ModuleDefaults {
    public enum User: String, Sendable { case new, existing }

    /// Holds the answer. It is not a `SettingKey`, so a backup neither carries nor changes it.
    static let marker = "modules.firstUser"
    /// Set once the modules that went off by default after 2.4 are decided too.
    static let laterMarker = "modules.settledAfter24"
    static func enabledKey(_ id: String) -> String { "plugin.\(id).enabled" }

    /// Call before anything else writes a setting or a file. `domain` is the app's own part of `defaults`: launch
    /// arguments and system-wide settings say nothing about earlier use.
    /// - Parameters:
    ///   - ids: On by default up to 2.3.
    ///   - later: On by default up to 2.4, which already left an answer. Whoever has one keeps them on, new user or not.
    @discardableResult
    public static func settle(keepingOn ids: [String], later: [String] = [], defaults: UserDefaults = .standard,
                              domain: String = Bundle.main.bundleIdentifier ?? "",
                              support: URL = ArohaPaths.appSupport) -> User {
        let stored = defaults.persistentDomain(forName: domain) ?? [:]
        let known = (stored[marker] as? String).flatMap(User.init)
        if let known, stored[laterMarker] != nil { return known }
        let user: User = known ?? (hasSettings(stored) || hasFiles(support) ? .existing : .new)
        let kept = (known == nil && user == .existing ? ids : []) + (known != nil || user == .existing ? later : [])
        for id in kept where stored[enabledKey(id)] == nil { defaults.set(true, forKey: enabledKey(id)) }
        // Last, so that a run that was cut short is done again. The answer alone would look like one from 2.4.
        defaults.set(true, forKey: laterMarker)
        if known == nil { defaults.set(user.rawValue, forKey: marker) }
        return user
    }

    public static func isNewUser(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: marker) == User.new.rawValue
    }

    /// Has the user ever used this module's switch?
    public static func hasChoice(_ id: String, _ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey(id)) != nil
    }

    /// Every earlier version stored the accent colour at launch.
    private static func hasSettings(_ stored: [String: Any]) -> Bool {
        stored.keys.contains { SettingKey(rawValue: $0) != nil || $0.hasPrefix("plugin.") }
    }

    /// Empty folders don't count: asking for their path creates them.
    private static func hasFiles(_ folder: URL) -> Bool {
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey]) else { return false }
        for case let file as URL in files where file.lastPathComponent != ".DS_Store" {
            if (try? file.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true { return true }
        }
        return false
    }
}
