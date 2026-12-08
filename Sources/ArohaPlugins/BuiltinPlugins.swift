import ArohaPluginSDK

/// Registers every built-in plugin with the host.
public enum BuiltinPlugins {
    @MainActor public static func registerAll(_ host: PluginHost = .shared) {
        registerVideoPlugins(host)      // Video/: quality, more filters, pre-interpolation
        registerCommunityPlugins(host)  // Community/: danmaku, 繁转简, Bangumi, watch together, downloads
        registerCastPlugins(host)       // Cast/: 投屏 (AirPlay + Aroha-to-Aroha LAN cast)
    }
}
