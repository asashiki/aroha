import ArohaPluginSDK

/// Registers every built-in plugin with the host. CONTRACT: the plugins work package adds each plugin here.
public enum BuiltinPlugins {
    @MainActor public static func registerAll(_ host: PluginHost = .shared) {
    }
}
