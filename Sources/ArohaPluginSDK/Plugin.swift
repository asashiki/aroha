import SwiftUI
import ArohaCore
import ArohaPlayer

/// What a plugin is, shown in the Modules centre before it is ever activated.
public struct PluginManifest: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable { case builtin, script }

    /// Reverse-DNS-ish stable id, e.g. `aroha.bangumi`. Settings and data folders are keyed by it.
    public var id: String
    public var name: String
    public var summary: String
    /// SF Symbol.
    public var symbol: String
    /// Hex colour "#RRGGBB" for the module card.
    public var tint: String
    public var version: String
    /// Portable JS API version, separate from the plugin's own version. Missing means legacy v1.
    public var apiVersion: Int?
    public var requires: [String]?
    /// Every site a script may reach: a public domain, or `config:<key>` for an address the user types. None = offline.
    public var hosts: [String]?
    /// What a script may read of the user's data: `library`, `history`. None = nothing.
    public var access: [String]?
    /// A program the app installs and runs for the module: `ani-rss`. Who gets it: `PluginHost.allowsService`.
    public var service: String?
    /// What the module asks of the AI service in the settings: `chat`, `transcribe`. Who gets it: `PluginHost.allowsAI`.
    public var ai: [String]?
    /// Platforms and lowest app version the module runs on. Missing means any.
    public var platforms: [String]?
    public var minAppVersion: String?
    public var author: String?
    public var kind: Kind
    /// On for a fresh install?
    public var enabledByDefault: Bool
    /// Simple settings rendered as a form in the Modules centre (when the plugin has no custom config view).
    public var config: [ConfigField]
    /// Free-form category for grouping in the Modules centre ("画质", "弹幕", "追番", "社交", "工具").
    public var category: String
    /// Optional repository or homepage URL shown as an external link in the Modules centre.
    public var homepageURL: String?

    public init(id: String, name: String, summary: String, symbol: String, tint: String, version: String = "1.0",
                author: String? = "Aroha", kind: Kind = .builtin, enabledByDefault: Bool = false,
                config: [ConfigField] = [], category: String = "工具", homepageURL: String? = nil) {
        self.id = id; self.name = name; self.summary = summary; self.symbol = symbol; self.tint = tint
        self.version = version; self.author = author; self.kind = kind; self.enabledByDefault = enabledByDefault
        self.config = config; self.category = category; self.homepageURL = homepageURL
    }

    /// Is this setting an address the user types, one of `hosts`?
    public func isAddress(_ key: String) -> Bool { hosts?.contains("config:" + key) == true }

    /// Entries of `hosts` in the words shown to the user.
    public func hostLabels(_ hosts: [String]) -> [String] {
        hosts.map { host in
            guard let field = config.first(where: { host == "config:" + $0.key }) else { return host }
            return "你填写的「\(field.title)」"
        }
    }

    /// Entries of `access` in the words shown to the user.
    public func accessLabels(_ access: [String]) -> [String] {
        access.map { ["library": "能看到你在追的作品", "history": "能看到你的观看记录"][$0] ?? $0 }
    }
}

/// One setting of a plugin's auto-generated config form.
public struct ConfigField: Codable, Sendable, Hashable, Identifiable {
    public enum FieldType: String, Codable, Sendable { case toggle, text, secret, number, choice, slider }
    public var key: String
    public var id: String { key }
    public var title: String
    public var help: String?
    public var type: FieldType
    /// Default as a string ("true", "12", "dark").
    public var defaultValue: String?
    /// For `.choice`: value → label pairs in order.
    public var options: [ChoiceOption]?
    public var min: Double?
    public var max: Double?
    public var step: Double?

    public struct ChoiceOption: Codable, Sendable, Hashable { public var value: String; public var label: String
        public init(_ value: String, _ label: String) { self.value = value; self.label = label } }

    public init(key: String, title: String, type: FieldType, defaultValue: String? = nil, help: String? = nil,
                options: [ChoiceOption]? = nil, min: Double? = nil, max: Double? = nil, step: Double? = nil) {
        self.key = key; self.title = title; self.type = type; self.defaultValue = defaultValue; self.help = help
        self.options = options; self.min = min; self.max = max; self.step = step
    }

    /// Also for what was stored: an older version may have left a number `Int` cannot hold.
    public func clamped(_ value: Double) -> Double { Swift.min(Swift.max(value.isNaN ? 0 : value, min ?? -1e12, -1e12), max ?? 1e12, 1e12) }

