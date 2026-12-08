import ArohaPluginSDK

extension BuiltinPlugins {
    @MainActor static func registerCommunityPlugins(_ host: PluginHost) {
        host.register(DanmakuPlugin.self, config: { PluginConfigView { DanmakuConfigView() } })
        host.register(DanmakuS2TPlugin.self, config: { PluginConfigView { DanmakuS2TConfigView() } })
        host.register(BangumiPlugin.self, config: { PluginConfigView { BangumiConfigView() } })
        host.register(DownloadsPlugin.self, config: { PluginConfigView { DownloadsConfigView() } })
        host.register(WatchTogetherPlugin.self, config: { PluginConfigView { WatchTogetherConfigView() } })
    }
}
