import ArohaPluginSDK

extension BuiltinPlugins {
    /// 投屏 (Cast/): AirPlay audio output + Aroha-to-Aroha LAN cast.
    @MainActor static func registerCastPlugins(_ host: PluginHost) {
        host.register(CastPlugin.self)
    }
}