    /// As it is shown. `step`: of a field that names none.
    public func text(_ value: Double, step fallback: Double) -> String {
        (step ?? fallback) >= 1 ? String(Int(value.rounded())) : String(format: "%.2f", value)
    }
}

/// A plugin. Built-in plugins are Swift classes registered with `PluginHost.register(_:)`; script plugins
/// (`.arohaplugin` folders) are wrapped by `ScriptPlugin`.
///
/// Lifecycle: the host creates the instance only when the plugin is switched on, calls `activate(_:)`, and on switch-off
/// calls `deactivate()` then drops the instance. Everything registered through the context is removed automatically
/// on deactivation (UI contributions, player observers, track providers, tasks started with `context.task`), so a
/// switched-off plugin costs nothing.
@MainActor
public protocol ArohaPlugin: AnyObject {
    var manifest: PluginManifest { get }
    func activate(_ context: PluginContext) async
    func deactivate()
}

public extension ArohaPlugin {
    func deactivate() {}
}

/// A built-in plugin type: how the host lists it without instantiating it.
@MainActor
public protocol BuiltinPlugin: ArohaPlugin {
    static var manifest: PluginManifest { get }
    init()
}

public extension BuiltinPlugin {
    var manifest: PluginManifest { Self.manifest }
}

/// Namespaced persistent settings of one plugin (UserDefaults keys `plugin.<id>.<key>`). Observable through
/// `PluginHost.settingsVersion` so views redraw.
@MainActor
public struct PluginSettings {
    public let pluginId: String
    public init(pluginId: String) { self.pluginId = pluginId }

    private func k(_ key: String) -> String { "plugin.\(pluginId).\(key)" }

    public func string(_ key: String) -> String? {
        _ = PluginHost.shared.settingsVersion
        return UserDefaults.standard.string(forKey: k(key)) ?? default_(key)
    }
    public func bool(_ key: String, default value: Bool = false) -> Bool {
        _ = PluginHost.shared.settingsVersion
        if let v = UserDefaults.standard.object(forKey: k(key)) as? Bool { return v }
        // A launch argument (`-plugin.<id>.<key> NO`) arrives as text.
        if UserDefaults.standard.string(forKey: k(key)) != nil { return UserDefaults.standard.bool(forKey: k(key)) }
        if let d = default_(key) { return d == "true" }
        return value
    }
    public func double(_ key: String, default value: Double = 0) -> Double {
        _ = PluginHost.shared.settingsVersion
        if let v = UserDefaults.standard.object(forKey: k(key)) as? Double { return v }
        if let s = UserDefaults.standard.string(forKey: k(key)), let v = Double(s) { return v }
        if let d = default_(key), let v = Double(d) { return v }
        return value
    }
    public func set(_ key: String, _ value: Any?) {
        UserDefaults.standard.set(value, forKey: k(key))
        PluginHost.shared.settingsVersion &+= 1
    }
    /// Secret values (tokens, API keys) go to `Credentials`, not UserDefaults.
    public func secret(_ key: String) -> String? { Credentials.secret("\(pluginId).\(key)") }
    public func setSecret(_ key: String, _ value: String?) {
        Credentials.setSecret("\(pluginId).\(key)", value)
        PluginHost.shared.settingsVersion &+= 1
    }
    /// An address the user typed (`PluginManifest.isAddress`). Neither script keys nor module ids can contain the colon,
    /// so no module can write it.
    public func address(_ key: String) -> String {
        _ = PluginHost.shared.settingsVersion
        return UserDefaults.standard.string(forKey: k("host:" + key)) ?? ""
    }
    public func setAddress(_ key: String, _ value: String) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        set("host:" + key, text.isEmpty ? nil : HostAccess.address(text) ?? text)
    }
    /// Whether a module can use what was typed. Text that is no address is kept all the same, so that the user can correct it.
    public static func isAddress(_ text: String) -> Bool { HostAccess.address(text) != nil }
    /// The plugin's own data folder (caches, maps …).
    public var dataFolder: URL { ArohaPaths.pluginData(pluginId) }

    private func default_(_ key: String) -> String? {
        PluginHost.shared.manifest(pluginId)?.config.first { $0.key == key }?.defaultValue
    }
}
